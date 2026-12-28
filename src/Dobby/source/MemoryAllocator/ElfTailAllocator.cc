#include "ElfTailAllocator.h"

#if defined(__ANDROID__) && defined(__aarch64__)
#include "dobby/common.h"
#include "dobby/error.h"
#include "PlatformUnifiedInterface/ExecMemory/CodePatchTool.h"
#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <elf.h>
#include <sys/mman.h>
#include <unistd.h>
#include <vector>

namespace dobby {
namespace {
struct Mapping {
  uintptr_t begin, end, offset;
  unsigned long inode;
  unsigned major, minor;
  int protection;
  bool private_mapping;
};
constexpr size_t slot_size = 16;
constexpr uint64_t claim_word = 0xd420b400d420b400ULL;
struct PendingSlot {
  uintptr_t address, anchor;
  int protection;
  bool claimed, recovering;
};
std::vector<PendingSlot> pending;
enum class ClaimResult { unavailable, claimed, recovery_required };

bool recovery_pending(uintptr_t anchor) {
  return std::any_of(pending.begin(), pending.end(), [anchor](const PendingSlot &slot) {
    return slot.recovering && (!anchor || slot.anchor == anchor);
  });
}

std::vector<Mapping> read_mappings() {
  std::vector<Mapping> result;
  FILE *input = fopen("/proc/self/maps", "r");
  if (!input) {
    record_error("elf_tail.maps.open", 0, 0, errno);
    return result;
  }
  char line[4096];
  while (fgets(line, sizeof(line), input)) {
    Mapping map{};
    char permissions[5];
    if (sscanf(line, "%lx-%lx %4s %lx %x:%x %lu", &map.begin, &map.end, permissions, &map.offset, &map.major,
               &map.minor, &map.inode) != 7)
      continue;
    map.protection = (permissions[0] == 'r' ? PROT_READ : 0) | (permissions[1] == 'w' ? PROT_WRITE : 0) |
                     (permissions[2] == 'x' ? PROT_EXEC : 0);
    map.private_mapping = permissions[3] == 'p';
    if (map.begin < map.end)
      result.push_back(map);
  }
  if (ferror(input)) {
    record_error("elf_tail.maps.read", 0, 0, errno);
    result.clear();
  }
  fclose(input);
  return result;
}

const Mapping *containing(const std::vector<Mapping> &maps, uintptr_t address, size_t size) {
  for (const auto &map : maps)
    if ((map.protection & PROT_READ) && address >= map.begin && address < map.end && size <= map.end - address)
      return &map;
  return nullptr;
}

bool same_file(const Mapping &left, const Mapping &right) {
  return left.inode && left.inode == right.inode && left.major == right.major && left.minor == right.minor;
}

// Claim before returning the slot, including across independently linked copies.
// Other allocators must respect nonzero claims; arbitrary foreign writes cannot
// be made safe by a private lock or a zero scan.
ClaimResult claim_slot(uintptr_t address, uintptr_t anchor, const Mapping &map, size_t page_size) {
  const auto page = address & ~(page_size - 1);
  const int protection = map.protection | PROT_EXEC;
  if (!map.private_mapping)
    return ClaimResult::unavailable;
  if (mprotect(reinterpret_cast<void *>(page), page_size, protection | PROT_WRITE) != 0) {
    record_error("elf_tail.claim.write", page, page_size, errno, protection | PROT_WRITE);
    return ClaimResult::unavailable;
  }
  auto *words = reinterpret_cast<uint64_t *>(address);
  uint64_t expected = 0;
  bool changed = __atomic_compare_exchange_n(words, &expected, claim_word, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
  if (changed) {
    expected = 0;
    if (!__atomic_compare_exchange_n(words + 1, &expected, claim_word, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
      expected = claim_word;
      __atomic_compare_exchange_n(words, &expected, uint64_t{0}, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE);
      changed = false;
    }
  }
  if (mprotect(reinterpret_cast<void *>(page), page_size, protection) != 0) {
    record_error("elf_tail.claim.restore", page, page_size, errno, protection);
    ERROR_LOG("ELF tail permission restoration failed");
    pending.push_back({address, anchor, protection, changed, true});
    return ClaimResult::recovery_required;
  }
  if (changed)
    pending.push_back({address, anchor, protection, true, false});
  return changed ? ClaimResult::claimed : ClaimResult::unavailable;
}

bool restore_slot(PendingSlot &slot) {
  slot.recovering = true;
  errno = 0;
  const long page_size = sysconf(_SC_PAGESIZE);
  if (page_size <= 0) {
    record_error("elf_tail.page_size", slot.address, 0, errno);
    return false;
  }
  auto *page = reinterpret_cast<void *>(slot.address & ~(uintptr_t(page_size) - 1));
  if (slot.claimed) {
    // This slot is owned and has never been exposed by an entry patch. Its bytes
    // may already contain an unpublished relay or a partially failed write.
    uint8_t zeros[slot_size]{};
    const auto prior_errors = error_state.revision;
    if (DobbyCodePatch(reinterpret_cast<void *>(slot.address), zeros, sizeof(zeros)) != 0) {
      ensure_error("elf_tail.cleanup", slot.address, prior_errors);
      return false;
    }
    slot.claimed = false;
  }
  if (mprotect(page, page_size, slot.protection) != 0) {
    record_error("elf_tail.cleanup.restore", reinterpret_cast<uintptr_t>(page), page_size, errno, slot.protection);
    ERROR_LOG("ELF tail permission recovery required");
    return false;
  }
  return true;
}

uintptr_t allocate_from_image(const std::vector<Mapping> &maps, const Mapping &image, uintptr_t anchor, size_t range,
                              size_t page_size) {
  if (!image.private_mapping || !containing(maps, image.begin, sizeof(Elf64_Ehdr)))
    return 0;
  Elf64_Ehdr elf{};
  memcpy(&elf, reinterpret_cast<void *>(image.begin), sizeof(elf));
  if (memcmp(elf.e_ident, ELFMAG, SELFMAG) || elf.e_ident[EI_CLASS] != ELFCLASS64 ||
      elf.e_ident[EI_DATA] != ELFDATA2LSB || elf.e_machine != EM_AARCH64 || elf.e_type != ET_DYN ||
      elf.e_phentsize != sizeof(Elf64_Phdr) || !elf.e_phnum || elf.e_phnum > 1024 ||
      elf.e_phoff > UINTPTR_MAX - image.begin ||
      !containing(maps, image.begin + elf.e_phoff, size_t{elf.e_phnum} * sizeof(Elf64_Phdr)))
    return 0;
  std::vector<Elf64_Phdr> headers(elf.e_phnum);
  memcpy(headers.data(), reinterpret_cast<void *>(image.begin + elf.e_phoff), headers.size() * sizeof(Elf64_Phdr));
  uintptr_t base = 0;
  bool found_base = false;
  for (const auto &header : headers) {
    // Guarded executable pages need their own permission/publication contract.
    if (header.p_type == PT_GNU_PROPERTY)
      return 0;
    if (header.p_type == PT_LOAD && !header.p_offset && header.p_filesz >= sizeof(elf) &&
        header.p_vaddr <= image.begin) {
      if (found_base)
        return 0;
      base = image.begin - header.p_vaddr;
      found_base = true;
    }
  }
  if (!found_base)
    return 0;
  bool owns_anchor = false;
  for (const auto &header : headers) {
    if (header.p_type != PT_LOAD)
      continue;
    if (header.p_vaddr > UINTPTR_MAX - base || header.p_memsz > UINTPTR_MAX - base - header.p_vaddr ||
        header.p_filesz > header.p_memsz)
      return 0;
    if ((header.p_flags & PF_X) && anchor >= base + header.p_vaddr && anchor < base + header.p_vaddr + header.p_filesz)
      owns_anchor = true;
  }
  if (!owns_anchor)
    return 0;
  for (const auto &header : headers) {
    if (header.p_type != PT_LOAD || (header.p_flags & (PF_R | PF_X)) != (PF_R | PF_X) || !header.p_memsz ||
        header.p_memsz != header.p_filesz)
      continue;
    const uintptr_t segment_end = base + header.p_vaddr + header.p_memsz;
    if (segment_end > UINTPTR_MAX - page_size)
      continue;
    const uintptr_t begin = (segment_end + 7) & ~uintptr_t{7};
    const uintptr_t end = (segment_end + page_size - 1) & ~(page_size - 1);
    if (begin >= end || end - begin < slot_size)
      continue;
    bool overlap = false;
    for (const auto &other : headers)
      if (other.p_type == PT_LOAD && other.p_memsz && begin < base + other.p_vaddr + other.p_memsz &&
          end > base + other.p_vaddr)
        overlap = true;
    const auto *map = containing(maps, begin, end - begin);
    if (overlap || !map || !map->private_mapping || !same_file(image, *map) || segment_end < map->begin ||
        map->offset > UINTPTR_MAX - (segment_end - map->begin) || header.p_offset > UINTPTR_MAX - header.p_filesz ||
        image.offset > UINTPTR_MAX - header.p_offset - header.p_filesz ||
        map->offset + segment_end - map->begin != image.offset + header.p_offset + header.p_filesz)
      continue;
    for (uintptr_t cursor = begin; cursor < end && slot_size <= end - cursor; cursor += 8) {
      if (cursor < anchor - range || cursor >= anchor + range || slot_size > anchor + range - cursor)
        continue;
      uint64_t words[2];
      memcpy(words, reinterpret_cast<void *>(cursor), sizeof(words));
      if (words[0] || words[1])
        continue;
      const auto result = claim_slot(cursor, anchor, *map, page_size);
      if (result == ClaimResult::recovery_required)
        return 0;
      if (result != ClaimResult::claimed)
        continue;
      DEBUG_LOG("ELF tail relay: %p", reinterpret_cast<void *>(cursor));
      return cursor;
    }
  }
  return 0;
}
} // namespace

uintptr_t allocate_elf_tail(uint32_t size, uintptr_t anchor, size_t range) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  if (size != slot_size || !anchor || anchor < range || anchor > UINTPTR_MAX - range || recovery_pending(0))
    return 0;
  const long page_size = sysconf(_SC_PAGESIZE);
  if (page_size <= 0 || (page_size & (page_size - 1)))
    return 0;
  const auto maps = read_mappings();
  const auto *owner = containing(maps, anchor, sizeof(uint32_t));
  if (!owner || !owner->private_mapping || !owner->inode)
    return 0;
  // No dladdr/dlopen under the mutation lock: linker callbacks can install hooks.
  // The caller retains the target module throughout hook/trampoline lifetime.
  for (const auto &image : maps)
    if (same_file(image, *owner)) {
      if (auto slot = allocate_from_image(maps, image, anchor, range, page_size))
        return slot;
      if (recovery_pending(anchor))
        return 0;
    }
  return 0;
}

bool release_elf_tail(uintptr_t address) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  const auto entry = std::find_if(pending.begin(), pending.end(),
                                  [address](const PendingSlot &slot) { return slot.address == address; });
  if (entry == pending.end())
    return true;
  if (!restore_slot(*entry))
    return false;
  pending.erase(entry);
  return true;
}

void commit_elf_tail(uintptr_t address) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  const auto entry = std::find_if(pending.begin(), pending.end(),
                                  [address](const PendingSlot &slot) { return slot.address == address; });
  if (entry != pending.end())
    pending.erase(entry);
}

bool elf_tail_recovery_pending(uintptr_t anchor) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  return recovery_pending(anchor);
}

int recover_elf_tail(uintptr_t anchor) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  int recovered = 0;
  for (auto entry = pending.begin(); entry != pending.end();) {
    if (entry->anchor != anchor) {
      ++entry;
      continue;
    }
    if (!restore_slot(*entry))
      return -1;
    entry = pending.erase(entry);
    recovered = 1;
  }
  return recovered;
}
} // namespace dobby
#endif
