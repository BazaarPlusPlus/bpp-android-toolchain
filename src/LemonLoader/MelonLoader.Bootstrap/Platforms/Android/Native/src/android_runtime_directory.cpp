#include "state.hpp"
#include "android_payload.hpp"
#include "android_assets.hpp"

#include <algorithm>
#include <cstdlib>

namespace lemon::bootstrap {
namespace {
// The APK route rejects an empty runtime tree too; an empty one here is an incomplete install.
bool is_populated_directory(const std::filesystem::path& path) {
    std::error_code error;
    if (!std::filesystem::is_directory(path, error) || error) return false;
    const std::filesystem::directory_iterator first(path, error);
    return !error && first != std::filesystem::directory_iterator{};
}

bool is_within(const std::filesystem::path& path, const std::filesystem::path& directory) {
    return std::mismatch(directory.begin(), directory.end(), path.begin(), path.end()).first == directory.end();
}

std::filesystem::path environment_directory(const char* name) {
    const char* value = std::getenv(name);
    auto path = std::filesystem::path(value == nullptr ? "" : value).lexically_normal();
    return path.has_filename() ? path : path.parent_path();
}
}  // namespace

bool resolve_runtime_directories(std::optional<RuntimeDirectories>& result) {
    result.reset();
    RuntimeDirectories directories;
    directories.root = environment_directory("LEMONLOADER_RUNTIME_DIR");
    if (directories.root.empty()) return true;
    directories.interop = environment_directory("LEMONLOADER_INTEROP_DIR");
    if (directories.interop.empty()) directories.interop = directories.root / "runtime/interop";
    directories.net6 = directories.root / "runtime/loader/net6";
    directories.dependencies = directories.root / "runtime/loader/Dependencies";
    directories.dotnet = directories.root / "runtime/dotnet";

    const auto reject = [](const std::filesystem::path& path, const char* reason) {
        log_error("LEMONLOADER_RUNTIME_DIR cannot be used: '" + path.string() + "' " + reason);
        return false;
    };
    std::error_code error;
    if (!directories.root.is_absolute()) return reject(directories.root, "is not an absolute path");
    if (!directories.interop.is_absolute()) return reject(directories.interop, "is not an absolute path");
    if (!std::filesystem::is_regular_file(directories.root / "payload.json", error))
        return reject(directories.root / "payload.json", "is missing or not a file");
    const auto loader = std::filesystem::weakly_canonical(
        std::filesystem::path(runtime_paths.base_directory) / "MelonLoader", error);
    if (error) return reject(runtime_paths.base_directory, "could not be resolved");
    for (const auto& directory : {directories.net6, directories.dependencies, directories.dotnet, directories.interop}) {
        if (!is_populated_directory(directory)) return reject(directory, "is missing, empty or not a directory");
        // Publishing a link replaces what is at the destination, so it must never be its own target.
        const auto resolved = std::filesystem::canonical(directory, error);
        if (error) return reject(directory, "could not be resolved");
        if (is_within(resolved, loader)) return reject(directory, "is inside the directory that links to it");
    }
    result = std::move(directories);
    return true;
}

bool publish_link(const std::filesystem::path& target, const std::filesystem::path& link) {
    const auto name = link.filename().string();
    const auto temporary = link.parent_path() / (".lemon-link-" + name);
    const auto previous = link.parent_path() / (".lemon-previous-" + name);
    std::error_code error;
    const auto fail = [&](const char* operation) {
        log_error(std::string(operation) + " for runtime link '" + link.string() + "' -> '" + target.string() +
                  "': " + error.message() + " (errno=" + std::to_string(error.value()) + ")");
        return false;
    };
    const auto status = std::filesystem::symlink_status(link, error);
    if (status.type() == std::filesystem::file_type::none) return fail("Inspect destination");
    error.clear();
    const bool current = std::filesystem::is_symlink(status) &&
        std::filesystem::read_symlink(link, error) == target && !error;
    if (!current) {
        std::filesystem::create_directories(link.parent_path(), error);
        if (error) return fail("Create parent directory");
        std::filesystem::remove(temporary, error);
        if (error) return fail("Remove interrupted link");
        std::filesystem::create_directory_symlink(target, temporary, error);
        if (error) return fail("Create link");
        // rename() replaces a link or file atomically, but not a directory extracted by an earlier version.
        const bool extracted = std::filesystem::is_directory(status);
        if (extracted) {
            std::filesystem::remove_all(previous, error);
            if (!error) std::filesystem::rename(link, previous, error);
        }
        if (!error) {
            std::filesystem::rename(temporary, link, error);
            if (error && extracted) {
                std::error_code restore_error;
                std::filesystem::rename(previous, link, restore_error);
            }
        }
        if (error) {
            fail("Publish link");
            std::filesystem::remove(temporary, error);
            return false;
        }
    }
    // Also collects what an interrupted earlier launch left behind.
    for (const auto& obsolete : {previous, link.parent_path() / (".lemon-staging-" + name)}) {
        std::filesystem::remove_all(obsolete, error);
        if (error) log_line("[WARNING] Could not remove '" + obsolete.string() + "': " + error.message());
    }
    return true;
}

bool publish_runtime_directories(const RuntimeDirectories& directories) {
    const auto base = std::filesystem::path(runtime_paths.base_directory);
    const auto loader = base / "MelonLoader";
    std::error_code error;
    // The links replace what these APK stamps describe; without them the APK route extracts again if it returns.
    for (const auto* stamp : {".lemonloader-loader-net6-hash", ".lemonloader-loader-dependencies-hash",
                              ".lemonloader-interop-hash"}) {
        std::filesystem::remove(base / stamp, error);
        if (error) {
            log_error("Could not retire the extraction stamp '" + (base / stamp).string() + "': " + error.message());
            return false;
        }
    }
    if (!publish_link(directories.net6, loader / "net6") ||
        !publish_link(directories.dependencies, loader / "Dependencies") ||
        !publish_link(directories.interop, loader / "Il2CppAssemblies")) return false;
    // CoreCLR runs in place. prepare_android_runtime() exports this path before the runtime starts.
    runtime_paths.dotnet_directory = directories.dotnet.string();

    const auto legacy = loader / "dotnet";
    if (std::filesystem::is_directory(std::filesystem::symlink_status(legacy, error))) {
        std::filesystem::remove_all(legacy, error);
        if (error) log_line("[WARNING] Could not remove '" + legacy.string() + "': " + error.message());
    }
    return true;
}
}  // namespace lemon::bootstrap
