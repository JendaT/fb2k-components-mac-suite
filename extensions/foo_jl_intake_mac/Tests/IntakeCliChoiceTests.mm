//
//  IntakeCliChoiceTests.mm
//  foo_jl_intake_mac
//
//  Which CLI runs (Core/IntakeCliMac.h): the cli_path preference wins
//  whatever the opt-in says; with none, the bundled CLI only with the opt-in
//  on and when it can run; the reason when none runs. The execute bit an
//  installer dropped is put back, once, with one console line, and only when
//  the bundled CLI is the one chosen. The bundle's paths and the version
//  file. What a bundled CLI that never got going has to say: an Intel Mac, a
//  quarantined file stopped by macOS, and nothing for every other failure.
//  Hermetic: the "bundle" is a fresh temp directory, removed at the end;
//  nothing in it is ever run.
//
// TEST_DEPS: src/Core/IntakeCliMac.mm src/Core/IntakePathChecks.mm

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCliMac.h"
#include "intake/IntakeLog.h"
#include "../src/Core/IntakeProcess.h"
#include "TestHarness.h"

#include <cerrno>
#include <csignal>
#include <cstring>
#include <string>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>
#include <vector>

using namespace intake;

namespace {

std::string g_bundle;  // <temp>/foo_jl_intake.component
std::vector<std::string> g_log;

void captureLog(LogLevel, const char *message) {
    g_log.push_back(message);
}

std::string helperPath() {
    return g_bundle + "/Contents/Helpers/intake";
}

void writeFile(const std::string &path, const std::string &text, mode_t mode) {
    NSString *file = [NSString stringWithUTF8String:path.c_str()];
    [[NSFileManager defaultManager] createDirectoryAtPath:file.stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:file error:nil];
    [[NSData dataWithBytes:text.data() length:text.size()] writeToFile:file atomically:NO];
    chmod(path.c_str(), mode);
}

mode_t modeOf(const std::string &path) {
    struct stat st;
    return stat(path.c_str(), &st) == 0 ? st.st_mode & 07777 : 0;
}

bool contains(const std::string &text, const char *part) {
    return text.find(part) != std::string::npos;
}

CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath) {
    return jl::intake::chooseCli(cliPath, useBundled, bundledPath, checkBundledCli);
}

ProcessResult spawnFailure(int err, const char *stage = "spawn") {
    ProcessResult r;
    r.end = ProcessEnd::SpawnFailed;
    r.spawnErrno = err;
    r.spawnStage = stage;
    return r;
}

ProcessResult killedBy(int signal) {
    ProcessResult r;
    r.end = ProcessEnd::Signaled;
    r.termSignal = signal;
    return r;
}

void quarantine(const std::string &path) {
    const char *value = "0081;00000000;Test;";
    setxattr(path.c_str(), "com.apple.quarantine", value, strlen(value), 0, 0);
}

void testOverride() {
    g_context = "override";
    writeFile(helperPath(), "not run\n", 0755);
    for (bool useBundled : {false, true}) {
        const CliChoice c = chooseCli("/synthetic/intake", useBundled, helperPath());
        CHECK(c.path == "/synthetic/intake" && c.source == CliSource::Override && c.reason.empty(),
              "a CLI path wins, opt-in off or on");
    }
    // As before the bundled CLI: a path that cannot run is still the one
    // that is tried, and its own error shows.
    const CliChoice relative = chooseCli("intake", true, helperPath());
    CHECK(relative.path == "intake" && relative.source == CliSource::Override, "whatever the path says");
}

void testBundled() {
    g_context = "bundled";
    writeFile(helperPath(), "not run\n", 0755);
    const CliChoice off = chooseCli("", false, helperPath());
    CHECK(off.path.empty() && off.source == CliSource::None && off.reason == kNotSetUpText, "opt-in off: none");
    // Setup (doc 04 v1.10): the reason points at Set Up… on the page.
    CHECK(std::string(kNotSetUpText) == "Not set up: Preferences \xE2\x80\xBA Tools \xE2\x80\xBA Intake \xE2\x80\xBA Set Up\xE2\x80\xA6",
          "the reason names the Set Up button as the page shows it");
    CHECK(noCliText("") == kNotSetUpText && noCliText("why") == "why", "an empty reason is that one");

    const CliChoice on = chooseCli("", true, helperPath());
    CHECK(on.path == helperPath() && on.source == CliSource::Bundled && on.reason.empty(), "opt-in on: the helper");
    CHECK(on == chooseCli("", true, helperPath()) && !(on == off), "choices compare");

    unlink(helperPath().c_str());
    const CliChoice missing = chooseCli("", true, helperPath());
    CHECK(missing.path.empty() && missing.source == CliSource::None, "a missing helper: none");
    CHECK(contains(missing.reason, "not found") && contains(missing.reason, kOwnCliTitle), "with the reason");
    const CliChoice nowhere = chooseCli("", true, "");
    CHECK(nowhere.path.empty() && nowhere.reason == missing.reason, "no bundle: the same");
}

