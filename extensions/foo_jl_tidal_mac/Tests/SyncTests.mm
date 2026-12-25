//
//  SyncTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/SyncScenarios.h over the Mac's SDK
//  and the Mac's file of the sync map, in a folder of the test's. Then what is
//  in that file, and where it is.
//

#include "../src/fb2k_sdk.h"
#include "tidal/fb2k/tests/SyncRig.h"
#include "../../../shared/mac/Bridge.h"
#import "../src/Integration/SyncMapArchive.h"
#include "TestHarness.h"
#include <sys/stat.h>

using namespace jl::tidal::syncing;
using jl::ns;
using jl::str;
using jl::tidal::SyncMap;

static NSFileManager *const files = NSFileManager.defaultManager;

static NSString *newFolder() {
    NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-sync-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return folder;
}
static void writeText(NSString *text, NSString *path) { [[text dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO]; }
static std::string stored(const SyncMap &map) { return jl::writeJson(map.stored()); }

#pragma mark - The scenarios

struct MacRig final : CoreRig {
    NSString *const folder;

    explicit MacRig(NSString *f) : CoreRig(tidal::archivedSyncMapFile([path = str([f stringByAppendingPathComponent:@"tidal_sync_map.plist"])] { return path; })), folder(f) {}
    void removeMap() override {
        [files removeItemAtPath:folder error:nil];
        [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    }
    void damageMap() override { writeText(@"no map", ns(file_.path())); }
    void setWritable(bool isWritable) override { chmod(folder.fileSystemRepresentation, isWritable ? 0700 : 0500); }
};

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

static void testScenarios() {
    beginSync(new service_impl_t<SyncImports>());
    foobar2000_get_interface(&jl::tidal::player::program(), nullptr)->services_init(true);
    NSString *const folder = newFolder();
    // Never destroyed: what a scenario left running points to it.
    MacRig &rig = *new MacRig(folder);
    const auto recorded = jl::tidal::player::readRecorded(JL_FIXTURES "/sync_scenarios.txt");
    const std::vector<Scenario> all = scenarios();
    for (const Scenario &scenario : all) {
        @autoreleasepool {
            const std::string different = differenceFrom(recorded, rig, scenario);
            CHECK(different.empty(), "%s", different.c_str());
        }
    }
    CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
    [files removeItemAtPath:folder error:nil];
}

#pragma mark - The file

static const char *const G1 = "11111111-1111-1111-1111-111111111111";

static NSData *archived(id object) { return [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:nil]; }

static void testFileContents() {
    NSString *const folder = newFolder(), *const path = [folder stringByAppendingPathComponent:@"map.plist"];
    const auto file = tidal::archivedSyncMapFile([path] { return str(path); });
    SyncMap map;
    map.setName("TIDAL » A", G1, "u1");
    map.setName("TIDAL » B", std::nullopt, "u2");
    NSDictionary *const u2n = @{@"u1": @"TIDAL » A", @"u2": @"TIDAL » B"}, *const n2u = @{@"TIDAL » A": @"u1", @"TIDAL » B": @"u2"};

    // What an older build reads: it refuses a file with any other class.
    NSSet *const oldClasses = [NSSet setWithObjects:[NSDictionary class], [NSMutableDictionary class], [NSString class], nil];
    const auto readByOld = [&] {
        saveSyncMap(map, file);
        return [NSKeyedUnarchiver unarchivedObjectOfClasses:oldClasses fromData:[NSData dataWithContentsOfFile:path] error:nil];
    };
    CHECK([readByOld() isEqual:(@{@"uuidToName": u2n, @"nameToUUID": n2u, @"uuidToGUID": @{@"u1": ns(G1)}})], "older build reads it");

    map.needsPull = true;
    map.takeUserId("");
    map.takeUserId("77");
    map.unlink("u1");
    CHECK([readByOld() isEqual:(@{@"uuidToName": @{@"u2": @"TIDAL » B"}, @"nameToUUID": @{@"TIDAL » B": @"u2"}, @"uuidToGUID": @{},
                                  @"keptGUIDs": @{ns(G1): @"yes"}, @"needsPull": @"yes", @"userID": @"77"})], "all keys");
    CHECK(stored(loadSyncMap(file)) == stored(map), "read back");

    // Values of other classes cost their own entry, not the file.
    for (id bad in @[@7, @[ns(G1)], [NSNull null], [NSDate date], [NSData data], [NSUUID UUID], @{@"u1": @7}, @{@3: ns(G1)}, @{@"u1": [NSNull null]}]) {
        [archived(@{@"uuidToName": u2n, @"nameToUUID": n2u, @"uuidToGUID": bad}) writeToFile:path atomically:YES];
        const SyncMap loaded = loadSyncMap(file);
        CHECK(loaded.entries().uuidToName.size() == 2 && loaded.entries().nameToUuid.size() == 2, "names stay");
        CHECK(loaded.entries().uuidToGuid.empty() && !loaded.needsPull, "left out: %s", [[bad description] UTF8String]);
    }
    [files removeItemAtPath:folder error:nil];
}

static void testUnreadableFile() {
    NSString *const folder = newFolder(), *const path = [folder stringByAppendingPathComponent:@"map.plist"], *const asideName = @"map.plist.unreadable-20010909-014640";
    auto file = tidal::archivedSyncMapFile([path] { return str(path); });

    // Now, in the user's time zone.
    NSDateFormatter *const formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *const before = [formatter stringFromDate:[NSDate date]];
    NSString *const now = ns(jl::tidal::unreadableFileName("", file.localTime()));
    NSString *const after = [formatter stringFromDate:[NSDate date]];
    CHECK([now hasSuffix:before] || [now hasSuffix:after], "local time: %s", now.UTF8String);
    file.localTime = [] { return jl::CivilTime{{2001, 9, 9}, 1, 46, 40}; };

    CHECK(stored(loadSyncMap(file)) == stored(SyncMap()), "no file: a first sync");
    CHECK(![files fileExistsAtPath:path], "and none made");

    NSArray<NSData *> *const unreadable = @[[@"junk" dataUsingEncoding:NSUTF8StringEncoding], [NSData data], archived(@{@"x": @"y"}), archived(@"text")];
    NSString *const aside = [folder stringByAppendingPathComponent:asideName];
    for (NSData *data in unreadable) {
        [data writeToFile:path atomically:YES];
        CHECK(loadSyncMap(file).needsPull, "push waits for a pull");
        CHECK([[NSData dataWithContentsOfFile:aside] isEqualToData:data], "moved aside with its content");
        CHECK(loadSyncMap(file).needsPull, "also after a restart");
        [files removeItemAtPath:aside error:nil];
        [files removeItemAtPath:path error:nil];
    }

    // The name it would be moved to is taken: the file stays, unwritten.
    writeText(@"taken", aside);
    [unreadable[0] writeToFile:path atomically:YES];
    SyncMap map = loadSyncMap(file);
    map.needsPull = false;
    saveSyncMap(map, file);
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:unreadable[0]], "still there");
    CHECK([[NSData dataWithContentsOfFile:aside] isEqualToData:[@"taken" dataUsingEncoding:NSUTF8StringEncoding]], "and so is the other");
    CHECK(map.refusal("A", true).has_value(), "and no push");
    [files removeItemAtPath:folder error:nil];
}

