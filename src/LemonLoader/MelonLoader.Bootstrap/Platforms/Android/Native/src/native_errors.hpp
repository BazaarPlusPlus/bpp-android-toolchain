#pragma once
#include <android/log.h>
#include <cstdio>
#include <exception>
#include <string>
#include <utility>

extern "C" const char* DobbyGetLastError();

namespace lemon::bootstrap {
void log_error(const std::string& message);
[[noreturn]] void abort_with_diagnostic(const char* message) noexcept;

inline void report_native_exception(const char* context, const char* detail) noexcept {
    char message[1536]{};
    std::snprintf(message, sizeof(message), "%s: %s", context, detail ? detail : "unknown native exception");
    try { log_error(message); }
    catch (...) { __android_log_write(ANDROID_LOG_ERROR, "LemonLoader", message); }
}

inline void check_hook_result(int status, const char* context, void* target, void* detour) noexcept {
    if (status == 0) return;
    const char* diagnostic = DobbyGetLastError();
    char detail[1024]{};
    std::snprintf(detail, sizeof(detail),
        "DobbyHook failed with status %d (target=%p, detour=%p); %s%s",
        status, target, detour, diagnostic && *diagnostic ? diagnostic : "internal diagnostic unavailable",
        status == -2 ? "; unrecovered hook state; stopping before execution can continue." : "");
    if (status == -2) {
        char message[1536]{};
        std::snprintf(message, sizeof(message), "%s: %s", context, detail);
        abort_with_diagnostic(message);
    }
    report_native_exception(context, detail);
}

template<typename Result, typename Action>
Result native_boundary(const char* context, Result failure, Action&& action) noexcept {
    try { return std::forward<Action>(action)(); }
    catch (const std::exception& exception) { report_native_exception(context, exception.what()); }
    catch (...) { report_native_exception(context, nullptr); }
    return failure;
}
template<typename Action>
void native_boundary(const char* context, Action&& action) noexcept {
    native_boundary(context, false, [&]() { std::forward<Action>(action)(); return true; });
}
}  // namespace lemon::bootstrap
