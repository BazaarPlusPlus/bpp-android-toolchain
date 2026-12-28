// LEMONLOADER_RUNTIME_DIR: content-addressed trees used in place, against the actual bootstrap sources.
#include "payload_fixture.hpp"

namespace {
namespace fs = std::filesystem;
using namespace lemon::bootstrap;

bool is_link_to(const fs::path& link, const fs::path& target) {
    return fs::is_symlink(fs::symlink_status(link)) && fs::read_symlink(link) == target;
}
bool present(const fs::path& path) { return fs::symlink_status(path).type() != fs::file_type::not_found; }
void set_directories(const fs::path& runtime, const fs::path& interop) {
    assert(setenv("LEMONLOADER_RUNTIME_DIR", runtime.c_str(), 1) == 0);
    if (interop.empty()) unsetenv("LEMONLOADER_INTEROP_DIR");
    else assert(setenv("LEMONLOADER_INTEROP_DIR", interop.c_str(), 1) == 0);
}
fs::path make_tree(const fs::path& store, const std::string& name, const std::string& version, bool interop = true) {
    const auto tree = store / name;
    write(tree / "payload.json", "fixture JSON supplied through fake JSONObject");
    write(tree / "runtime/loader/net6/Host.dll", "host " + version);
    write(tree / "runtime/loader/Dependencies/SupportModules/Il2Cpp.dll", "support " + version);
    write(tree / "runtime/dotnet/shared/Microsoft.NETCore.App/11/System.Private.CoreLib.dll", "runtime " + version);
    if (interop) write(tree / "runtime/interop/Game.dll", "interop " + version);
    write(tree / "deployment/Plugins/Updater.dll", "updater " + version);
    return tree;
}
// One game installation with its own external and internal storage.
struct Game {
    fs::path base, internal, loader;
    explicit Game(const fs::path& directory)
        : base(directory / "external"), internal(directory / "internal"), loader(base / "MelonLoader") {
        fs::create_directories(base); fs::create_directories(internal);
        start();
    }
    void start() const {
        runtime_paths.base_directory = base.string();
        runtime_paths.internal_data_directory = internal.string();
        runtime_paths.dotnet_directory = (internal / "dotnet").string();
        runtime_paths.loader_disabled = false;
        error.clear();
    }
    bool launch() const { start(); return extract_runtime_assets(); }
};
}  // namespace