static void testPath() {
    NSString *const library = newFolder(), *const support = [library stringByAppendingPathComponent:@"Application Support"];
    NSString *const path = [library stringByAppendingPathComponent:@"foobar2000-v2/tidal_sync_map.plist"];
    NSString *const old = [support stringByAppendingPathComponent:@"foobar2000-v2/tidal_sync_map.plist"];
    [files createDirectoryAtPath:old.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    CHECK(tidal::syncMapPath(library, support) == str(path), "in the profile");
    writeText(@"old", old);

    // Nothing can be made in the user's Library.
    chmod(library.fileSystemRepresentation, 0500);
    CHECK(tidal::syncMapPath(library, support) == str(old), "the old place when it can't be copied");
    chmod(library.fileSystemRepresentation, 0700);

    CHECK(tidal::syncMapPath(library, support) == str(path), "copied");
    CHECK([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:@"old"], "with its content");
    CHECK([files fileExistsAtPath:old], "and left there");
    writeText(@"new", path);
    CHECK(tidal::syncMapPath(library, support) == str(path), "once");
    CHECK([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:@"new"], "never over the newer one");
    [files removeItemAtPath:library error:nil];
}

int main() {
    @autoreleasepool {
        testScenarios();
        testFileContents();
        testUnreadableFile();
        testPath();
        fflush(stdout);
    }
    return testHarnessFinish("Sync");
}
