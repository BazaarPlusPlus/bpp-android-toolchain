#include "dobby.h"
#include "dobby/common.h"
#include "dobby/error.h"
#include "Interceptor.h"
#include "InterceptRouting/InlineHookRouting.h"
#include "InterceptRouting/InstrumentRouting.h"
#include "InterceptRouting/NearBranchTrampoline/NearBranchTrampoline.h"
#include "TrampolineBridge/ClosureTrampolineBridge/common_bridge_handler.h"
#include "MemoryAllocator/NearMemoryAllocator.h"
#include <stdint.h>

__attribute__((constructor)) static void ctor() {
  DEBUG_LOG("================================");
  DEBUG_LOG("Dobby");
  DEBUG_LOG("dobby in debug log mode, disable with cmake flag \"-DDOBBY_DEBUG=OFF\"");
  DEBUG_LOG("================================");
}

PUBLIC const char *DobbyGetLastError() {
  return dobby::last_error();
}

PUBLIC int DobbyDestroy(void *address) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  dobby::ErrorScope errors;
  __FUNC_CALL_TRACE__();
  if (!address) {
    dobby::record_error("destroy.arguments", 0);
    ERROR_LOG("address is 0x0");
    return -1;
  }

  features::arm_thumb_fix_addr(address);
  features::apple::arm64e_pac_strip(address);

  const int recovered = dobby::recover_elf_tail(reinterpret_cast<uintptr_t>(address));
  if (recovered < 0) {
    dobby::ensure_error("destroy.tail_recovery", reinterpret_cast<uintptr_t>(address));
    return -1;
  }

  auto entry = gInterceptor.find((addr_t)address);
  if (entry) {
    if (!entry->restore_orig_code()) {
      dobby::ensure_error("destroy.entry", entry->addr);
      return -1;
    }
    gInterceptor.remove((addr_t)address);
    // FIXME: delete entry safely
    // delete entry;
    return errors.finish(0);
  }

  if (recovered == 0)
    dobby::record_error("destroy.not_found", reinterpret_cast<uintptr_t>(address));
  return errors.finish(recovered > 0 ? 0 : -1);
}

PUBLIC int dobby_reserve_near_trampoline(void *target) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
#if defined(TARGET_ARCH_ARM64)
  constexpr size_t range = 128uLL * 1024u * 1024u;
  const auto anchor = reinterpret_cast<addr_t>(target);
  if (anchor < range || anchor > UINTPTR_MAX - range)
    return -1;
  return gNearMemoryAllocator.reserveNearCode(16, MemRange(anchor - range, range * 2), anchor) ? 0 : -1;
#else
  return -1;
#endif
}

PUBLIC void dobby_set_options(bool enable_near_trampoline, dobby_alloc_near_code_callback_t alloc_near_code_callback) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  dobby_set_near_trampoline(enable_near_trampoline);
  dobby_register_alloc_near_code_callback(alloc_near_code_callback);
}

PUBLIC uintptr_t placeholder() {
  uintptr_t x = 0;
  x += (uintptr_t)&DobbyHook;
  x += (uintptr_t)&DobbyInstrument;
  x += (uintptr_t)&dobby_set_near_trampoline;
  x += (uintptr_t)&dobby_set_near_trampoline_required;
  x += (uintptr_t)&common_closure_bridge_handler;
  x += (uintptr_t)&dobby_register_alloc_near_code_callback;
  return x;
}