void testExecuteBit() {
    g_context = "execute bit";
    g_log.clear();
    writeFile(helperPath(), "not run\n", 0644);
    CHECK(chooseCli("", false, helperPath()).path.empty() && modeOf(helperPath()) == 0644,
          "opt-in off: the helper is left alone");
    CHECK(chooseCli("/synthetic/intake", true, helperPath()).source == CliSource::Override &&
              modeOf(helperPath()) == 0644,
          "so it is under a CLI path");
    CHECK(g_log.empty(), "nothing logged");

    CHECK(chooseCli("", true, helperPath()).path == helperPath(), "chosen: it runs");
    CHECK_EQ(modeOf(helperPath()), 0744, "the owner's execute bit is back, nothing else changed");
    CHECK_EQ(g_log.size(), 1, "one console line");
    CHECK(chooseCli("", true, helperPath()).path == helperPath() && g_log.size() == 1, "and no second one");

    // Not a file: no chmod, no choice.
    unlink(helperPath().c_str());
    mkdir(helperPath().c_str(), 0755);
    const CliChoice folder = chooseCli("", true, helperPath());
    CHECK(folder.path.empty() && contains(folder.reason, "not a file"), "a folder: none, with the reason");
    rmdir(helperPath().c_str());
    CHECK_EQ(g_log.size(), 1, "still one line");
}

void testBundleFiles() {
    g_context = "bundle files";
    const std::string file = g_bundle + "/Contents/Resources/intake/cli-version";
    writeFile(file, "0.5.0\n", 0644);
    BundledCli cli = bundledCliIn(g_bundle);
    CHECK(cli.path == helperPath() && cli.version == "0.5.0", "the helper's path and version");
    writeFile(file, "0.5.0", 0644);
    CHECK(bundledCliIn(g_bundle).version == "0.5.0", "no newline");
    writeFile(file, "0.5.0-rc.1+build.7\nmore\n", 0644);
    CHECK(bundledCliIn(g_bundle).version == "0.5.0-rc.1+build.7", "the first line only");
    for (const std::string &bad : {std::string(), std::string("\n"), std::string("two words\n"), std::string(200, 'x'),
                                   std::string("0.5\0.0\n", 7), std::string("\xC5\x99\n")}) {
        writeFile(file, bad, 0644);
        CHECK(bundledCliIn(g_bundle).version.empty(), "not a version: none");
    }
    unlink(file.c_str());
    cli = bundledCliIn(g_bundle);
    CHECK(cli.path == helperPath() && cli.version.empty(), "no file: no version");
    cli = bundledCliIn("");
    CHECK(cli.path.empty() && cli.version.empty(), "no bundle: neither");
}

void testLabels() {
    g_context = "labels";
    CHECK(std::string(cliSourceSuffix(CliSource::Bundled)) == " (bundled)", "bundled");
    CHECK(std::string(cliSourceSuffix(CliSource::Override)) == " (your CLI)", "the user's");
    CHECK(std::string(cliSourceSuffix(CliSource::None)).empty(), "none");
}

void testFailureTexts() {
    g_context = "failure texts";
    writeFile(helperPath(), "not run\n", 0755);
    const std::string path = helperPath();

    const std::string arch = bundledFailureText(spawnFailure(EBADARCH), path);
    CHECK(contains(arch, "Apple silicon") && contains(arch, kOwnCliTitle), "an Intel Mac");
    CHECK(bundledFailureText(spawnFailure(EBADARCH, "pipe"), path).empty(), "only from the spawn itself");
    CHECK(bundledFailureText(spawnFailure(ENOENT), path).empty(), "any other spawn failure keeps its own text");

    // Not quarantined: a refusal or a kill is not macOS's doing.
    CHECK(bundledFailureText(spawnFailure(EPERM), path).empty(), "EPERM without quarantine");
    CHECK(bundledFailureText(killedBy(SIGKILL), path).empty(), "SIGKILL without quarantine");
    quarantine(path);
    for (int err : {EPERM, EACCES}) {
        CHECK(contains(bundledFailureText(spawnFailure(err), path), "Privacy & Security"), "quarantined: refused");
    }
    CHECK(contains(bundledFailureText(killedBy(SIGKILL), path), "Privacy & Security"), "quarantined: killed");
    CHECK(getxattr(path.c_str(), "com.apple.quarantine", nullptr, 0, 0, 0) > 0, "only explained, never removed");
    CHECK(bundledFailureText(killedBy(SIGSEGV), path).empty(), "a crash is not it");
    CHECK(bundledFailureText(spawnFailure(EACCES, "output file"), path).empty(), "nor another stage");
    ProcessResult ours = killedBy(SIGKILL);
    ours.killedForTimeout = true;
    CHECK(bundledFailureText(ours, path).empty(), "nor a kill of ours at the budget");
    ours.killedForTimeout = false;
    ours.cancelled = true;
    CHECK(bundledFailureText(ours, path).empty(), "nor one on quit");
    ProcessResult ok;
    ok.end = ProcessEnd::Exited;
    ok.exitCode = 0;
    CHECK(bundledFailureText(ok, path).empty(), "nor a call that ran");
}

} // namespace

int main(void) {
    @autoreleasepool {
        NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"intake-choice-XXXXXX"];
        std::vector<char> buffer(strlen(pattern.fileSystemRepresentation) + 1);
        strcpy(buffer.data(), pattern.fileSystemRepresentation);
        if (mkdtemp(buffer.data()) == nullptr) {
            printf("FAIL: no temp directory\n");
            return 1;
        }
        g_bundle = std::string(buffer.data()) + "/foo_jl_intake.component";
        setLogBackend(captureLog);
        setLogLevel(LogLevel::Info);
        testOverride();
        testBundled();
        testExecuteBit();
        testBundleFiles();
        testLabels();
        testFailureTexts();
        [[NSFileManager defaultManager] removeItemAtPath:[NSString stringWithUTF8String:buffer.data()] error:nil];
    }
    TEST_MAIN_END();
}
