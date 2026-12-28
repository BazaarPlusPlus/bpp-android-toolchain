#pragma once
#include "deployment_policy.hpp"
#include <filesystem>
#include <optional>
#include <string>
#include <vector>

namespace lemon::bootstrap {
struct DeploymentEntry {
    std::string path;
    deployment::Policy policy = deployment::Policy::seed;
};
struct PayloadDescriptor {
    std::string runtime_rid = "android-arm64";
    std::string deployment_stamp;
    std::vector<DeploymentEntry> deployment_files;
    bool deployment_valid = true;
};
// Trees the host installed in a content-addressed directory, used in place instead of APK assets.
struct RuntimeDirectories {
    std::filesystem::path root;
    std::filesystem::path net6;
    std::filesystem::path dependencies;
    std::filesystem::path dotnet;
    std::filesystem::path interop;
};
// Leaves the result empty when LEMONLOADER_RUNTIME_DIR is unset; returns false when it is set but unusable.
bool resolve_runtime_directories(std::optional<RuntimeDirectories>& result);
bool publish_link(const std::filesystem::path& target, const std::filesystem::path& link);
bool publish_runtime_directories(const RuntimeDirectories& directories);
bool is_safe_relative_path(const std::string& value);
bool deploy_assets_if_changed(const std::filesystem::path& base, const PayloadDescriptor& payload);
bool deploy_from_directory(const std::filesystem::path& base, const PayloadDescriptor& payload,
                           const std::filesystem::path& source);
std::string apk_update_stamp();
}  // namespace lemon::bootstrap
