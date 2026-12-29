#include "runtime_config.hpp"
#include "injection_hooks.hpp"

#include <cassert>
#include <sstream>

using namespace lemon::bootstrap;

static int native_result, managed_result;

static void* native_index(int32_t) { return &native_result; }
static void* managed_index(int32_t) { return &managed_result; }
static void* native_type(const il2cpp_type_view*, bool flag) { assert(flag); return &native_result; }
static void* managed_type(const il2cpp_type_view*, bool flag) { assert(flag); return &managed_result; }

void* lemon::bootstrap::get_cached_injection_target(uint32_t id) {
    return id == 2 ? reinterpret_cast<void*>(&native_index) : reinterpret_cast<void*>(&native_type);
}

static void test_hooks() {
    auto install = [](void* target, void* replacement, void** original) {
        assert(replacement == injection_hook_for(target)->replacement);
        *original = target;
        return 0;
    };
    assert(!injection_hook_for(&native_result));
    auto* index = injection_hook_for(get_cached_injection_target(2));
    auto* type = injection_hook_for(get_cached_injection_target(3));
    assert(!index->attach(get_cached_injection_target(2), reinterpret_cast<void*>(&managed_index), install));
    assert(!type->attach(get_cached_injection_target(3), reinterpret_cast<void*>(&managed_type), install));
    assert(fast_get_type_info_detour(0) == &native_result);
    assert(fast_get_type_info_detour(1234) == &native_result);
    assert(fast_get_type_info_detour(-2) == &managed_result);
    assert(fast_get_type_info_detour(-100) == &managed_result);
    assert(fast_from_il2cpp_type_detour(nullptr, true) == &native_result);
    auto check = [](uint8_t kind, intptr_t token, void* expected) {
        il2cpp_type_view view{reinterpret_cast<void*>(token), 0, kind, 0};
        assert(fast_from_il2cpp_type_detour(&view, true) == expected);
    };
    check(0x15, 0xb400007a12345678ULL, &native_result);
    check(0x12, 0xb400007a12345678ULL, &native_result);
    check(0x15, -2, &native_result);
    check(0x12, 5, &native_result);
    check(0x11, -2, &managed_result);
    check(0x12, -100, &managed_result);
    check(0x12, -1048576, &managed_result);
    check(0x12, -1048577, &native_result);
    index->clear();
    type->clear();
    assert(!index->original && !index->managed && !type->original && !type->managed);
}

static void test_config() {
    std::istringstream env("\n# comment\r\nPATH=bad\nDOTNET_=bad\nDOTNET_X-Y=bad\n"
                           "DOTNET_A B=bad\nDOTNET_A\nDOTNET_QuickJit=1\r\nDOTNET_key_2=a=b\n");
    runtime_properties overrides;
    apply_coreclr_overrides(env, [&](const auto& key, const auto& value) { overrides[key] = value; });
    assert(overrides.size() == 2 && overrides.at("DOTNET_key_2") == "a=b");
    setenv("DOTNET_QuickJit", overrides.at("DOTNET_QuickJit").c_str(), 1);
    unsetenv("DOTNET_TieredCompilation");
    unsetenv("DOTNET_QuickJitForLoops");
    unsetenv("DOTNET_TieredPGO");
    runtime_properties properties{{"APP_PATHS", "host"}, {"PINVOKE_OVERRIDE", "123"}};
    std::istringstream config(R"({
        "configProperties":{"wrong":1},
        "runtimeOptions":{"frameworks":[{"name":"Microsoft.NETCore.App"}],"configProperties":{
            "APP_PATHS":"ignored", "PINVOKE_OVERRIDE":0, "Example":"a\"b", "Limit":42,
            "System.Runtime.TieredCompilation":true, "System.Runtime.TieredCompilation.QuickJit":false,
            "System.Runtime.TieredCompilation.QuickJitForLoops":false, "System.Runtime.TieredPGO":true
        }}
    })");
    assert(runtime_config_reader(config).read(properties));
    assert(properties.at("APP_PATHS") == "host" && properties.at("PINVOKE_OVERRIDE") == "123");
    assert(properties.at("Example") == "a\"b" && properties.at("Limit") == "42" && !properties.count("wrong"));
    assert(std::string(getenv("DOTNET_QuickJit")) == "1");
    assert(std::string(getenv("DOTNET_TieredCompilation")) == "1");
    assert(std::string(getenv("DOTNET_QuickJitForLoops")) == "0");
    assert(std::string(getenv("DOTNET_TieredPGO")) == "1");
    std::istringstream bad(R"({"runtimeOptions":{"configProperties":{"partial":true,}}})");
    assert(!runtime_config_reader(bad).read(properties) && !properties.count("partial"));
}

int main() {
    test_config();
    test_hooks();
}
