//
//  SaverTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/SaveScenarios.h over the Mac's SDK
//  and the disk, in a folder of the test's, with the Mac's panel and alert.
//

#include "../src/fb2k_sdk.h"
#include "tidal/fb2k/tests/SaverRig.h"
#include "SavePrompts.h"
#include "../../../shared/mac/Services.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Integration/DecomposedNames.h"
#include "TestHarness.h"
#include <condition_variable>
#include <mutex>
#include <sys/stat.h>

using namespace jl::tidal::saving;
using jl::str;

struct MacRig final : CoreRig {
    MacRig() : CoreRig(tidal::comesBefore) {}
    // ffmpeg with the arguments that it gets, which the recording doesn't have.
    explicit MacRig(std::shared_ptr<jl::Processes> processes) : CoreRig(tidal::comesBefore, std::move(processes)) {}
    void setWritable(const std::string &folder, bool isWritable) override { chmod(folder.c_str(), isWritable ? 0700 : 0500); }
};

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

#pragma mark - Names as Foundation writes them

static const std::vector<std::string> &names() {
    static const std::vector<std::string> all = {"Bj\u00f6rk Caf\u00e9", "e\u0301", "\uac00\ub098", "\u212b \u2126 \uf900", "\u0344", "\u01d5 \U0001d15e \U0001f3b5", "plain", "a=b \"c\""};
    return all;
}

static void testNames(NSString *folder) {
    const auto files = tidal::decomposing(jl::makeFiles());
    NSString *const theirs = [folder stringByAppendingPathComponent:@"theirs"], *const ours = [folder stringByAppendingPathComponent:@"ours"];
    for (const std::string &name : names()) {
        [NSFileManager.defaultManager createDirectoryAtPath:[theirs stringByAppendingPathComponent:jl::ns(name)] withIntermediateDirectories:YES attributes:nil error:nil];
        CHECK(static_cast<bool>(files->makeFolder(str(ours) + "/" + name, true)), "made");
    }
    const auto listed = [&](NSString *path) {
        std::vector<std::string> out;
        const auto list = jl::makeFiles()->list(str(path));
        if (list) for (const jl::FolderEntry &e : list.value()) out.push_back(e.name);
        std::ranges::sort(out);
        return out;
    };
    CHECK_EQ(listed(ours).size(), names().size(), "all are there");
    CHECK(listed(ours) == listed(theirs), "names of folders");
}

static void testArguments() {
    NSTask *const task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/echo"];
    std::vector<std::string> arguments = names();
    arguments.push_back("");
    task.arguments = jl::ns(arguments);
    NSPipe *const pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    CHECK([task launchAndReturnError:nil], "NSTask starts");
    NSData *const said = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];

    std::mutex mutex;
    std::condition_variable ended;
    std::optional<std::string> output;
    const auto processes = tidal::decomposing(jl::makeProcesses());
    const auto started = processes->start({.program = "/bin/echo", .arguments = arguments}, [&](jl::ProcessResult result) {
        const std::lock_guard lock(mutex);
        output = result.output;
        ended.notify_all();
    });
    CHECK(static_cast<bool>(started), "starts");
    if (!started) return;
    std::unique_lock lock(mutex);
    ended.wait(lock, [&] { return output.has_value(); });
    CHECK(said.length > 0 && *output == std::string(static_cast<const char *>(said.bytes), said.length), "arguments");
}

int main() {
    @autoreleasepool {
        NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-save-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        disk() = {tidal::decomposing(jl::makeFiles()), str([folder stringByAppendingPathComponent:@"disk"]), str([folder stringByAppendingPathComponent:@"temporary"])};
        beginSaving();
        foobar2000_get_interface(&jl::tidal::player::program(), nullptr)->services_init(true);
        replaceSavePrompts();
        // Never destroyed: what a scenario left running points to it.
        MacRig &rig = *new MacRig;
        const auto recorded = jl::tidal::player::readRecorded(JL_FIXTURES "/save_scenarios.txt");
        const std::vector<Scenario> all = scenarios();
        for (const Scenario &scenario : all) {
            @autoreleasepool {
                const std::string different = differenceFrom(recorded, rig, scenario);
                CHECK(different.empty(), "%s", different.c_str());
            }
        }
        CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
        for (const Check &check : checks()) CHECK(check.got(rig) == check.wanted, "%s: %s", check.name, check.got(rig).c_str());
        CHECK(waysOfWriting(rig) == kWaysOfWriting, "%s", waysOfWriting(rig).c_str());
        MacRig &asItRuns = *new MacRig(tidal::decomposing(std::make_shared<FfmpegProcesses>()));
        const std::string accented = accents(asItRuns);
        CHECK(accented == wantedAccents("e\u0301", "i\u0308", "o\u0308"), "%s", accented.c_str());
        testNames(folder);
        testArguments();
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        fflush(stdout);
    }
    return testHarnessFinish("Saver");
}
