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
#include "TestHarness.h"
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

int main() {
    @autoreleasepool {
        NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-save-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        disk() = {jl::decomposing(jl::makeFiles()), str([folder stringByAppendingPathComponent:@"disk"]), str([folder stringByAppendingPathComponent:@"temporary"])};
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
        MacRig &asItRuns = *new MacRig(jl::decomposing(std::make_shared<FfmpegProcesses>()));
        const std::string accented = accents(asItRuns);
        CHECK(accented == wantedAccents("e\u0301", "i\u0308", "o\u0308"), "%s", accented.c_str());
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        fflush(stdout);
    }
    return testHarnessFinish("Saver");
}
