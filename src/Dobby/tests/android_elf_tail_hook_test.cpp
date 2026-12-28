#include "dobby.h"
#include "MemoryAllocator/ElfTailAllocator.h"

#include <atomic>
#include <array>
#include <cassert>
#include <cerrno>
#include <condition_variable>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <elf.h>
#include <mutex>
#include <set>
#include <string>
#include <sys/mman.h>
#include <thread>
#include <unistd.h>
#include <vector>

#undef assert
#define assert(condition)                                                                                              \
  do {                                                                                                                 \
    if (!(condition)) {                                                                                                \
      fprintf(stderr, "FAIL line=%d: %s\n", __LINE__, #condition);                                                     \
      abort();                                                                                                         \
    }                                                                                                                  \
  } while (0)

enum class Fault { none, relay, relocation, entry, rollback, undo };
static Fault fault = Fault::none;
static void *target;
static uintptr_t island;
static size_t callbacks = 0;
static int injected = 0;
static size_t instrument_calls = 0;
static uintptr_t protected_page = 0;
static int allowed_restores = -1;
static bool deny_write = false;
static bool deny_next_write = false;
static bool write_seen = false;
static int denied_restores = 0;
extern "C" int __real_mprotect(void *, size_t, int);
extern "C" int __wrap_mprotect(void *address, size_t size, int protection) {
  if (reinterpret_cast<uintptr_t>(address) == protected_page) {
    if ((protection & PROT_WRITE) && deny_next_write) {
      deny_next_write = false;
      errno = EACCES;
      return -1;
    }
    if ((protection & PROT_WRITE) ? deny_write : (write_seen && allowed_restores == 0)) {
      errno = (protection & PROT_WRITE) || denied_restores++ == 0 ? EACCES : EPERM;
      return -1;
    }
    if (!(protection & PROT_WRITE) && write_seen && allowed_restores > 0)
      --allowed_restores;
  }
  const int result = __real_mprotect(address, size, protection);
  if (!result && reinterpret_cast<uintptr_t>(address) == protected_page)
    write_seen = protection & PROT_WRITE;
  return result;
}
static void instrument_callback(void *, DobbyRegisterContext *) {
  ++instrument_calls;
}
extern "C" int __real_DobbyCodePatch(void *, uint8_t *, uint32_t);
extern "C" int __wrap_DobbyCodePatch(void *address, uint8_t *bytes, uint32_t size) {
  const bool fail =
      (fault == Fault::relay && reinterpret_cast<uintptr_t>(address) == island && bytes[0] != 0) ||
      (fault == Fault::relocation && address != target && reinterpret_cast<uintptr_t>(address) != island) ||
      (fault == Fault::undo && address == target && injected == 0);
  if ((fault == Fault::entry || fault == Fault::rollback) && address == target &&
      (fault == Fault::rollback || injected == 0)) {
    if (injected++ == 0)
      assert(!__real_DobbyCodePatch(address, bytes, size));
    return -1;
  }
  if (fail) {
    ++injected;
    return -1;
  }
  return __real_DobbyCodePatch(address, bytes, size);
}
static addr_t only_tail(uint32_t size, addr_t anchor, size_t range) {
  ++callbacks;
  island = dobby::allocate_elf_tail(size, anchor, range);
  return island;
}
static void *distant_replacement(uintptr_t anchor) {
  const size_t page = sysconf(_SC_PAGESIZE);
  auto code = mmap(reinterpret_cast<void *>(anchor ^ (1ULL << 36)), page, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  assert(code != MAP_FAILED);
  const auto address = reinterpret_cast<uintptr_t>(code);
  assert((address > anchor ? address - anchor : anchor - address) >= 128ULL * 1024 * 1024);
  const uint32_t instructions[] = {0x110fa000, 0xd65f03c0};
  memcpy(code, instructions, sizeof(instructions));
  assert(!mprotect(code, page, PROT_READ | PROT_EXEC));
  __builtin___clear_cache(static_cast<char *>(code), static_cast<char *>(code) + sizeof(instructions));
  return code;
}
static void functional(void *replacement) {
  uint8_t before[8];
  memcpy(before, target, 8);
  auto invoke = reinterpret_cast<int (*)(int)>(target);
  uintptr_t previous_relay = 0;
  for (size_t round = 0; round < 8; ++round) {
    void *original = nullptr;
    assert(!DobbyHook(target, replacement, &original));
    assert(callbacks == round + 1);
    assert(island != previous_relay);
    uint8_t relay[16];
    memcpy(relay, reinterpret_cast<void *>(island), sizeof(relay));
    assert(!memcmp(static_cast<uint8_t *>(target) + 4, before + 4, 4));
    for (int index = 0; index < 10000; ++index) {
      assert(invoke(index) == index + 1000);
      assert(reinterpret_cast<int (*)(int)>(original)(index) == index + 7);
    }
    assert(!DobbyDestroy(target) && !memcmp(target, before, 8));
    assert(!memcmp(relay, reinterpret_cast<void *>(island), sizeof(relay)));
    previous_relay = island;
  }
  printf("PASS forced ELF tail: callbacks=%zu detours=80000 originals=80000 entry=4 undo=ok\n", callbacks);
}
static void failures(void *replacement) {
  uint8_t before[8];
  memcpy(before, target, 8);
  uintptr_t first_failed = 0;
  for (int attempt = 0; attempt < 128; ++attempt) {
    fault = attempt < 64 ? Fault::relay : Fault::relocation;
    injected = 0;
    void *original = nullptr;
    assert(DobbyHook(target, replacement, &original) == -1 && injected == 1 && !original);
    assert(!memcmp(target, before, 8));
    if (!first_failed)
      first_failed = island;
    assert(island == first_failed);
    const uint8_t zeros[16]{};
    assert(!memcmp(reinterpret_cast<void *>(island), zeros, 16));
  }
  fault = Fault::entry;
  injected = 0;
  void *original = nullptr;
  assert(DobbyHook(target, replacement, &original) == -1 && injected == 1 && !original);
  assert(!memcmp(target, before, 8));
  fault = Fault::rollback;
  injected = 0;
  assert(DobbyHook(target, replacement, &original) == -2 && injected == 2 && !original);
  assert(strstr(DobbyGetLastError(), "first={stage=hook.activate"));
  assert(strstr(DobbyGetLastError(), "last={stage=entry.restore"));
  assert(memcmp(target, before, 4));
  assert(DobbyHook(target, replacement, &original) == -2 && injected == 2 && !original);
  assert(strstr(DobbyGetLastError(), "hook.pending_entry_recovery"));
  assert(DobbyInstrument(target, instrument_callback) == -2 && injected == 2);
  assert(strstr(DobbyGetLastError(), "instrument.pending_entry_recovery"));
  fault = Fault::none;
  assert(!DobbyDestroy(target));
  assert(!memcmp(target, before, 8));
  assert(!DobbyHook(target, replacement, &original));
  void *duplicate_original = nullptr;
  assert(DobbyHook(target, replacement, &duplicate_original) == -1 && !duplicate_original);
  assert(DobbyInstrument(target, instrument_callback) == -1);
  fault = Fault::undo;
  injected = 0;
  assert(DobbyDestroy(target) == -1 && injected == 1);
  assert(memcmp(target, before, 4));
  assert(DobbyHook(target, replacement, &duplicate_original) == -2 && !duplicate_original);
  assert(DobbyInstrument(target, instrument_callback) == -2);
  fault = Fault::none;
  assert(!DobbyDestroy(target) && !memcmp(target, before, 8));
  fault = Fault::relocation;
  injected = 0;
  assert(DobbyInstrument(target, instrument_callback) == -1 && injected == 1);
  assert(!memcmp(target, before, 8));
  fault = Fault::none;
  assert(!DobbyInstrument(target, instrument_callback));
  assert(reinterpret_cast<int (*)(int)>(target)(5) == 12);
  assert(instrument_calls == 1);
  assert(!DobbyDestroy(target) && !memcmp(target, before, 8));
  // The bridge is now initialized; fail the per-hook closure publication too.
  fault = Fault::relocation;
  injected = 0;
  assert(DobbyInstrument(target, instrument_callback) == -1 && injected == 1);
  assert(!memcmp(target, before, 8));
  for (auto current : {Fault::entry, Fault::rollback}) {
    fault = current;
    injected = 0;
    assert(DobbyInstrument(target, instrument_callback) == (current == Fault::entry ? -1 : -2));
    fault = Fault::none;
    if (current == Fault::rollback) {
      assert(injected == 2 && memcmp(target, before, 4));
      assert(DobbyHook(target, replacement, &duplicate_original) == -2 && !duplicate_original);
      assert(DobbyInstrument(target, instrument_callback) == -2);
      assert(!DobbyDestroy(target));
    } else {
      assert(injected == 1);
    }
    assert(!memcmp(target, before, 8));
  }
  printf("PASS relay/relocation/entry/rollback/undo faults; pending entries keep -2; "
         "healthy duplicates keep -1; 128 unexposed relays reclaimed\n");
}
static int mapping_protection(uintptr_t address) {
  FILE *maps = fopen("/proc/self/maps", "r");
  assert(maps);
  char line[4096], permissions[5];
  uintptr_t begin, end;
  while (fgets(line, sizeof(line), maps)) {
    if (sscanf(line, "%lx-%lx %4s", &begin, &end, permissions) == 3 && address >= begin && address < end) {
      fclose(maps);
      return (permissions[0] == 'r' ? PROT_READ : 0) | (permissions[1] == 'w' ? PROT_WRITE : 0) |
             (permissions[2] == 'x' ? PROT_EXEC : 0);
    }
  }
  abort();
}
static void recovery(void *replacement) {
  const auto anchor = reinterpret_cast<uintptr_t>(target);
  constexpr size_t range = 128ULL * 1024 * 1024;
  auto slot = dobby::allocate_elf_tail(16, anchor, range);
  assert(slot);
  assert(dobby::release_elf_tail(slot));
  protected_page = slot & ~(size_t(sysconf(_SC_PAGESIZE)) - 1);
  const int original_access = mapping_protection(protected_page) & (PROT_READ | PROT_WRITE);
  uint8_t before[8];
  memcpy(before, target, sizeof(before));
  // Reject claim restoration, then relay-write restoration, then cleanup after
  // relocation failure. No wider fallback may hide a pending permission change.
  for (int stage = 0; stage < 3; ++stage) {
    denied_restores = 0;
    allowed_restores = stage;
    fault = stage == 2 ? Fault::relocation : Fault::none;
    injected = 0;
    dobby_set_near_trampoline(true);
    void *original = nullptr;
    assert(DobbyHook(target, replacement, &original) == -2 && !original);
    const std::string diagnostic = DobbyGetLastError();
    assert(diagnostic.find("errno=13") != std::string::npos);
    assert(diagnostic.find("protection=5") != std::string::npos);
    if (stage == 0)
      assert(diagnostic.find("elf_tail.claim.restore") != std::string::npos);
    if (stage == 1) {
      assert(diagnostic.find("errno=13}") != std::string::npos);
      assert(diagnostic.find("errno=1}") != std::string::npos);
    }
    if (stage == 2)
      assert(diagnostic.find("first={stage=relocation") == 0);
    printf("PASS retained diagnostic: %s\n", diagnostic.c_str());
    assert(!memcmp(target, before, sizeof(before)));
    assert(DobbyHook(target, replacement, &original) == -2);
    assert(DobbyInstrument(target, instrument_callback) == -2);
    assert(DobbyDestroy(target) == -1);
    allowed_restores = -1;
    fault = Fault::none;
    assert(!DobbyDestroy(target));
    assert(!*DobbyGetLastError());
    assert((mapping_protection(protected_page) & (PROT_READ | PROT_WRITE)) == original_access);
    assert(DobbyDestroy(target) == -1);
    auto next = dobby::allocate_elf_tail(16, anchor, range);
    assert(next == slot);
    assert(dobby::release_elf_tail(next));
  }
  // Explicit claim release also retains failed restoration for Destroy retry.
  auto next = dobby::allocate_elf_tail(16, anchor, range);
  assert(next == slot);
  allowed_restores = 0;
  assert(!dobby::release_elf_tail(next));
  assert(DobbyDestroy(target) == -1);
  allowed_restores = -1;
  assert(!DobbyDestroy(target));
  assert((mapping_protection(protected_page) & (PROT_READ | PROT_WRITE)) == original_access);
  deny_write = true;
  dobby_set_near_trampoline_required(true);
  void *original = nullptr;
  assert(DobbyHook(target, replacement, &original) == -1 && !original);
  assert((mapping_protection(protected_page) & (PROT_READ | PROT_WRITE)) == original_access);
  assert(DobbyDestroy(target) == -1);
  deny_write = false;
  // A failed candidate may be followed by a usable one. A later relocation
  // failure must not be hidden by that earlier, recoverable allocation error.
  deny_next_write = true;
  fault = Fault::relocation;
  injected = 0;
  assert(DobbyHook(target, replacement, &original) == -1 && injected == 1 && !original);
  assert(strstr(DobbyGetLastError(), "first={stage=elf_tail.claim.write"));
  assert(strstr(DobbyGetLastError(), "stage=relocation"));
  printf("PASS recovered candidate failure retains later relocation diagnostic\n");
  fault = Fault::none;
  assert(!DobbyHook(target, replacement, &original));
  assert(island == slot);
  assert(reinterpret_cast<int (*)(int)>(target)(5) == 1005);
  assert(!DobbyDestroy(target));
  deny_next_write = true;
  fault = Fault::rollback;
  injected = 0;
  original = nullptr;
  assert(DobbyHook(target, replacement, &original) == -2 && injected == 2 && !original);
  assert(strstr(DobbyGetLastError(), "first={stage=elf_tail.claim.write"));
  assert(strstr(DobbyGetLastError(), "last={stage=entry.restore"));
  fault = Fault::none;
  assert(!DobbyDestroy(target));
  assert(!memcmp(target, before, sizeof(before)));
  printf("PASS recovered candidate failure retains later entry rollback diagnostic\n");
  // Entry publication fails after writing. Its rollback must remember the access
  // from before the failed patch, rather than accepting the temporary RWX page.
  allowed_restores = 2;
  denied_restores = 0;
  void *entry_original = nullptr;
  assert(DobbyHook(target, replacement, &entry_original) == -2 && !entry_original);
  const std::string entry_error = DobbyGetLastError();
  assert(entry_error.find("patch.restore") != std::string::npos);
  assert(entry_error.find("last={") != std::string::npos);
  assert(entry_error.find("errno=13}") != std::string::npos && entry_error.find("errno=1}") != std::string::npos);
  allowed_restores = -1;
  assert(!DobbyDestroy(target));
  assert((mapping_protection(protected_page) & (PROT_READ | PROT_WRITE)) == original_access);
  assert(DobbyHook(nullptr, replacement, &original) == -1);
  const std::string main_error = DobbyGetLastError();
  assert(main_error.find("hook.arguments") != std::string::npos);
  std::thread diagnostic_worker([] {
    assert(!*DobbyGetLastError());
    assert(DobbyInstrument(nullptr, instrument_callback) == -1);
    assert(strstr(DobbyGetLastError(), "instrument.arguments"));
  });
  diagnostic_worker.join();
  assert(main_error == DobbyGetLastError());
  assert(!DobbyHook(target, replacement, &original));
  assert(!*DobbyGetLastError());
  assert(!DobbyDestroy(target));
  printf("PASS diagnostic thread isolation and success reset\n");
  printf("PASS claim/relay/cleanup mprotect failures; no wider fallback; retained recovery and slot reuse\n");
}
static void concurrent(void *handle, void *replacement) {
  std::vector<std::thread> workers;
  for (const auto *name : {"tail_fixture", "tail_fixture1", "tail_fixture2", "tail_fixture3"}) {
    void *entry = dlsym(handle, name);
    assert(entry);
    workers.emplace_back([entry, replacement] {
      uint8_t before[8];
      memcpy(before, entry, 8);
      for (int round = 0; round < 2; ++round) {
        void *original = nullptr;
        assert(!DobbyHook(entry, replacement, &original));
        for (int index = 0; index < 1000; ++index) {
          assert(reinterpret_cast<int (*)(int)>(entry)(index) == index + 1000);
          assert(reinterpret_cast<int (*)(int)>(original)(index) == index + 7);
        }
        assert(!DobbyDestroy(entry) && !memcmp(entry, before, 8));
      }
    });
  }
  for (auto &worker : workers)
    worker.join();
  assert(callbacks == 8);
  printf("PASS four concurrent independent targets: hooks=8 calls=8000 originals=8000\n");
}
static void claims() {
  constexpr size_t range = 128ULL * 1024 * 1024;
  const auto anchor = reinterpret_cast<uintptr_t>(target);
  std::set<uintptr_t> addresses;
  std::mutex result_mutex;
  std::vector<std::thread> workers;
  for (int worker = 0; worker < 4; ++worker) {
    workers.emplace_back([&] {
      for (int index = 0; index < 2; ++index) {
        auto address = dobby::allocate_elf_tail(16, anchor, range);
        assert(address);
        std::lock_guard<std::mutex> lock(result_mutex);
        assert(addresses.insert(address).second);
      }
    });
  }
  for (auto &worker : workers)
    worker.join();
  for (auto address : addresses)
    dobby::release_elf_tail(address);
  auto first = dobby::allocate_elf_tail(16, anchor, range);
  assert(first == *addresses.begin());
  uint8_t occupied[16];
  memset(occupied, 0xa5, sizeof(occupied));
  assert(!DobbyCodePatch(reinterpret_cast<void *>(first), occupied, sizeof(occupied)));
  dobby::commit_elf_tail(first);
  addresses.clear();
  while (auto address = dobby::allocate_elf_tail(16, anchor, range)) {
    assert(address != first && addresses.insert(address).second && addresses.size() < 2048);
  }
  assert(!memcmp(reinterpret_cast<void *>(first), occupied, sizeof(occupied)));
  for (auto address : addresses)
    dobby::release_elf_tail(address);
  assert(!dobby::allocate_elf_tail(0, anchor, range));
  assert(!dobby::allocate_elf_tail(64, anchor, range));
  assert(!dobby::allocate_elf_tail(16, 1, range));
  assert(!dobby::allocate_elf_tail(16, anchor, 1));
  printf("PASS concurrent claims=8 unique; foreign bytes preserved; exhaustion bounded; uncommitted claims reusable\n");
}
static void live_calls(void *replacement) {
  constexpr size_t worker_count = 4;
  constexpr size_t batch_size = 1000;
  std::array<std::atomic<size_t>, worker_count> calls{};
  std::mutex mutex;
  std::condition_variable changed;
  bool running = true, paused = true;
  size_t parked = 0;
  int expected = 12;
  std::vector<std::thread> workers;
  for (size_t index = 0; index < worker_count; ++index)
    workers.emplace_back([&, index] {
      std::unique_lock<std::mutex> lock(mutex);
      while (running) {
        ++parked;
        changed.notify_all();
        changed.wait(lock, [&] { return !paused || !running; });
        --parked;
        if (!running)
          break;
        const int result = expected;
        lock.unlock();
        for (size_t call = 0; call < batch_size; ++call)
          assert(reinterpret_cast<int (*)(int)>(target)(5) == result);
        calls[index].fetch_add(batch_size, std::memory_order_release);
        lock.lock();
      }
    });
  {
    std::unique_lock<std::mutex> lock(mutex);
    changed.wait(lock, [&] { return parked == worker_count; });
  }
  // Mutation requires caller quiescence. Calls run without sleeps between these
  // barriers; native bridges may otherwise stall even an ordinary mprotect.
  auto exercise = [&](int result) {
    std::array<size_t, worker_count> goals;
    {
      std::lock_guard<std::mutex> lock(mutex);
      expected = result;
      for (size_t index = 0; index < worker_count; ++index)
        goals[index] = calls[index].load() + 10000;
      paused = false;
      changed.notify_all();
    }
    for (size_t index = 0; index < worker_count; ++index)
      while (calls[index].load(std::memory_order_acquire) < goals[index])
        std::this_thread::yield();
    std::unique_lock<std::mutex> lock(mutex);
    paused = true;
    changed.wait(lock, [&] { return parked == worker_count; });
  };
  for (int round = 0; round < 4; ++round) {
    void *original = nullptr;
    assert(!DobbyHook(target, replacement, &original));
    exercise(1005);
    assert(reinterpret_cast<int (*)(int)>(original)(5) == 12);
    assert(!DobbyDestroy(target));
    exercise(12);
  }
  {
    std::lock_guard<std::mutex> lock(mutex);
    running = false;
    changed.notify_all();
  }
  for (auto &worker : workers)
    worker.join();
  assert(callbacks == 4);
  size_t total = 0;
  for (auto &count : calls)
    total += count.load();
  printf("PASS busy callers with quiescent mutation: workers=4 switches=4 calls=%zu originals=ok\n", total);
}
static void boundaries() {
  Dl_info info{};
  assert(dladdr(target, &info));
  auto *elf = static_cast<Elf64_Ehdr *>(info.dli_fbase);
  auto *headers = reinterpret_cast<Elf64_Phdr *>(reinterpret_cast<uintptr_t>(elf) + elf->e_phoff);
  const auto base = reinterpret_cast<uintptr_t>(elf);
  const auto page = size_t(sysconf(_SC_PAGESIZE));
  assert(!mprotect(reinterpret_cast<void *>(base), page, PROT_READ | PROT_WRITE | PROT_EXEC));
  const auto original = *elf;
  const auto anchor = reinterpret_cast<uintptr_t>(target);
  constexpr size_t range = 128ULL * 1024 * 1024;
  elf->e_phnum = 65535;
  assert(!dobby::allocate_elf_tail(16, anchor, range));
  *elf = original;
  for (size_t index = 0; index < elf->e_phnum; ++index) {
    const auto saved = headers[index];
    if (saved.p_type == PT_NOTE) {
      headers[index].p_type = PT_GNU_PROPERTY;
      assert(!dobby::allocate_elf_tail(16, anchor, range));
      headers[index] = saved;
    }
    if (saved.p_type == PT_LOAD && (saved.p_flags & PF_X)) {
      headers[index].p_memsz = UINT64_MAX;
      assert(!dobby::allocate_elf_tail(16, anchor, range));
      headers[index] = saved;
      for (size_t other = 0; other < elf->e_phnum; ++other) {
        if (other == index || headers[other].p_type != PT_LOAD)
          continue;
        const auto saved_other = headers[other];
        headers[other].p_vaddr = saved.p_vaddr + saved.p_memsz;
        assert(!dobby::allocate_elf_tail(16, anchor, range));
        headers[other] = saved_other;
      }
    }
  }
  assert(!mprotect(reinterpret_cast<void *>(base), page, PROT_READ | PROT_EXEC));
  assert(dobby::allocate_elf_tail(16, anchor, range));
  printf("PASS malformed/overflowing headers, overlapping LOAD and guarded property rejection\n");
}
int main(int argc, char **argv) {
  assert(argc == 3);
  auto handle = dlopen(argv[1], RTLD_NOW);
  if (!handle) {
    fprintf(stderr, "dlopen: %s\n", dlerror());
    return 2;
  }
  target = dlsym(handle, "tail_fixture");
  assert(target);
  dobby_register_alloc_near_code_callback(only_tail);
  dobby_set_near_trampoline_required(true);
  auto replacement = distant_replacement(reinterpret_cast<uintptr_t>(target));
  if (!strcmp(argv[2], "functional"))
    functional(replacement);
  else if (!strcmp(argv[2], "failures"))
    failures(replacement);
  else if (!strcmp(argv[2], "recovery"))
    recovery(replacement);
  else if (!strcmp(argv[2], "concurrent"))
    concurrent(handle, replacement);
  else if (!strcmp(argv[2], "claims"))
    claims();
  else if (!strcmp(argv[2], "live"))
    live_calls(replacement);
  else if (!strcmp(argv[2], "boundaries"))
    boundaries();
  else
    return 3;
  return 0;
}
