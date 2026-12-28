#include "lemon_bootstrap.h"
#include "state.hpp"
#include "native_errors.hpp"
#include <android/log.h>
#include <cstdlib>
#include <cassert>
#include <csignal>
#include <cstring>
#include <condition_variable>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <mutex>
#include <string>
#include <vector>
#include <thread>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

namespace lemon::bootstrap {
RuntimePaths runtime_paths;
JavaVM* java_vm = nullptr;
}

struct Record { int priority; std::string text; };
std::vector<Record> records;
static int abort_message_fd = -1;
static bool unsafe_log_entry = false, block_log = false, log_entered = false;
static std::mutex block_mutex;
static std::condition_variable block_condition;
extern "C" int __android_log_write(int priority, const char*, const char* text) {
    if (unsafe_log_entry) raise(SIGSEGV);
    if (block_log) {
        std::unique_lock<std::mutex> lock(block_mutex);
        log_entered = true;
        block_condition.notify_one();
        block_condition.wait(lock, [] { return false; });
    }
    records.push_back({priority, text});
    return 0;
}
static int hook_status = -1;
extern "C" int DobbyHook(void*, void*, void**) {
    if (hook_status == -2) unsafe_log_entry = true;
    return hook_status;
}
extern "C" const char* DobbyGetLastError() {
    return "first={stage=patch.write errno=13} last={stage=patch.restore errno=1}";
}
extern "C" void android_set_abort_message(const char* message) {
    assert(abort_message_fd >= 0);
    assert(write(abort_message_fd, message, std::strlen(message)) > 0);
}

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    lemon::bootstrap::runtime_paths.base_directory = argv[1];
    lemon::bootstrap::reset_latest_log();
    lemon::bootstrap::log_line("bootstrap startup");
    lemon::bootstrap::configure_logging(10, false);
    int failures = 0;
    const auto check = [&](const char* name, bool success) {
        std::cout << (success ? "PASS " : "FAIL ") << name << '\n';
        if (!success) ++failures;
    };
    const auto ptr = [](const char16_t* value) { return reinterpret_cast<const uint16_t*>(value); };
    const std::u16string colored = u"\x1b[31mhello\x1b[0m";
    LogMsg(nullptr, ptr(colored.c_str()), colored.size(), nullptr, ptr(u"Mod"), 3, ptr(u"hello"), 5);
    check("logcat receives stripped message", records.back().text == "[Mod] hello");
    LogMsg(nullptr, ptr(u"fallback"), 8, nullptr, nullptr, 0, nullptr, 0);
    check("null stripped message preserves original", records.back().text == "fallback");
    LogMsg(nullptr, ptr(colored.c_str()), colored.size(), nullptr, nullptr, 0, ptr(u""), 0);
    check("empty stripped message remains empty", records.back().text.empty());
    LogError(ptr(u"warning"), 7, ptr(u"Mod"), 3, 1);
    check("warning priority and section", records.back().priority == ANDROID_LOG_WARN && records.back().text == "[WARNING] [Mod] warning");
    LogError(ptr(u"error"), 5, nullptr, 0, 0);
    check("error priority", records.back().priority == ANDROID_LOG_ERROR);
    auto before = records.size();
    lemon::bootstrap::log_error("native error");
    check("native error emitted exactly once at ERROR", records.size() == before + 1 && records.back().priority == ANDROID_LOG_ERROR);
    const auto read = [](const std::filesystem::path& path) {
        std::ifstream input(path, std::ios::binary);
        return std::string(std::istreambuf_iterator<char>(input), {});
    };
    const auto root = std::filesystem::path(argv[1]) / "MelonLoader";
    auto latest = read(root / "Latest.log");
    check("file contains clean text and severities", latest.find('\x1b') == std::string::npos && latest.find("[Mod] hello") != std::string::npos && latest.find("[WARNING] [Mod] warning") != std::string::npos && latest.find("[ERROR] error") != std::string::npos);
    std::ofstream(root / "Latest.log", std::ios::app) << "emergency append sentinel\n";
    lemon::bootstrap::log_line("after external append");
    latest = read(root / "Latest.log");
    check("normal logger does not overwrite emergency appends", latest.find("emergency append sentinel\n") != std::string::npos);
    lemon::bootstrap::reset_latest_log();
    check("previous session survives reset", read(root / "Previous.log") == latest);
    // History is buffered while the session runs; closing the session writes all of it.
    auto session = latest;
    const std::string external = "emergency append sentinel\n";
    session.erase(session.find(external), external.size());
    for (const auto& file : std::filesystem::directory_iterator(root / "Logs"))
        check("closed history has every line the logger wrote", read(file.path()) == session);
    check("new session starts empty", read(root / "Latest.log").empty());
    lemon::bootstrap::reset_latest_log();
    check("empty session does not replace previous evidence", read(root / "Previous.log") == latest);
    lemon::bootstrap::log_error("early startup failure");
    const auto early = read(root / "Latest.log");
    lemon::bootstrap::reset_latest_log();
    check("failure before history configuration survives next start", read(root / "Previous.log") == early);
    lemon::bootstrap::log_line("next startup");
    lemon::bootstrap::configure_logging(1, false);
    check("history retention does not prune previous session", read(root / "Previous.log") == early);
    check("history retention remains bounded", std::distance(std::filesystem::directory_iterator(root / "Logs"), std::filesystem::directory_iterator{}) == 1);
    std::filesystem::remove(root / "Previous.log");
    std::filesystem::create_directory(root / "Previous.log");
    std::ofstream(root / "Previous.log" / "keep") << "unrelated entry";
    const auto before_failure = read(root / "Latest.log");
    before = records.size();
    lemon::bootstrap::reset_latest_log();
    check("rotation failure preserves latest instead of truncating", read(root / "Latest.log").find(before_failure) == 0);
    check("rotation failure emits one actionable warning", records.size() == before + 1 && records.back().priority == ANDROID_LOG_WARN && records.back().text.find("Previous.log") != std::string::npos);
    check("rotation does not remove an obstructing directory", read(root / "Previous.log" / "keep") == "unrelated entry");
    lemon::bootstrap::log_line("continued after rotation failure");
    check("logging continues in append mode after rotation failure", read(root / "Latest.log").find("continued after rotation failure") != std::string::npos);
    const auto clear_crash_environment = [] {
        for (const char* prefix : {"DOTNET_", "COMPlus_"}) {
            for (const char* name : {"EnableCrashReport", "EnableCrashReportOnly", "CrashReportRootPath", "CrashReportMaxFileCount", "CrashReportBeforeSignalChaining"}) {
                unsetenv((std::string(prefix) + name).c_str());
            }
        }
    };
    const auto environment = [](const char* name) {
        const char* value = std::getenv(name);
        return value == nullptr ? std::string{} : std::string(value);
    };
    clear_crash_environment();
    const auto reports = root / ".dotnet" / "crash-reports";
    std::filesystem::create_directories(reports);
    std::ofstream(reports / "report-100-1.crashreport.json.tmp") << "older partial";
    std::ofstream(reports / "report-200-2.crashreport.json.tmp") << "newer partial";
    std::ofstream(reports / "report-300-3.crashreport.json.tmp");
    std::ofstream(reports / "report-400-4.crashreport.json") << "completed";
    std::ofstream(reports / "unrelated.tmp") << "unrelated";
    lemon::bootstrap::configure_crash_reporting();
    check("newest nonempty interrupted crash report survives runtime cleanup", read(root / "PreviousCrashReport.partial.json") == "newer partial" && !std::filesystem::exists(reports / "report-200-2.crashreport.json.tmp"));
    check("report recovery leaves completed and unrelated files alone", read(reports / "report-400-4.crashreport.json") == "completed" && read(reports / "unrelated.tmp") == "unrelated");
    std::filesystem::remove(reports / "report-100-1.crashreport.json.tmp");
    lemon::bootstrap::configure_crash_reporting();
    check("empty interrupted report does not overwrite prior evidence", read(root / "PreviousCrashReport.partial.json") == "newer partial");
    check("runtime crash reports enabled with bounded defaults", environment("DOTNET_EnableCrashReportOnly") == "1" && environment("DOTNET_CrashReportMaxFileCount") == "8" && environment("DOTNET_CrashReportBeforeSignalChaining") == "1");
    check("runtime crash report root shares the existing log directory", environment("DOTNET_CrashReportRootPath") == root.string());
    setenv("DOTNET_EnableCrashReportOnly", "0", 1);
    setenv("DOTNET_CrashReportMaxFileCount", "3", 1);
    setenv("DOTNET_CrashReportRootPath", "/custom/report/root", 1);
    setenv("DOTNET_CrashReportBeforeSignalChaining", "0", 1);
    lemon::bootstrap::configure_crash_reporting();
    check("explicit reporter configuration and opt-out are preserved", environment("DOTNET_EnableCrashReportOnly") == "0" && environment("DOTNET_CrashReportMaxFileCount") == "3" && environment("DOTNET_CrashReportRootPath") == "/custom/report/root" && environment("DOTNET_CrashReportBeforeSignalChaining") == "0");
    clear_crash_environment();
    setenv("COMPlus_EnableCrashReport", "0", 1);
    setenv("COMPlus_CrashReportRootPath", "/legacy/report/root", 1);
    lemon::bootstrap::configure_crash_reporting();
    check("legacy configuration is not shadowed by DOTNET defaults", std::getenv("DOTNET_EnableCrashReportOnly") == nullptr && std::getenv("DOTNET_CrashReportRootPath") == nullptr);
    clear_crash_environment();
    std::ofstream(root / "blocked-storage") << "not a directory";
    lemon::bootstrap::runtime_paths.base_directory = (root / "blocked-storage").string();
    before = records.size();
    lemon::bootstrap::configure_crash_reporting();
    check("unavailable crash storage is nonfatal and emits one warning", std::getenv("DOTNET_CrashReportRootPath") == nullptr && records.size() == before + 1 && records.back().priority == ANDROID_LOG_WARN);
    clear_crash_environment();
    for (const std::string mode : {"published", "unwritable", "locked", "early", "fifo", "symlink"}) {
        const auto base = root / ("fatal-" + mode);
        if (mode == "unwritable") std::ofstream(base) << "not a directory";
        else if (mode != "early") std::filesystem::create_directories(base / "MelonLoader");
        if (mode == "fifo") assert(mkfifo((base / "MelonLoader/Latest.log").c_str(), 0600) == 0);
        if (mode == "symlink") {
            std::ofstream(base / "keep") << "unrelated file";
            std::filesystem::create_symlink(base / "keep", base / "MelonLoader/Latest.log");
        }
        int descriptors[2];
        assert(pipe(descriptors) == 0);
        const pid_t child = fork();
        assert(child >= 0);
        if (child == 0) {
            close(descriptors[0]);
            abort_message_fd = descriptors[1];
            alarm(5);
            lemon::bootstrap::runtime_paths.base_directory = mode == "early" ? "" : base.string();
            if (mode == "published") {
                lemon::bootstrap::reset_latest_log();
                hook_status = -2;
                lemon::bootstrap::configure_logging(10, true);
            } else {
                if (mode == "locked") {
                    lemon::bootstrap::reset_latest_log();
                    block_log = true;
                    std::thread worker([] { lemon::bootstrap::log_error("hold log_mutex"); });
                    worker.detach();
                    std::unique_lock<std::mutex> lock(block_mutex);
                    block_condition.wait(lock, [] { return log_entered; });
                } else {
                    unsafe_log_entry = true;
                }
                lemon::bootstrap::check_hook_result(-2, "NativeHookAttach",
                    reinterpret_cast<void*>(0x1234), reinterpret_cast<void*>(0x5678));
            }
            _exit(1);
        }
        close(descriptors[1]);
        int status = 0;
        assert(waitpid(child, &status, 0) == child);
        char diagnostic[2048]{};
        const auto length = ::read(descriptors[0], diagnostic, sizeof(diagnostic) - 1);
        close(descriptors[0]);
        const std::string message(diagnostic, length > 0 ? static_cast<size_t>(length) : 0);
        check((mode + ": stops with SIGABRT despite unavailable normal logging").c_str(), WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
        check((mode + ": Android abort message retains original and recovery failures").c_str(),
            message.find("status -2 (target=0x") != std::string::npos && message.find(", detour=0x") != std::string::npos &&
            message.find("stage=patch.write errno=13") != std::string::npos && message.find("stage=patch.restore errno=1") != std::string::npos);
        if (mode == "published" || mode == "locked")
            check((mode + ": existing Latest.log gets a direct append").c_str(), read(base / "MelonLoader/Latest.log").find(message) != std::string::npos && !message.empty());
        if (mode == "symlink")
            check("fatal log symlink leaves unrelated contents unchanged", read(base / "keep") == "unrelated file");
    }
    return failures == 0 ? 0 : 1;
}
