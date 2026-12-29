#pragma once

#include <cstddef>
#include <cstdint>

namespace lemon::bootstrap {

void* get_cached_injection_target(uint32_t id);

// Mirrors Class_FromIl2CppType_Hook.Il2CppType on arm64.
struct il2cpp_type_view {
    const void* data;
    uint16_t attrs;
    uint8_t type;
    uint8_t bits;
};
static_assert(sizeof(il2cpp_type_view) == 16 && offsetof(il2cpp_type_view, attrs) == 8 &&
              offsetof(il2cpp_type_view, type) == 10 && offsetof(il2cpp_type_view, bits) == 11);

struct injection_hook {
    void* replacement;
    void* original = nullptr;
    void* managed = nullptr;

    template<class Attach>
    int attach(void* address, void* detour, Attach install) {
        if (managed) return -1;
        managed = detour;
        const int status = install(address, replacement, &original);
        if (status != 0) clear();
        return status;
    }

    void clear() {
        original = nullptr;
        managed = nullptr;
    }
};

inline void* fast_get_type_info_detour(int32_t index);
inline void* fast_from_il2cpp_type_detour(const il2cpp_type_view* type, bool throw_on_error);
inline injection_hook type_info_hook{reinterpret_cast<void*>(&fast_get_type_info_detour)};
inline injection_hook from_type_hook{reinterpret_cast<void*>(&fast_from_il2cpp_type_detour)};

inline injection_hook* injection_hook_for(void* target) {
    if (target == get_cached_injection_target(2)) return &type_info_hook;
    if (target == get_cached_injection_target(3)) return &from_type_hook;
    return nullptr;
}

inline void* fast_get_type_info_detour(int32_t index) {
    using function = decltype(&fast_get_type_info_detour);
    if (index >= 0) [[likely]] return reinterpret_cast<function>(type_info_hook.original)(index);
    return reinterpret_cast<function>(type_info_hook.managed)(index);
}

inline void* fast_from_il2cpp_type_detour(const il2cpp_type_view* type, bool throw_on_error) {
    using function = decltype(&fast_from_il2cpp_type_detour);
    // Check the full signed word. A Scudo top-byte tag can set the sign bit
    // on a real pointer, but only small negative values are injected tokens.
    if (type && (type->type == 0x12 || type->type == 0x11)) {
        const auto token = reinterpret_cast<intptr_t>(type->data);
        if (token < 0 && token >= -1048576)
            return reinterpret_cast<function>(from_type_hook.managed)(type, throw_on_error);
    }
    return reinterpret_cast<function>(from_type_hook.original)(type, throw_on_error);
}

}  // namespace lemon::bootstrap
