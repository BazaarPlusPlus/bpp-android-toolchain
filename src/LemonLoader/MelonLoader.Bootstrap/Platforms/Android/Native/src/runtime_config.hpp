#pragma once

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <map>
#include <string>
#include <string_view>
#include "utf.hpp"

namespace lemon::bootstrap {

using runtime_properties = std::map<std::string, std::string>;

template<class Apply>
void apply_coreclr_overrides(std::istream& input, Apply apply) {
    std::string line;
    while (std::getline(input, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        const auto separator = line.find('=');
        if (separator == std::string::npos || separator <= 7 || line.compare(0, 7, "DOTNET_") ||
            line.find('\0') != std::string::npos) continue;
        const auto key = line.substr(0, separator);
        if (key.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_", 7)
                != std::string::npos) continue;
        apply(key, line.substr(separator + 1));
    }
}

// Read only scalar runtimeOptions.configProperties. Walk other objects and
// arrays without materializing a DOM or matching lookalike keys at other paths.
class runtime_config_reader {
    enum class scope { root, options, properties, skip };
    std::istream& input;
    runtime_properties parsed;

    bool take(char c) {
        if ((input >> std::ws).peek() != c) return false;
        input.get();
        return true;
    }

    bool read_string(std::string& text) {
        if (!take('"')) return false;
        char c;
        while (input.get(c)) {
            if (c == '"') return true;
            if (static_cast<unsigned char>(c) < 32) return false;
            if (c != '\\') { text += c; continue; }
            if (!input.get(c)) return false;
            if (c == 'u') {
                uint16_t unit = 0;
                for (int i = 0; i < 4; ++i) {
                    if (!input.get(c)) return false;
                    const auto digit = std::string_view("0123456789abcdefABCDEF").find(c);
                    if (digit == std::string_view::npos) return false;
                    unit = unit * 16 + (digit < 16 ? digit : digit - 6);
                }
                if (!unit) return false;
                text += utf16_to_utf8(&unit, 1);
            } else {
                const auto i = std::string_view("\"\\/bfnrt").find(c);
                if (i == std::string_view::npos) return false;
                text += "\"\\/\b\f\n\r\t"[i];
            }
        }
        return false;
    }

    bool value(scope where, int depth, const std::string& key = {}) {
        if (depth > 64) return false;
        if (take('{')) {
            if (take('}')) return true;
            do {
                std::string name;
                if (!read_string(name) || !take(':')) return false;
                auto child = scope::skip;
                if (where == scope::root && name == "runtimeOptions") child = scope::options;
                if (where == scope::options && name == "configProperties") child = scope::properties;
                if (!value(child, depth + 1, where == scope::properties ? name : "")) return false;
            } while (take(','));
            return take('}');
        }
        if (where != scope::skip) return false;
        if (take('[')) {
            if (take(']')) return true;
            do {
                if (!value(scope::skip, depth + 1)) return false;
            } while (take(','));
            return take(']');
        }
        std::string text;
        if (input.peek() == '"') {
            if (!read_string(text)) return false;
        } else {
            while (input && std::string_view(" \t\r\n,]}").find(input.peek()) == std::string_view::npos) {
                if (input.peek() == EOF) return false;
                text += static_cast<char>(input.get());
            }
            if (text == "null") return true;
            if (text != "true" && text != "false") {
                char* end = nullptr;
                std::strtod(text.c_str(), &end);
                if (text.empty() || end != text.data() + text.size()) return false;
            }
        }
        if (!key.empty()) parsed[key] = text;
        return true;
    }

public:
    explicit runtime_config_reader(std::istream& stream) : input(stream) {}

    bool read(runtime_properties& properties) {
        if (!value(scope::root, 0) || !(input >> std::ws).eof()) return false;
        for (const auto& [key, text] : parsed) {
            if (!properties.emplace(key, text).second) continue; // Native host keys win.
            static constexpr std::pair<const char*, const char*> jit_settings[] = {
                {"System.Runtime.TieredCompilation", "DOTNET_TieredCompilation"},
                {"System.Runtime.TieredCompilation.QuickJit", "DOTNET_QuickJit"},
                {"System.Runtime.TieredCompilation.QuickJitForLoops", "DOTNET_QuickJitForLoops"},
                {"System.Runtime.TieredPGO", "DOTNET_TieredPGO"},
            };
            for (const auto& [property, variable] : jit_settings) {
                if (key != property) continue;
                if (text == "true" || text == "1") setenv(variable, "1", 0);
                if (text == "false" || text == "0") setenv(variable, "0", 0);
            }
        }
        return true;
    }
};

}  // namespace lemon::bootstrap
