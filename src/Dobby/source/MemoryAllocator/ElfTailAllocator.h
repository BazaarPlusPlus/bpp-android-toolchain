#pragma once

#include <cstddef>
#include <cstdint>

namespace dobby {
#if defined(__ANDROID__) && defined(__aarch64__)
uintptr_t allocate_elf_tail(uint32_t size, uintptr_t anchor, size_t range);
bool release_elf_tail(uintptr_t address);
void commit_elf_tail(uintptr_t address);
bool elf_tail_recovery_pending(uintptr_t anchor);
// 1: recovered pending slots, 0: none, -1: recovery still required.
int recover_elf_tail(uintptr_t anchor);
#else
inline uintptr_t allocate_elf_tail(uint32_t, uintptr_t, size_t) {
  return 0;
}
inline bool release_elf_tail(uintptr_t) {
  return true;
}
inline void commit_elf_tail(uintptr_t) {
}
inline bool elf_tail_recovery_pending(uintptr_t) {
  return false;
}
inline int recover_elf_tail(uintptr_t) {
  return 0;
}
#endif
} // namespace dobby
