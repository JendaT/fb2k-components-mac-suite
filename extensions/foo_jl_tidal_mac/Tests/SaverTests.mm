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
    void setWritable(const std::string &folder, bool isWritable) override { chmod(folder.c_str(), isWritable ? 0700 : 0500); }
};

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

int main() {
    @autoreleasepool {
        NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-save-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        disk() = {jl::makeFiles(), str([folder stringByAppendingPathComponent:@"disk"]), str([folder stringByAppendingPathComponent:@"temporary"])};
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
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        fflush(stdout);
    }
    return testHarnessFinish("Saver");
}
