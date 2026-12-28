
#include "dobby/dobby_internal.h"
#include "dobby/error.h"

#include <unistd.h>
#include <sys/mman.h>
#include <string.h>
#include <inttypes.h>
#include <stdio.h>
#include <vector>
#include <cerrno>

namespace {
struct PatchPage {
  uintptr_t address;
  int protection;
};
// A failed restore must not make temporary write access the baseline for a
// rollback. These entries are consumed by the next patch of the affected page.
std::vector<PatchPage> pending_permissions;

int required_protection(uintptr_t address, int current) {
  for (const auto &page : pending_permissions)
    if (page.address == address)
      return page.protection;
  return current;
}

void record_restoration(uintptr_t address, int protection, bool restored) {
  for (auto entry = pending_permissions.begin(); entry != pending_permissions.end(); ++entry) {
    if (entry->address != address)
      continue;
    if (restored)
      pending_permissions.erase(entry);
    else
      entry->protection = protection;
    return;
  }
  if (!restored)
    pending_permissions.push_back({address, protection});
}

bool get_patch_pages(uintptr_t first, uintptr_t last, size_t page_size, std::vector<PatchPage> &pages) {
  FILE *maps = fopen("/proc/self/maps", "r");
  if (!maps) {
    dobby::record_error("patch.maps.open", first, page_size, errno);
    return false;
  }
  char line[2048];
  uintptr_t next = first;
  while (fgets(line, sizeof(line), maps)) {
    uintptr_t start, end;
    char permissions[5];
    if (sscanf(line, "%" SCNxPTR "-%" SCNxPTR " %4s", &start, &end, permissions) != 3 ||
        next < start || next >= end)
      continue;
    const int protection = (permissions[0] == 'r' ? PROT_READ : 0) |
                           (permissions[1] == 'w' ? PROT_WRITE : 0) |
                           (permissions[2] == 'x' ? PROT_EXEC : 0);
    if (!(protection & PROT_READ))
      break;
    while (next < end) {
      pages.push_back({next, required_protection(next, protection)});
      if (next == last) {
        fclose(maps);
        return true;
      }
      next += page_size;
    }
  }
  const int code = ferror(maps) ? errno : 0;
  dobby::record_error("patch.maps.range", first, last - first + page_size, code);
  fclose(maps);
  return false;
}
}

#if !defined(__APPLE__)
PUBLIC int DobbyCodePatch(void *address, uint8_t *buffer, uint32_t buffer_size) {
#if defined(__ANDROID__) || defined(__linux__)
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  dobby::ErrorScope errors;
  if (!address || !buffer || buffer_size == 0) {
    dobby::record_error("patch.arguments", reinterpret_cast<uintptr_t>(address), buffer_size);
    return -1;
  }
  errno = 0;
  const long page_size = sysconf(_SC_PAGESIZE);
  const uintptr_t start = reinterpret_cast<uintptr_t>(address);
  if (page_size <= 0 || start > UINTPTR_MAX - (buffer_size - 1)) {
    dobby::record_error("patch.range", start, buffer_size, page_size <= 0 ? errno : 0);
    return -1;
  }
  std::vector<PatchPage> pages;
  if (!get_patch_pages(ALIGN_FLOOR(start, page_size), ALIGN_FLOOR(start + buffer_size - 1, page_size),
                       page_size, pages))
    return -1;

  size_t writable = 0;
  for (; writable < pages.size(); ++writable) {
    const auto &page = pages[writable];
    if (mprotect(reinterpret_cast<void *>(page.address), page_size,
                 page.protection | PROT_WRITE | PROT_EXEC) != 0) {
      dobby::record_error("patch.write", page.address, page_size, errno, page.protection | PROT_WRITE | PROT_EXEC);
      break;
    }
  }
  const bool patched = writable == pages.size();
  if (patched) {
#if defined(__aarch64__)
    if (buffer_size == sizeof(uint32_t) && start % alignof(uint32_t) == 0) {
      uint32_t instruction;
      memcpy(&instruction, buffer, sizeof(instruction));
      __atomic_store_n(static_cast<uint32_t *>(address), instruction, __ATOMIC_RELEASE);
    } else {
      memcpy(address, buffer, buffer_size);
    }
#else
    memcpy(address, buffer, buffer_size);
#endif
    ClearCache(address, reinterpret_cast<void *>(start + buffer_size));
  }
  bool restored = true;
  while (writable > 0) {
    const auto &page = pages[--writable];
    // Native bridges omit guest execute permission from /proc/self/maps. Code
    // publication still needs execute access, but must retain shared data writes.
    const int protection = patched ? page.protection | PROT_EXEC : page.protection;
    const bool page_restored = mprotect(reinterpret_cast<void *>(page.address), page_size, protection) == 0;
    if (!page_restored)
      dobby::record_error("patch.restore", page.address, page_size, errno, protection);
    record_restoration(page.address, protection, page_restored);
    if (!page_restored)
      restored = false;
  }
  return errors.finish(patched && restored ? 0 : -1);
#endif
  return 0;
}

#endif
