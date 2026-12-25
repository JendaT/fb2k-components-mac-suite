//
//  SyncTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/fb2k/tests/SyncScenarios.h on the component's
//  playlist sync, over the SDK and the real API client. The network, the
//  sign-in, the clock and the alerts are the test's, and so is the folder of
//  the sync map. With a path the program writes the recorded text there
//  instead of comparing with it.
//

#include "../src/fb2k_sdk.h"
#include "tidal/fb2k/tests/SyncScenarios.h"
#include "../../../shared/mac/Services.h"
#import "SyncGcd.h"
#import "../src/API/TidalAPI.h"
#import "../src/API/TidalAPIPrivate.h"
#import "../src/API/TidalAPITesting.h"
#import "../src/API/TidalHttpClient.h"
#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalModels.h"
#import "../src/Core/TidalPlaylistSync.h"
#import "../src/Core/TidalSyncMap.h"
#import "../src/Services/TidalAuthService.h"
#import "../src/Services/TidalStreamResolver.h"
#import "../src/UI/TidalSyncRunner.h"
#include "TestHarness.h"
#include <objc/runtime.h>
#include <sys/stat.h>

#undef dispatch_async
#undef NSSearchPathForDirectoriesInDomains

using namespace tidal::syncing;
using jl::ns;
using jl::str;
using tidal::SyncDirection;

#pragma mark - One thread

@implementation SyncGroup
@end
@implementation SyncSemaphore
@end

static jl::Task onQueue(dispatch_queue_t queue, dispatch_block_t block) {
    const bool isMain = queue == dispatch_get_main_queue();
    return [isMain, kept = (dispatch_block_t)[block copy]] {
        if (isMain) executor()->postMain([kept] { kept(); });
        else executor()->post(jl::Priority::Default, [kept] { kept(); });
    };
}
void syncAsync(dispatch_queue_t queue, dispatch_block_t block) {
    if (std::string_view(dispatch_queue_get_label(queue)).ends_with(".sync.state")) return block();
    onQueue(queue, block)();
}
void syncLeave(SyncGroup *group) {
    if (group->count == 0) line("!! the group is left too often");
    if (--group->count > 0) return;
    for (const auto &post : std::exchange(group->waiting, {})) post();
}
void syncNotify(SyncGroup *group, dispatch_queue_t queue, dispatch_block_t block) {
    if (group->count == 0) onQueue(queue, block)();
    else group->waiting.push_back(onQueue(queue, block));
}
SyncSemaphore *syncSemaphore(long count) {
    SyncSemaphore *const made = [[SyncSemaphore alloc] init];
    made->count = count;
    return made;
}
void syncWait(SyncSemaphore *semaphore) {
    while (semaphore->count == 0) {
        if (!current() || !current()->step()) {
            line("!! waits for ever");
            break;
        }
    }
    --semaphore->count;
}

std::shared_ptr<jl::Executor> jl::makeExecutor() { return executor(); }
std::shared_ptr<jl::Clock> jl::makeClock() { return {executor(), &executor()->clock()}; }

#pragma mark - Stand-ins

static NSString *g_folder;  // the user's Library, for the test
static JLTidalAPI *g_api;
static JLTidalPlaylistSync *g_sync;
static JLTidalSyncRunner *g_runner;

NSArray<NSString *> *syncSearchPath(NSSearchPathDirectory directory) {
    return @[directory == NSLibraryDirectory ? g_folder : [g_folder stringByAppendingPathComponent:@"Application Support"]];
}

