//
//  LookupTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/LookupScenarios.h on the component's
//  lookup service, over the real API client. The network and the clock are the
//  test's. With a path the program writes the recorded text there instead of
//  comparing with it, and with a second one a cache file.
//

#include "../src/fb2k_sdk.h"
#include "../../../core/tidal/fb2k/tests/LookupScenarios.h"
#include "../../../shared/mac/Services.h"
#import "../src/API/TidalAPI.h"
#import "../src/API/TidalAPIPrivate.h"
#import "../src/API/TidalAPITesting.h"
#import "../src/API/TidalHttpClient.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalErrors.h"
#import "../src/Services/TidalAuthService.h"
#include "TestHarness.h"
#import <objc/runtime.h>
#include <sys/stat.h>

using namespace jl::tidal::lookups;
using jl::ns;
using jl::str;

#pragma mark - One thread

static void onMain(dispatch_block_t block) {
    dispatch_block_t const kept = [block copy];
    executor()->postMain([kept] { kept(); });
}
static void elsewhere(dispatch_block_t block) {
    dispatch_block_t const kept = [block copy];
    executor()->post(jl::Priority::Utility, [kept] { kept(); });
}
static void later(uint64_t nanoseconds, dispatch_block_t block) {
    static auto &timers = *new std::vector<jl::TimerToken>;
    dispatch_block_t const kept = [block copy];
    timers.push_back(executor()->after(jl::Millis(static_cast<std::int64_t>(nanoseconds / 1'000'000)), [kept] { kept(); }));
}
#define dispatch_get_main_queue() 0
#define dispatch_get_global_queue(quality, flags) 1
#define dispatch_async(queue, ...) ((queue) == 0 ? onMain(__VA_ARGS__) : elsewhere(__VA_ARGS__))
#define dispatch_time(now, delta) static_cast<uint64_t>(delta)
#define dispatch_after(when, queue, ...) later(when, __VA_ARGS__)
#define private public
#include "../src/Integration/TidalLookupService.mm"
#undef private
#undef dispatch_async

std::shared_ptr<jl::Executor> jl::makeExecutor() { return executor(); }
std::shared_ptr<jl::Clock> jl::makeClock() { return {executor(), &executor()->clock()}; }

#pragma mark - The component's parts

tidal::SessionHttpClient::SessionHttpClient(NSURLSessionConfiguration *) : session_(nil) {}
void tidal::SessionHttpClient::send(jl::HttpRequest request, jl::CancelToken cancel, jl::HttpDone done) {
    jl::tidal::syncing::SyncServer().send(std::move(request), std::move(cancel), std::move(done));
}
jl::Result<jl::HttpResponse> tidal::SessionHttpClient::sendAndWait(jl::HttpRequest, const std::function<bool()> &) {
    return jl::Error{jl::ErrorKind::Failed, 0, "not asked for"};
}
void tidal::SessionHttpClient::close() { closed_ = true; }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
@implementation JLTidalAuthService
@dynamic state, session, userCode, verificationURL, errorMessage, browserSignInPending, browserExchangeInFlight, browserSignInMessage,
    lastRefreshAttempt, lastRefreshWasTerminal, lastRefreshError, hasSession;
+ (instancetype)shared {
    static JLTidalAuthService *const service = [[JLTidalAuthService alloc] init];
    return service;
}
- (BOOL)isAuthenticated { return isSignedIn(); }
@end
#pragma clang diagnostic pop

static JLTidalAPI *g_api;

#pragma mark - The rig

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

struct MacRig final : Rig {
    NSString *path;

    explicit MacRig(NSString *folder) : path([folder stringByAppendingPathComponent:@"tidal_lookup_cache.plist"]) {}
    void restart() override {
        g_api = [[JLTidalAPI alloc] initWithSessionConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        jl::tidal::Session session;
        session.accessToken = "test-access";
        session.expiry = executor()->clock().wall() + std::chrono::days(30);
        session.countryCode = "US";
        g_api.core.setSession(session);
        LookupEngine &engine = LookupEngine::get();
        engine.m_cache = nil;
        engine.m_path = nil;
        engine.m_dirty = engine.m_busy = engine.m_saveScheduled = engine.m_shutdown = false;
        engine.m_queue.clear();
    }
    void shutdown() override { tidal::shutdownLookupService(); }
    jl_tidal_lookup &service() override {
        static const auto all = jl::tidal::player::registered<jl_tidal_lookup>(*foobar2000_get_interface(&jl::tidal::player::program(), nullptr));
        return *all.at(0).get_ptr();
    }
    void writeCache(const std::optional<jl::Json> &records) override {
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        if (!records) return;
        NSMutableDictionary *const all = [NSMutableDictionary dictionary];
        for (const auto &record : *records->asObject()) {
            if (!record.value.asObject()) {
                all[ns(record.key)] = tidal::foundationFrom(record.value);
                continue;
            }
            NSMutableDictionary *const made = [tidal::foundationFrom(record.value) mutableCopy];
            if (made[@"b"]) made[@"b"] = @([made[@"b"] floatValue]);
            all[ns(record.key)] = made;
        }
        [[NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] writeToFile:path atomically:YES];
    }
    std::optional<jl::Json> readCache() override {
        NSData *const data = [NSData dataWithContentsOfFile:path];
        if (!data) return std::nullopt;
        return tidal::jsonFrom([NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil]);
    }
    void damageCache() override { [@"no property list" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
    void setWritable(bool isWritable) override { chmod(path.stringByDeletingLastPathComponent.fileSystemRepresentation, isWritable ? 0700 : 0500); }
};

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-lookup-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        world().profile = str(folder);
        beginLookups();
        foobar2000_get_interface(&jl::tidal::player::program(), nullptr)->services_init(true);
        method_setImplementation(class_getClassMethod(JLTidalAPI.class, @selector(shared)), imp_implementationWithBlock(^(id) { return g_api; }));
        method_setImplementation(class_getClassMethod(NSDate.class, @selector(date)),
                                 imp_implementationWithBlock(^(id) { return [NSDate dateWithTimeIntervalSince1970:unixNow()]; }));
        MacRig rig(folder);
        const std::vector<Scenario> all = scenarios();
        if (argc > 1) {
            std::ofstream record(argv[1], std::ios::binary);
            record << "# What looking up tempo and key does, scenario by scenario. See ../../fb2k/tests/LookupScenarios.h.\n"
                      "# Recorded, never edited.\n";
            for (const Scenario &scenario : all) {
                @autoreleasepool { record << "== " << scenario.name << "\n" << outcome(rig, scenario) << std::flush; }
                if (argc > 2 && std::string_view(scenario.name) == "a file with an ISRC") {
                    [NSFileManager.defaultManager removeItemAtPath:@(argv[2]) error:nil];
                    [NSFileManager.defaultManager copyItemAtPath:rig.path toPath:@(argv[2]) error:nil];
                }
            }
        } else {
            const auto recorded = jl::tidal::player::readRecorded(JL_FIXTURES "/lookup_scenarios.txt");
            for (const Scenario &scenario : all) {
                @autoreleasepool {
                    const auto found = recorded.find(scenario.name);
                    CHECK(found != recorded.end(), "%s: recorded", scenario.name);
                    if (found == recorded.end()) continue;
                    const std::string different = jl::tidal::player::firstDifference(scenario.name, outcome(rig, scenario), found->second);
                    CHECK(different.empty(), "%s", different.c_str());
                }
            }
            CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
        }
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        fflush(stdout);
    }
    return testHarnessFinish("Lookup");
}