int main(int argc, char** argv) {
    assert(argc == 2);
    const fs::path work = fs::absolute(argv[1]);
    const auto store = work / "store";
    FakeJava java;
    runtime_paths.package_name = "game";
    root->fields = {{"formatVersion", "9"}, {"runtimeRid", "linux-bionic-arm64"}};
    const auto v1 = make_tree(store, "aaaa", "v1");
    policy("Plugins/Updater.dll", "refresh"); // The default policy, seed, never replaces an existing file.

    {
        const Game game(work / "happy");
        set_directories(v1, {});
        assert(game.launch() && !runtime_paths.loader_disabled && error.empty());
        assert(is_link_to(game.loader / "net6", v1 / "runtime/loader/net6"));
        assert(is_link_to(game.loader / "Dependencies", v1 / "runtime/loader/Dependencies"));
        assert(is_link_to(game.loader / "Il2CppAssemblies", v1 / "runtime/interop"));
        assert(read(game.loader / "net6/Host.dll") == "host v1");
        assert(runtime_paths.dotnet_directory == (v1 / "runtime/dotnet").string());
        assert(runtime_paths.runtime_rid == "linux-bionic-arm64");
        assert(!present(game.internal / "dotnet") && !present(game.loader / "dotnet"));
        assert(asset_reads == 0 && asset_lists == 0);
        std::cout << "PASS runtime directory is linked and used in place without reading the APK\n";

        assert(!fs::is_symlink(fs::symlink_status(game.base / "Plugins/Updater.dll")));
        assert(read(game.base / "Plugins/Updater.dll") == "updater v1");
        assert(read(game.base / ".lemonloader-deployment-state/.revision") == v1.string() + "\n");
        assert(std::string(std::getenv("MELONLOADER_APK_UPDATE_TOKEN")) == "apk-1234");
        std::cout << "PASS deployment is stamped with the directory while the update token stays keyed to the game\n";

        const auto written = fs::last_write_time(game.base / "Plugins/Updater.dll");
        const auto inode_time = fs::last_write_time(game.loader);
        const auto hash_count = hashes;
        write(game.base / "UserData/keep.cfg", "user");
        ++update_time;
        assert(game.launch() && hashes == hash_count);
        assert(fs::last_write_time(game.loader) == inode_time);
        assert(fs::last_write_time(game.base / "Plugins/Updater.dll") == written);
        assert(std::string(std::getenv("MELONLOADER_APK_UPDATE_TOKEN")) == "apk-1235");
        std::cout << "PASS unchanged directory republishes nothing, even after a game update\n";

        const auto interop = work / "interop/bbbb";
        write(interop / "Game.dll", "interop v2");
        const auto net6 = fs::last_write_time(game.loader / "net6/Host.dll");
        set_directories(v1, interop);
        assert(game.launch() && is_link_to(game.loader / "Il2CppAssemblies", interop));
        assert(read(game.loader / "Il2CppAssemblies/Game.dll") == "interop v2");
        assert(is_link_to(game.loader / "net6", v1 / "runtime/loader/net6"));
        assert(fs::last_write_time(game.loader / "net6/Host.dll") == net6);
        assert(fs::last_write_time(game.base / "Plugins/Updater.dll") == written && hashes == hash_count);
        assert(read(v1 / "runtime/interop/Game.dll") == "interop v1");
        std::cout << "PASS interop-only swap replaces one link and leaves both content trees untouched\n";

        const auto v2 = make_tree(store, "cccc", "v2", false);
        set_directories(v2, interop);
        assert(game.launch() && read(game.loader / "net6/Host.dll") == "host v2");
        assert(read(game.base / "Plugins/Updater.dll") == "updater v2");
        assert(read(game.base / "UserData/keep.cfg") == "user");
        assert(runtime_paths.dotnet_directory == (v2 / "runtime/dotnet").string());
        assert(read(v1 / "runtime/loader/net6/Host.dll") == "host v1" && read(v1 / "payload.json") == read(v2 / "payload.json"));
        std::cout << "PASS new directory switches links and redeploys without changing the previous directory\n";

        write(game.base / "Plugins/Updater.dll", "locally edited");
        const auto v3 = make_tree(store, "dd..dd", "v3");
        set_directories(v3, {});
        assert(game.launch() && !runtime_paths.loader_disabled && read(game.base / "Plugins/Updater.dll") == "updater v3");
        for (const auto& tree : {v1, v2, v3})
            assert(present(tree / "payload.json") && present(tree / "deployment/Plugins/Updater.dll") &&
                   present(tree / "runtime/dotnet/shared"));
        std::cout << "PASS replacing an edited deployment file never touches a content directory\n";
    }
    {
        const Game game(work / "upgrade");
        write(game.loader / "net6/Host.dll", "extracted"); write(game.loader / "net6/Obsolete.dll", "extracted");
        write(game.loader / "Dependencies/Old/Helper.dll", "extracted");
        write(game.loader / "Il2CppAssemblies/Game.dll", "extracted");
        write(game.loader / "dotnet/shared/old.so", "extracted");
        write(game.loader / "Latest.log", "keep");
        write(game.loader / ".lemon-previous-net6/stale.dll", "interrupted");
        write(game.loader / ".lemon-staging-Dependencies/stale.dll", "interrupted");
        fs::create_symlink("/nonexistent", game.loader / ".lemon-link-net6");
        write(game.base / ".lemonloader-loader-net6-hash", "apk-1235\n");
        write(game.base / "Mods/User.dll", "user mod");
        set_directories(v1, {});
        assert(game.launch() && !runtime_paths.loader_disabled);
        assert(is_link_to(game.loader / "net6", v1 / "runtime/loader/net6") && !present(game.loader / "net6/Obsolete.dll"));
        assert(is_link_to(game.loader / "Dependencies", v1 / "runtime/loader/Dependencies"));
        assert(is_link_to(game.loader / "Il2CppAssemblies", v1 / "runtime/interop"));
        assert(!present(game.loader / "dotnet") && read(game.loader / "Latest.log") == "keep");
        for (const auto* name : {"net6", "Dependencies", "Il2CppAssemblies"})
            for (const auto* prefix : {".lemon-link-", ".lemon-previous-", ".lemon-staging-"})
                assert(!present(game.loader / (std::string(prefix) + name)));
        assert(read(game.base / "Mods/User.dll") == "user mod");
        std::cout << "PASS upgrade replaces extracted directories, interrupted work and the legacy dotnet tree\n";

        // Rolling the host back to an APK build must not leave the links behind matching stamps.
        for (const auto& [path, value] : std::map<std::string, std::string>{
                 {"runtime/loader/net6/Host.dll", "apk host"}, {"runtime/loader/Dependencies/Helper.dll", "apk helper"},
                 {"runtime/interop/Game.dll", "apk interop"}, {"runtime/dotnet/shared/x.so", "apk runtime"},
                 {"payload.json", "fixture"}, {"deployment/Plugins/Updater.dll", "apk updater"}})
            assets["LemonLoader/" + path] = value;
        for (const bool empty : {true, false}) {
            if (empty) set_directories("", "");
            else { unsetenv("LEMONLOADER_RUNTIME_DIR"); setenv("LEMONLOADER_INTEROP_DIR", "/ignored", 1); }
            assert(game.launch() && !runtime_paths.loader_disabled);
            assert(!fs::is_symlink(fs::symlink_status(game.loader / "net6")) && read(game.loader / "net6/Host.dll") == "apk host");
            assert(read(game.loader / "Il2CppAssemblies/Game.dll") == "apk interop");
            assert(read(game.internal / "dotnet/shared/x.so") == "apk runtime");
            assert(runtime_paths.dotnet_directory == (game.internal / "dotnet").string());
            assert(read(game.base / ".lemonloader-deployment-state/.revision") == "apk-1235\n");
        }
        assert(read(v1 / "runtime/loader/net6/Host.dll") == "host v1" && read(v1 / "runtime/interop/Game.dll") == "interop v1");
        std::cout << "PASS unset or empty variable extracts from the APK, including after a rollback\n";
    }
    {
        const Game game(work / "rejected");
        write(game.loader / "net6/Host.dll", "extracted");
        const auto reads = asset_reads, lists = asset_lists;
        const auto rejects = [&](const char* name, const fs::path& runtime, const fs::path& interop, const std::string& reason) {
            set_directories(runtime, interop);
            const bool rejected = !game.launch();
            if (!rejected || error.find(reason) == std::string::npos) {
                std::cerr << "FAIL " << name << ": " << error << '\n'; std::abort();
            }
            assert(read(game.loader / "net6/Host.dll") == "extracted" && !fs::is_symlink(fs::symlink_status(game.loader / "net6")));
            assert(!present(game.loader / "Dependencies") && !present(game.loader / "Il2CppAssemblies") && !present(game.base / "Plugins"));
            assert(asset_reads == reads && asset_lists == lists);
        };
        int index = 0;
        for (const auto* path : {"payload.json", "runtime/loader/net6", "runtime/loader/Dependencies", "runtime/dotnet", "runtime/interop"}) {
            const auto missing = make_tree(store, "missing" + std::to_string(index), "v1");
            fs::remove_all(missing / path);
            rejects("missing", missing, {}, path);
            if (std::string(path) == "payload.json") fs::create_directories(missing / path); else write(missing / path, "file");
            rejects("wrong type", missing, {}, path);
            if (std::string(path) != "payload.json") {
                fs::remove(missing / path); fs::create_directories(missing / path);
                rejects("empty", missing, {}, path);
            }
            ++index;
        }
        rejects("absent root", store / "absent", {}, "absent");
        rejects("relative root", "relative/tree", {}, "absolute");
        rejects("absent interop", v1, work / "absent-interop", "absent-interop");
        rejects("relative interop", v1, "relative", "absolute");
        rejects("self link", v1, game.loader / "net6", "inside the directory");
        fs::create_directory_symlink(game.loader / "net6", work / "alias");
        rejects("aliased self link", v1, work / "alias", "inside the directory");
        write(store / "invalid/payload.json", "");
        fs::copy(v1 / "runtime", store / "invalid/runtime", fs::copy_options::recursive);
        rejects("empty payload", store / "invalid", {}, "payload");
        root->fields["formatVersion"] = "8";
        rejects("unsupported payload", v1, {}, "");
        root->fields["formatVersion"] = "9";
        std::cout << "PASS missing, empty, mistyped, relative and self-referencing paths fail closed before any change\n";
    }
    {
        const auto tree = make_tree(store, "readonly", "v1");
        for (const auto& entry : fs::recursive_directory_iterator(tree))
            if (entry.is_regular_file()) fs::permissions(entry, fs::perms::owner_read | fs::perms::group_read);
        const Game game(work / "readonly");
        set_directories(tree, {});
        assert(game.launch() && !runtime_paths.loader_disabled);
        assert((fs::status(game.base / "Plugins/Updater.dll").permissions() & fs::perms::owner_write) != fs::perms::none);
        fs::remove_all(tree / "deployment");
        const Game bare(work / "bare");
        assert(bare.launch() && !runtime_paths.loader_disabled && !present(bare.base / "Plugins/Updater.dll"));
        std::cout << "PASS read-only trees deploy editable files and a tree without deployment files is valid\n";

        fs::create_directories(tree / "deployment/Plugins");
        fs::create_symlink("/etc/hostname", tree / "deployment/Plugins/link.dll");
        const Game linked(work / "linked");
        assert(linked.launch() && runtime_paths.loader_disabled && !present(linked.base / "Plugins/link.dll"));
        assert(read(linked.loader / "net6/Host.dll") == "host v1");
        std::cout << "PASS unsupported deployment entries disable mods without blocking the runtime\n";
    }
    {
        const Game game(work / "obstructed");
        set_directories(v1, {});
        write(game.loader / ".lemon-link-net6/keep", "obstruction");
        assert(!game.launch() && error.find("Remove interrupted link") != std::string::npos);
        assert(read(game.loader / ".lemon-link-net6/keep") == "obstruction" && !present(game.loader / "net6"));
        std::cout << "PASS an obstructed link fails closed and reports the operation\n";
    }
    assert(frames == 0 && !pending);
}
