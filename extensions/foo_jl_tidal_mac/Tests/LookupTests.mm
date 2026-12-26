//
//  LookupTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/LookupScenarios.h over the Mac's SDK
//  and the Mac's cache file, in a folder of the test's. Then what is in that
//  file.
//

#include "../src/fb2k_sdk.h"
#include "tidal/fb2k/tests/LookupRig.h"
#include "../../../shared/mac/Bridge.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Integration/LookupCacheArchive.h"
#include "TestHarness.h"
#include <sys/stat.h>

using namespace jl::tidal::lookups;
using jl::ns;
using jl::str;

static NSString *newFolder() {
    NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-lookup-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return folder;
}

#pragma mark - The scenarios

struct MacRig final : CoreRig {
    NSString *const path;

    // The component's own file, in the profile of the test's foobar2000.
    explicit MacRig(NSString *folder) : CoreRig(tidal::lookupCacheFile()), path([folder stringByAppendingPathComponent:@"tidal_lookup_cache.plist"]) {}
    void writeCache(const std::optional<jl::Json> &records) override {
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        if (!records) return;
        [[NSPropertyListSerialization dataWithPropertyList:tidal::foundationFrom(*records) format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]
            writeToFile:path atomically:YES];
    }
    std::optional<jl::Json> readCache() override {
        NSData *const data = [NSData dataWithContentsOfFile:path];
        if (!data) return std::nullopt;
        return tidal::jsonFrom([NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil]);
    }
    void damageCache() override { [@"no property list" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
    void setWritable(bool isWritable) override { chmod(path.stringByDeletingLastPathComponent.fileSystemRepresentation, isWritable ? 0700 : 0500); }
};

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

static void testScenarios() {
    NSString *const folder = newFolder();
    world().profile = str(folder);
    beginLookups();
    foobar2000_get_interface(&jl::tidal::player::program(), nullptr)->services_init(true);
    // Never destroyed: what a scenario left running points to it.
    MacRig &rig = *new MacRig(folder);
    const auto recorded = jl::tidal::player::readRecorded(JL_FIXTURES "/lookup_scenarios.txt");
    const std::vector<Scenario> all = scenarios();
    for (const Scenario &scenario : all) {
        @autoreleasepool {
            const std::string different = differenceFrom(recorded, rig, scenario);
            CHECK(different.empty(), "%s", different.c_str());
        }
    }
    CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
    const std::string damaged = damagedTags(rig);
    CHECK(damaged == kDamagedTags, "%s", damaged.c_str());
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

#pragma mark - The file

/// The keys, and each value with its type.
static std::string shown(NSData *data) {
    NSPropertyListFormat format{};
    NSDictionary *const all = [NSPropertyListSerialization propertyListWithData:data options:0 format:&format error:nil];
    std::string out = format == NSPropertyListBinaryFormat_v1_0 ? "binary" : "another format";
    for (NSString *key in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        out += "\n" + str(key);
        for (NSString *field in [[all[key] allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            id const value = all[key][field];
            out += " " + str(field) + "=" + str([value description]);
            if ([value isKindOfClass:NSNumber.class]) out += std::string(":") + [value objCType];
        }
    }
    return out;
}

// lookup_cache.plist was written by the component before its lookups came to core.
static void testFile() {
    NSString *const folder = newFolder(), *const path = [folder stringByAppendingPathComponent:@"cache.plist"];
    NSData *const old = [NSData dataWithContentsOfFile:@JL_FIXTURES "/lookup_cache.plist"];
    CHECK(old.length > 0, "the old file is there");
    [old writeToFile:path atomically:YES];
    const auto file = tidal::archivedLookupCacheFile([path] { return str(path); });
    const std::shared_ptr<jl::Clock> clock = std::make_shared<jl::ManualClock>();  // 1728000000

    jl::tidal::LookupCache cache(file, clock);
    const auto facts = cache.find("isrc:QZAB12400001");
    CHECK(facts && facts->status == jl::tidal::LookupStatus::Found && facts->match == jl::tidal::LookupMatch::Isrc && facts->bpm == 128.0f &&
              facts->key == "Eb" && facts->trackId == "7", "read");

    // The same record written again: the same keys, values and types.
    if (facts) cache.store("isrc:QZAB12400001", *facts);
    if (const auto write = cache.takeChanges()) write();
    NSData *const written = [NSData dataWithContentsOfFile:path];
    CHECK(shown(written) == shown(old), "%s\nnot\n%s", shown(written).c_str(), shown(old).c_str());

    // A tempo has the bits that the engine had.
    cache.store("id:1", {.status = jl::tidal::LookupStatus::Found, .bpm = 123.456f});
    if (const auto write = cache.takeChanges()) write();
    const auto again = jl::tidal::LookupCache(file, clock).find("id:1");
    CHECK(again && again->bpm == 123.456f, "a float");

    CHECK(!file.read(str([folder stringByAppendingPathComponent:@"none.plist"])), "no file");
    [[NSPropertyListSerialization dataWithPropertyList:@[@1] format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:path atomically:YES];
    CHECK(!file.read(str(path)), "a list isn't the format");
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

int main() {
    @autoreleasepool {
        testScenarios();
        testFile();
        fflush(stdout);
    }
    return testHarnessFinish("Lookup");
}
