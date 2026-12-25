//
//  SaverTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/SaveScenarios.h on the component's
//  saver and its menu, over the SDK, the real API client and the disk, in a
//  folder of the test's. The network, ffmpeg and the clock are the test's.
//  With a path the program writes the recorded text there instead of comparing
//  with it.
//

#include "../src/fb2k_sdk.h"
#include "SavePrompts.h"
#include "../../../shared/mac/Services.h"
#import "SaverGcd.h"
#undef NSURLSession
#undef NSTemporaryDirectory
#undef kill
#import "../src/API/TidalAPI.h"
#import "../src/API/TidalAPIPrivate.h"
#import "../src/API/TidalAPITesting.h"
#import "../src/API/TidalHttpClient.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Integration/SharedDashCache.h"
#import "../src/Integration/TidalLibrarySaver.h"
#import "../src/Services/TidalSharedServices.h"
#include "TestHarness.h"
#include <sys/stat.h>

using namespace jl::tidal::saving;
using jl::ns;
using jl::str;

#pragma mark - One thread

static std::shared_ptr<jl::Lane> g_lane;
static bool g_waitsForSegments;

@implementation SaveSemaphore
@end

void saveAsync(dispatch_queue_t queue, dispatch_block_t block) {
    dispatch_block_t const kept = [block copy];
    if (std::string_view(dispatch_queue_get_label(queue)).ends_with(".librarysaver")) g_lane->post([kept] { kept(); });
    else executor()->post(jl::Priority::Utility, [kept] { kept(); });
}
void saveSyncOnMain(dispatch_block_t block) {
    executor()->postMain([block] { block(); });
    executor()->runMain();
}
long saveWait(SaveSemaphore *semaphore, uint64_t nanoseconds) {
    g_waitsForSegments = false;
    const double end = nanoseconds == DISPATCH_TIME_FOREVER ? 1e12 : now() + static_cast<double>(nanoseconds) / 1e9;
    while (semaphore->count == 0) {
        if (now() >= end - 0.0001) return 1;
        step();
    }
    --semaphore->count;
    return 0;
}

std::shared_ptr<jl::Executor> jl::makeExecutor() { return executor(); }
std::shared_ptr<jl::Clock> jl::makeClock() { return {executor(), &executor()->clock()}; }

#pragma mark - The network

static NSError *errorFrom(const jl::Error &e) { return [NSError errorWithDomain:NSURLErrorDomain code:e.code userInfo:nil]; }

@implementation SaveDataTask {
@public
    NSURL *_url;
    void (^_done)(NSData *, NSURLResponse *, NSError *);
    jl::CancelToken _cancel;
}
- (void)resume {
    void (^const done)(NSData *, NSURLResponse *, NSError *) = _done;
    NSURL *const url = _url;
    ask(str(url.absoluteString), _cancel, [done, url](jl::Result<jl::HttpResponse> r) {
        if (!r) return done(nil, nil, errorFrom(r.error()));
        NSHTTPURLResponse *const response = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:r.value().status HTTPVersion:nil headerFields:nil];
        done([NSData dataWithBytes:r.value().body.data() length:r.value().body.size()], response, nil);
    });
}
- (void)cancel { _cancel.cancel(); }
@end
@implementation SaveSession
+ (instancetype)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
    if (configuration.timeoutIntervalForRequest != 60 || configuration.timeoutIntervalForResource != 240) printf("other time limits\n");
    return [[SaveSession alloc] init];
}
- (SaveDataTask *)dataTaskWithURL:(NSURL *)url completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))done {
    SaveDataTask *const task = [[SaveDataTask alloc] init];
    task->_url = url;
    task->_done = [done copy];
    return task;
}
@end

tidal::SessionHttpClient::SessionHttpClient(NSURLSessionConfiguration *) : session_(nil) {}
void tidal::SessionHttpClient::send(jl::HttpRequest request, jl::CancelToken cancel, jl::HttpDone done) {
    ShopServer().send(std::move(request), std::move(cancel), std::move(done));
}
jl::Result<jl::HttpResponse> tidal::SessionHttpClient::sendAndWait(jl::HttpRequest, const std::function<bool()> &) {
    return jl::Error{jl::ErrorKind::Failed, 0, "not asked for"};
}
void tidal::SessionHttpClient::close() { closed_ = true; }