tidal::SessionHttpClient::SessionHttpClient(NSURLSessionConfiguration *) : session_(nil) {}
void tidal::SessionHttpClient::send(jl::HttpRequest request, jl::CancelToken cancel, jl::HttpDone done) {
    SyncServer().send(std::move(request), std::move(cancel), std::move(done));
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
    lastRefreshAttempt;
+ (instancetype)shared {
    static JLTidalAuthService *const service = [[JLTidalAuthService alloc] init];
    return service;
}
- (BOOL)hasSession { return g_api.session != nil; }
@end

@implementation JLTidalStreamResolver
+ (instancetype)shared {
    static JLTidalStreamResolver *const resolver = [[JLTidalStreamResolver alloc] init];
    return resolver;
}
- (void)seedMetadataForTracks:(NSArray<JLTidalTrack *> *)tracks {
    std::vector<std::string> ids;
    for (JLTidalTrack *track in tracks) ids.push_back(str(track.trackID));
    seeded(ids);
}
@end
#pragma clang diagnostic pop

static void replaceShared(Class type, id (^shared)(void)) {
    method_setImplementation(class_getClassMethod(type, @selector(shared)), imp_implementationWithBlock(^(id) { return shared(); }));
}

/// No alert is shown: the scenario answers.
static void replaceAlerts() {
    method_setImplementation(class_getInstanceMethod(NSAlert.class, @selector(runModal)), imp_implementationWithBlock(^NSModalResponse(NSAlert *alert) {
        NSArray<NSString *> *buttons = [alert.buttons valueForKey:@"title"];
        const std::string title = str(alert.messageText), details = str(alert.informativeText);
        if (alert.alertStyle != NSAlertStyleInformational) line("!! another kind of alert");
        if ([buttons isEqualToArray:@[@"Apply", @"Cancel"]]) return confirm(title, details) ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn;
        if (![buttons isEqualToArray:@[@"OK"]]) line("!! other buttons: " + str([buttons componentsJoinedByString:@", "]));
        tell(title, details);
        return NSAlertFirstButtonReturn;
    }));
}

#pragma mark - The rig

struct MacRig final : Rig {
    NSMutableDictionary<NSNumber *, NSObject *> *panels = [NSMutableDictionary dictionary];
    ino_t seenFile = 0;

    static NSString *folder() { return [g_folder stringByAppendingPathComponent:@"foobar2000-v2"]; }
    static NSString *mapPath() { return [folder() stringByAppendingPathComponent:@"tidal_sync_map.plist"]; }

    MacRig() {
        NSNotificationCenter *const center = NSNotificationCenter.defaultCenter;
        const auto panelOf = [this](NSNotification *n) {
            id const origin = n.userInfo[JLTidalSyncRunnerOriginKey];
            return origin ? [panels allKeysForObject:origin].firstObject.intValue : 0;
        };
        [center addObserverForName:JLTidalSyncRunnerDidStartNotification object:nil queue:nil usingBlock:^(NSNotification *n) { started(panelOf(n)); }];
        [center addObserverForName:JLTidalSyncRunnerStatusNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            status(panelOf(n), str(n.userInfo[JLTidalSyncRunnerMessageKey]), [n.userInfo[JLTidalSyncRunnerBusyKey] boolValue]);
        }];
        [center addObserverForName:JLTidalSyncRunnerDidFinishNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            finished(panelOf(n), str(n.userInfo[JLTidalSyncRunnerMessageKey]), g_runner.running);
        }];
    }

    void restart() override {
        JLTidalSession *const session = g_api.session;
        g_api = [[JLTidalAPI alloc] initWithSessionConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        [g_api updateSession:session];
        g_sync = nil;
        g_runner = [[JLTidalSyncRunner alloc] init];
        [panels removeAllObjects];
    }
    std::optional<std::string> start(SyncDirection direction, int panel) override {
        if (panel && !panels[@(panel)]) panels[@(panel)] = [[NSObject alloc] init];
        return jl::optStr([g_runner startDirection:direction == SyncDirection::Pull ? JLTidalSyncDirectionPull : JLTidalSyncDirectionPush
                                            origin:panel ? panels[@(panel)] : nil]);
    }
    void closePanel(int panel) override { [panels removeObjectForKey:@(panel)]; }
    bool isRunning() override { return g_runner.running; }
    void setSession(std::optional<tidal::Session> session) override {
        [g_api updateSession:session ? [[JLTidalSession alloc] initWithCore:*session] : nil];
    }

    void removeMap() override {
        [NSFileManager.defaultManager removeItemAtPath:folder() error:nil];
        [NSFileManager.defaultManager createDirectoryAtPath:folder() withIntermediateDirectories:YES attributes:nil error:nil];
    }
    void writeMap(const tidal::SyncMap &map) override {
        JLTidalSyncMap *const made = [[JLTidalSyncMap alloc] init];
        made.core = map;
        [made writeToFile:mapPath() error:nil];
        (void)mapIfWritten();
    }
    void damageMap() override {
        [[@"no map" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:mapPath() atomically:NO];
        (void)mapIfWritten();
    }
    std::optional<jl::Json> mapIfWritten() override {
        struct stat now{};
        if (stat(mapPath().fileSystemRepresentation, &now) != 0) now.st_ino = 0;
        if (now.st_ino == std::exchange(seenFile, now.st_ino) || now.st_ino == 0) return std::nullopt;
        JLTidalSyncMap *const map = [JLTidalSyncMap mapWithArchivedData:[NSData dataWithContentsOfFile:mapPath()] error:nil];
        return map ? map.core.stored() : jl::Json::string("no map");
    }
    void setWritable(bool isWritable) override { chmod(folder().fileSystemRepresentation, isWritable ? 0700 : 0500); }
    void closeClient() override { [g_api cancelAllRequests]; }
};

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        g_folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-tidal-sync-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        replaceAlerts();
        replaceShared(JLTidalAPI.class, ^{ return g_api; });
        replaceShared(JLTidalPlaylistSync.class, ^{ return g_sync ?: (g_sync = [[JLTidalPlaylistSync alloc] init]); });
        replaceShared(JLTidalSyncRunner.class, ^{ return g_runner; });
        beginSync(new service_impl_t<SyncImports>());
        foobar2000_get_interface(&tidal::player::program(), nullptr)->services_init(true);
        MacRig rig;
        if (argc > 1) {
            std::ofstream record(argv[1], std::ios::binary);
            record << "# What a pull and a push do with the playlists here and on TIDAL, scenario by scenario.\n"
                      "# See ../../fb2k/tests/SyncScenarios.h. Recorded, never edited.\n";
            for (const Scenario &scenario : scenarios()) {
                @autoreleasepool { record << "== " << scenario.name << "\n" << outcome(rig, scenario) << std::flush; }
            }
        } else {
            const auto recorded = tidal::player::readRecorded(JL_FIXTURES "/sync_scenarios.txt");
            const std::vector<Scenario> all = scenarios();
            for (const Scenario &scenario : all) {
                @autoreleasepool {
                    const auto found = recorded.find(scenario.name);
                    CHECK(found != recorded.end(), "%s: recorded", scenario.name);
                    if (found == recorded.end()) continue;
                    const std::string different = tidal::player::firstDifference(scenario.name, outcome(rig, scenario), found->second);
                    CHECK(different.empty(), "%s", different.c_str());
                }
            }
            CHECK_EQ(recorded.size(), all.size(), "every scenario recorded");
        }
        [NSFileManager.defaultManager removeItemAtPath:g_folder error:nil];
        fflush(stdout);
    }
    return testHarnessFinish("Sync");
}
