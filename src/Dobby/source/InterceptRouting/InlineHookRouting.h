#pragma once

#include "dobby/common.h"
#include "dobby/error.h"
#include "InterceptRouting/InterceptRouting.h"
#include "TrampolineBridge/ClosureTrampolineBridge/ClosureTrampoline.h"

struct InlineHookRouting : InterceptRouting {
  addr_t fake_func;

  InlineHookRouting(Interceptor::Entry *entry, addr_t fake_func) : InterceptRouting(entry), fake_func(fake_func) {
  }

  ~InlineHookRouting() = default;

  addr_t TrampolineTarget() override {
    return fake_func;
  }

  void BuildRouting() {
    __FUNC_CALL_TRACE__();

    if (!GenerateTrampoline())
      return;

    GenerateRelocatedCode();
    if (error)
      return;

    BackupOriginCode();
  }
};

PUBLIC inline int DobbyHook(void *address, void *fake_func, void **out_origin_func) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  dobby::ErrorScope errors;
  __FUNC_CALL_TRACE__();
  if (!address) {
    dobby::record_error("hook.arguments", 0);
    ERROR_LOG("address is 0x0");
    return -1;
  }

  features::apple::arm64e_pac_strip(address);
  features::apple::arm64e_pac_strip(fake_func);
  if (dobby::elf_tail_recovery_pending(reinterpret_cast<uintptr_t>(address))) {
    dobby::record_error("hook.pending_recovery", reinterpret_cast<uintptr_t>(address));
    return -2;
  }
  auto entry = gInterceptor.find((addr_t)address);
  if (entry) {
    if (entry->recovery_required) {
      dobby::record_error("hook.pending_entry_recovery", entry->addr);
      return -2;
    }
    dobby::record_error("hook.already_installed", reinterpret_cast<uintptr_t>(address));
    ERROR_LOG("%p already been hooked.", address);
    return -1;
  }
  features::android::make_memory_readable(address, 4);

  DEBUG_LOG("----- [DobbyHook: %p] -----", address);

  entry = new Interceptor::Entry((addr_t)address);
  entry->fake_func_addr = (addr_t)fake_func;

  auto routing = new InlineHookRouting(entry, (addr_t)fake_func);
  routing->BuildRouting();
  if (routing->error) {
    ERROR_LOG("build routing error.");
    dobby::ensure_error("hook.build", entry->addr);
    const bool recovered = routing->CleanupFailedPreparation();
    delete routing;
    delete entry;
    return recovered ? -1 : -2;
  }
  const auto activation_errors = dobby::error_state.revision;
  routing->Active();
  if (routing->error) {
    ERROR_LOG("activate routing error.");
    dobby::ensure_error("hook.activate", entry->addr, activation_errors);
    if (!entry->restore_orig_code()) {
      entry->routing = routing;
      gInterceptor.add(entry);
      return -2;
    }
    delete routing;
    delete entry;
    return -1;
  }
  entry->routing = routing;

  if (out_origin_func) {
    *out_origin_func = (void *)entry->relocated.addr();
    features::apple::arm64e_pac_strip_and_sign(*out_origin_func);
  }

  gInterceptor.add(entry);

  return errors.finish(0);
}