#pragma mark - ffmpeg

@interface SaveOutput : NSObject
@end
@implementation SaveOutput
- (NSData *)readDataToEndOfFile { return [ns(ffmpeg().errors) dataUsingEncoding:NSUTF8StringEncoding]; }
@end
@implementation SavePipe
+ (instancetype)pipe { return [[SavePipe alloc] init]; }
- (NSFileHandle *)fileHandleForReading { return (NSFileHandle *)[[SaveOutput alloc] init]; }
@end

@implementation SaveTask
- (BOOL)launchAndReturnError:(NSError **)error {
    if (ffmpeg().failsToStart) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:4 userInfo:nil];
        return NO;
    }
    self.processIdentifier = 4711;
    startFfmpeg(str(self.executableURL.path), jl::strs(self.arguments), 1e9, [self](int exitCode, bool isSignalled, const std::string &) {
        self.terminationStatus = exitCode;
        self.terminationReason = isSignalled ? NSTaskTerminationReasonUncaughtSignal : NSTaskTerminationReasonExit;
        self.terminationHandler(self);
    });
    return YES;
}
- (void)terminate {
    if (ffmpegRun()) ffmpegRun()->stoppedAt = now();
}
@end
void saveKill(int process) {
    if (process != 4711) note("!! another process is killed");
    killFfmpeg();
}
NSString *saveTemporaryDirectory(void) { return ns(disk().temporary); }

#pragma mark - The component's parts

static JLTidalAPI *g_api;
static std::unique_ptr<jl::tidal::TidalServices> g_services;
static std::unique_ptr<jl::tidal::DashCache> g_dash;
static JLTidalLibrarySaver *g_saver;

namespace tidal {
const TidalServices &sharedServices() { return *g_services; }
DashCache &sharedDashCache() {
    g_waitsForSegments = true;
    return *g_dash;
}
}

@interface SaveObserver : NSObject <JLTidalSaverObserver>
@end
@implementation SaveObserver
- (void)saverDidQueueBatch:(NSUInteger)batch trackCount:(NSUInteger)count { toldQueued(batch, count); }
- (void)saverDidStartBatch:(NSUInteger)batch destination:(NSString *)destination { toldStarted(batch, str(destination)); }
- (void)saverBatch:(NSUInteger)batch didStartTrack:(NSUInteger)index name:(NSString *)name { toldTrack(batch, index, str(name)); }
- (void)saverBatch:(NSUInteger)batch didEndTrack:(NSUInteger)index name:(NSString *)name outcome:(JLTidalSaveOutcome)outcome reason:(NSString *)reason {
    toldTrackEnd(batch, index, str(name), static_cast<int>(outcome), jl::optStr(reason));
}
- (void)saverDidEndBatch:(NSUInteger)batch unprocessed:(NSUInteger)unprocessed outcome:(JLTidalSaveOutcome)outcome reason:(NSString *)reason {
    toldEnd(batch, unprocessed, static_cast<int>(outcome), jl::optStr(reason));
}
@end

static void replaceShared(Class type, id (^shared)(void)) {
    method_setImplementation(class_getClassMethod(type, @selector(shared)), imp_implementationWithBlock(^(id) { return shared(); }));
}
static void replaceSystem() {
    replaceSavePrompts();
    replaceShared(JLTidalAPI.class, ^{ return g_api; });
    replaceShared(JLTidalLibrarySaver.class, ^{ return g_saver; });
    Method const isExecutable = class_getInstanceMethod(NSFileManager.class, @selector(isExecutableFileAtPath:));
    method_setImplementation(isExecutable, imp_implementationWithBlock(^BOOL(NSFileManager *, NSString *path) {
        return std::ranges::count(ffmpeg().installed, str(path)) > 0;
    }));
    // The wait for the segments looks at this and nothing else.
    SEL const look = NSSelectorFromString(@"shouldStopBatch:");
    Method const method = class_getInstanceMethod(JLTidalLibrarySaver.class, look);
    BOOL (*const original)(id, SEL, uint64_t) = reinterpret_cast<BOOL (*)(id, SEL, uint64_t)>(method_getImplementation(method));
    method_setImplementation(method, imp_implementationWithBlock(^BOOL(id saver, uint64_t seq) {
        if (g_waitsForSegments) step();
        return original(saver, look, seq);
    }));
}

