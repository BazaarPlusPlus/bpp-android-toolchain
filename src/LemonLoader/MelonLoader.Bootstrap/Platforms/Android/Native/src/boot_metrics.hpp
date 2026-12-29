#pragma once

#include "state.hpp"
#include <cinttypes>
#include <cstdio>
#include <ctime>

namespace lemon::bootstrap {

inline uint64_t monotonic_ns() {
    timespec now{};
    clock_gettime(CLOCK_MONOTONIC, &now);
    return uint64_t(now.tv_sec) * 1000000000 + now.tv_nsec;
}

// Shared across translation units, set once by the process-scoped bootstrap.
inline uint64_t boot_t0_ns = 0;

inline void boot_metric(const char* phase, uint64_t now = monotonic_ns()) {
    char message[160];
    const auto hundredths_ms = (now - boot_t0_ns + 5000) / 10000;
    std::snprintf(message, sizeof(message),
        "[BPP_BOOT_METRIC] phase=%s mono_ns=%" PRIu64 " elapsed_ms=%" PRIu64 ".%02" PRIu64,
        phase, now, hundredths_ms / 100, hundredths_ms % 100);
    log_line(message);
}

}  // namespace lemon::bootstrap
