#pragma once

#include "dobby/common.h"
#include "dobby/error.h"
#include "InterceptRouting/InterceptRouting.h"
#include "TrampolineBridge/ClosureTrampolineBridge/ClosureTrampoline.h"

struct InstrumentRouting : InterceptRouting {
  ClosureTrampoline *instrument_tramp = nullptr;

  InstrumentRouting(Interceptor::Entry *entry, dobby_instrument_callback_t pre_handler) : InterceptRouting(entry) {
  }

  ~InstrumentRouting() {
    if (instrument_tramp) {
      // TODO: free code block
      delete instrument_tramp;
    }
  }

  addr_t TrampolineTarget() override {
    return instrument_tramp->addr();
  }

  void GenerateInstrumentClosureTrampoline() {
    __FUNC_CALL_TRACE__();
    instrument_tramp = ::GenerateInstrumentClosureTrampoline(entry);
    if (!instrument_tramp)
      error = 1;
  }

  void BuildRouting() {
    __FUNC_CALL_TRACE__();
    GenerateInstrumentClosureTrampoline();
    if (error)
      return;

    if (!GenerateTrampoline())
      return;

    GenerateRelocatedCode();
    if (error)
      return;

    BackupOriginCode();
  }
};

PUBLIC inline int DobbyInstrument(void *address, dobby_instrument_callback_t pre_handler) {
  std::lock_guard<std::recursive_mutex> lock(gDobbyMutationMutex);
  dobby::ErrorScope errors;
  __FUNC_CALL_TRACE__();
  if (!address) {
    dobby::record_error("instrument.arguments", 0);
    ERROR_LOG("address is 0x0.");
    return -1;
  }

  features::apple::arm64e_pac_strip(address);
  if (dobby::elf_tail_recovery_pending(reinterpret_cast<uintptr_t>(address))) {
    dobby::record_error("instrument.pending_recovery", reinterpret_cast<uintptr_t>(address));
    return -2;
  }
  auto entry = gInterceptor.find((addr_t)address);
  if (entry) {
    if (entry->recovery_required) {
      dobby::record_error("instrument.pending_entry_recovery", entry->addr);
      return -2;
    }
    dobby::record_error("instrument.already_installed", reinterpret_cast<uintptr_t>(address));
    ERROR_LOG("%p already been instrumented.", address);
    return -1;
  }
  features::android::make_memory_readable(address, 4);

  DEBUG_LOG("----- [DobbyInstrument: %p] -----", address);

  entry = new Interceptor::Entry((addr_t)address);
  entry->pre_handler = pre_handler;

  auto routing = new InstrumentRouting(entry, pre_handler);
  routing->BuildRouting();
  if (routing->error) {
    ERROR_LOG("build routing error.");
    dobby::ensure_error("instrument.build", entry->addr);
    const bool recovered = routing->CleanupFailedPreparation();
    delete routing;
    delete entry;
    return recovered ? -1 : -2;
  }
  const auto activation_errors = dobby::error_state.revision;
  routing->Active();
  if (routing->error) {
    ERROR_LOG("activate routing error.");
    dobby::ensure_error("instrument.activate", entry->addr, activation_errors);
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

  gInterceptor.add(entry);

  return errors.finish(0);
}