#pragma mark - The rig

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

struct MacRig final : Rig {
    SaveObserver *observer;
    service_ptr_t<contextmenu_item> item;

    void restart() override {
        using namespace jl::tidal;
        g_waitsForSegments = false;
        g_lane = executor()->makeLane("saver", jl::Priority::Utility);
        g_api = [[JLTidalAPI alloc] initWithSessionConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        Session session;
        session.accessToken = "test-access";
        session.expiry = executor()->clock().wall() + std::chrono::days(30);
        session.countryCode = "US";
        g_api.core.setSession(session);
        g_services = std::make_unique<TidalServices>(g_api.core, executor(), jl::makeClock(), std::make_shared<StreamCache>(),
                                                     StreamHost{.ensureValidToken = [](auto done) { done(std::nullopt); },
                                                                .preferredQuality = [] { return TidalConfig::getPreferredQuality(); },
                                                                .isDashEnabled = [] { return TidalConfig::isDASHEnabled(); }},
                                                     [] { return true; });
        g_dash = std::make_unique<DashCache>(DashServices{std::make_shared<ShopServer>(), executor(), jl::makeClock()});
        g_saver = [[JLTidalLibrarySaver alloc] init];
        observer = [[SaveObserver alloc] init];
        [g_saver addObserver:observer];
    }
    void save(const Order &order, const std::string &folder) override {
        JLTidalSaveOptions *const options = [[JLTidalSaveOptions alloc] init];
        options.target = order.into == Into::Library ? JLTidalSaveTargetLibrary : order.into == Into::Intake ? JLTidalSaveTargetIntake : JLTidalSaveTargetFolder;
        options.flat = order.into == Into::Flat;
        if (order.swap) {
            const GUID guid = jl::tidal::syncing::guidOf(order.swap->playlist);
            NSMutableDictionary *const paths = [NSMutableDictionary dictionary];
            for (const auto &[key, all] : order.swap->paths) paths[ns(key)] = [NSSet setWithArray:ns(all)];
            options.swap = [[JLTidalSwapContext alloc] init];
            options.swap.playlistGUID = [NSData dataWithBytes:&guid length:sizeof guid];
            options.swap.pathsByKey = paths;
        }
        [g_saver saveTrackIDs:ns(order.keys) toFolder:ns(folder) options:options];
    }
    void cancelAll() override { [g_saver cancelAll]; }
    void shutdown() override { [g_saver shutdown]; }
    void stopListening() override { observer = nil; }
    void setWritable(const std::string &folder, bool isWritable) override { chmod(folder.c_str(), isWritable ? 0700 : 0500); }
    contextmenu_item_simple &menu() override {
        if (item.is_empty()) item = jl::tidal::player::registered<contextmenu_item>(*foobar2000_get_interface(&jl::tidal::player::program(), nullptr)).at(0);
        return *static_cast<contextmenu_item_simple *>(item.get_ptr());
    }
};

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-save-tests-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        disk() = {jl::makeFiles(), str([folder stringByAppendingPathComponent:@"disk"]), str([folder stringByAppendingPathComponent:@"temporary"])};
        beginSaving();
        foobar2000_get_interface(&jl::tidal::player::program(), nullptr)->services_init(true);
        replaceSystem();
        MacRig rig;
        const std::vector<Scenario> all = scenarios();
        if (argc > 1) {
            std::ofstream record(argv[1], std::ios::binary);
            record << "# What saving tracks does, scenario by scenario. See ../../fb2k/tests/SaveScenarios.h.\n"
                      "# Recorded, never edited.\n";
            for (const Scenario &scenario : all) {
                @autoreleasepool { record << "== " << scenario.name << "\n" << outcome(rig, scenario) << std::flush; }
            }
        } else {
            const auto recorded = jl::tidal::player::readRecorded(JL_FIXTURES "/save_scenarios.txt");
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
    return testHarnessFinish("Saver");
}
