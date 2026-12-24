//
//  CloudSearchDispatcherTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for CloudSearchDispatcher with fake blocking backends: per-job
//  cancel, queues per (client, service), delivery on main and never after
//  shutdown. Compiled standalone (Foundation only); gating phase of
//  Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Services/CloudSearchDispatcher.h"
#import "../src/Core/CloudTrack.h"

#include <atomic>
#include <chrono>
#include <functional>
#include <memory>
#include <string>
#include <thread>

using cloud_streamer::JLCloudError;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

// Spins the main run loop, which drains the main dispatch queue.
static bool spinUntil(const std::function<bool()>& done, double timeoutSeconds) {
    NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeoutSeconds];
    while (!done()) {
        if (deadline.timeIntervalSinceNow <= 0) return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    }
    return true;
}

static void spinFor(double seconds) {
    spinUntil([] { return false; }, seconds);
}

// Controls and observes a fake backend from the test.
struct FakeControl {
    std::atomic<int> entered{0};
    std::atomic<int> running{0};
    std::atomic<int> maxRunning{0};
    std::atomic<int> sawAbort{0};
    std::atomic<bool> release{false};
    int waitForPeers = 0;   // > 0: return once this many calls ran at the same time
    bool immediate = false; // return results at once
    JLCloudError failWith = JLCloudError::None;
    bool failNetworkDown = false;
};

static NSArray<CloudTrack*>* tracksFor(NSString* query) {
    CloudTrack* track = [[CloudTrack alloc] initWithTitle:query
                                                   artist:@"artist"
                                                   webURL:@"https://soundcloud.com/artist/track"
                                                 duration:60
                                                  trackId:@"1"
                                             thumbnailURL:nil];
    return @[track];
}

static CloudSearchBackend makeBackend(std::shared_ptr<FakeControl> ctl) {
    return ^CloudSearchBackendResult(NSString* query, int, int, std::atomic<bool>* abort) {
        CloudSearchBackendResult result;
        ctl->entered++;
        int now = ++ctl->running;
        int seen = ctl->maxRunning.load();
        while (now > seen && !ctl->maxRunning.compare_exchange_weak(seen, now)) {}

        auto start = std::chrono::steady_clock::now();
        while (!ctl->immediate) {
            if (abort->load()) {
                ctl->sawAbort++;
                ctl->running--;
                result.error = JLCloudError::SearchCancelled;
                result.message = @"Operation cancelled";
                return result;
            }
            if (ctl->release.load()) break;
            if (ctl->waitForPeers > 0 && ctl->maxRunning.load() >= ctl->waitForPeers) break;
            if (std::chrono::steady_clock::now() - start > std::chrono::seconds(3)) {
                ctl->running--;
                result.error = JLCloudError::SearchTimeout;
                result.message = @"fake timeout";
                return result;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
        ctl->running--;
        if (ctl->failWith != JLCloudError::None) {
            result.error = ctl->failWith;
            result.networkDown = ctl->failNetworkDown;
            result.message = @"fake failure";
            return result;
        }
        result.tracks = tracksFor(query);
        return result;
    };
}

// Records one job's completions.
@interface Recorder : NSObject
@property (nonatomic) int calls;
@property (nonatomic, strong) NSArray<CloudTrack*>* tracks;
@property (nonatomic, strong) NSError* error;
@property (nonatomic) BOOL offMain;
@property (nonatomic) BOOL insideStart;
- (CloudSearchCompletion)completion;
@end

static bool g_insideStart = false;

@implementation Recorder
- (CloudSearchCompletion)completion {
    return ^(NSArray<CloudTrack*>* tracks, NSError* error) {
        self.calls++;
        self.tracks = tracks;
        self.error = error;
        if (![NSThread isMainThread]) self.offMain = YES;
        if (g_insideStart) self.insideStart = YES;
    };
}
@end

static CloudSearchJob* start(CloudSearchDispatcher* d, NSString* query, CloudServiceType service,
                             CloudSearchClient client, Recorder* rec) {
    g_insideStart = true;
    CloudSearchJob* job = [d startSearch:query
                                 service:service
                                  client:client
                              maxResults:50
                          timeoutSeconds:30
                              completion:[rec completion]];
    g_insideStart = false;
    return job;
}

int main(void) {
    @autoreleasepool {

    // --- Overlapping searches: the first is cancelled and its backend sees the abort
    //     (the shared flag used to be reset by the second search); only the second delivers ---
    {
        g_context = "overlap-cancel";
        auto sc = std::make_shared<FakeControl>();
        auto mc = std::make_shared<FakeControl>();
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(sc)
                                                                            mixcloudBackend:makeBackend(mc)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* first = [Recorder new];
        Recorder* second = [Recorder new];

        CloudSearchJob* a = start(d, @"first", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, first);
        CHECK(a != nil, "first job started");
        CHECK(spinUntil([&] { return sc->entered.load() == 1; }, 2), "first backend running");

        [a cancel];
        [a cancel];
        CloudSearchJob* b = start(d, @"second", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, second);
        CHECK(b != nil && b.jobId != a.jobId, "second job has its own id");

        CHECK(spinUntil([&] { return sc->sawAbort.load() == 1; }, 2), "first backend saw its abort");
        sc->release = true;
        CHECK(spinUntil([&] { return first.calls > 0 && second.calls > 0; }, 3), "both completed");
        spinFor(0.05);

        CHECK(first.calls == 1, "first completed once");
        CHECK(first.tracks == nil, "first delivered no results");
        CHECK(first.error.code == CloudSearchErrorCancelled, "first reports cancelled");
        CHECK([first.error.userInfo[CloudSearchRawErrorKey] unsignedIntValue] ==
                  (uint32_t)JLCloudError::SearchCancelled, "raw cancel code carried");
        CHECK(second.calls == 1, "second completed once");
        CHECK(second.error == nil, "second has no error");
        CHECK(second.tracks.count == 1 && [second.tracks[0].title isEqualToString:@"second"],
              "second delivered its own results");
        CHECK(sc->sawAbort.load() == 1, "second backend was not aborted");
        CHECK(!first.offMain && !second.offMain, "delivered on main");
    }

    // --- Each service has its own backend and queue; an unknown one is SoundCloud ---
    {
        g_context = "services";
        std::shared_ptr<FakeControl> controls[3];
        for (auto& control : controls) {
            control = std::make_shared<FakeControl>();
            control->immediate = true;
        }
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(controls[0])
                                                                            mixcloudBackend:makeBackend(controls[1])
                                                                             youTubeBackend:makeBackend(controls[2])];
        for (int service = 0; service < 3; service++) {
            Recorder* r = [Recorder new];
            CloudSearchJob* job = start(d, @"q", (CloudServiceType)service, CloudSearchClientBrowser, r);
            CHECK(job.service == service, "the job names its service");
            CHECK(spinUntil([&] { return r.calls == 1; }, 2), "completes");
            for (int other = 0; other < 3; other++) {
                CHECK(controls[other]->entered.load() == (other <= service ? 1 : 0), "only its own backend ran");
            }
        }
        Recorder* r = [Recorder new];
        CloudSearchJob* odd = start(d, @"q", (CloudServiceType)7, CloudSearchClientBrowser, r);
        CHECK(odd.service == CloudServiceTypeSoundCloud, "a number from a newer version is SoundCloud");
        CHECK(spinUntil([&] { return r.calls == 1; }, 2), "and completes");
    }

    // --- A cancel after the backend returned still reports cancelled ---
    {
        g_context = "cancel-after-return";
        auto sc = std::make_shared<FakeControl>();
        sc->immediate = true;
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(sc)
                                                                            mixcloudBackend:makeBackend(sc)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* rec = [Recorder new];
        CloudSearchJob* job = start(d, @"q", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, rec);
        // Main is not spun, so the delivery hop can't run before the cancel.
        for (int i = 0; i < 200 && !(sc->entered.load() == 1 && sc->running.load() == 0); i++) {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        CHECK(sc->entered.load() == 1 && sc->running.load() == 0, "backend returned");
        [job cancel];
        CHECK(spinUntil([&] { return rec.calls > 0; }, 2), "completed");
        CHECK(rec.tracks == nil && rec.error.code == CloudSearchErrorCancelled, "cancelled, not results");
    }

    // --- A browser job and a provider job for the same service run side by side ---
    {
        g_context = "clients-side-by-side";
        auto sc = std::make_shared<FakeControl>();
        sc->waitForPeers = 2;
        auto mc = std::make_shared<FakeControl>();
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(sc)
                                                                            mixcloudBackend:makeBackend(mc)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* browser = [Recorder new];
        Recorder* provider = [Recorder new];
        start(d, @"b", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, browser);
        start(d, @"p", CloudServiceTypeSoundCloud, CloudSearchClientProvider, provider);
        CHECK(spinUntil([&] { return browser.calls > 0 && provider.calls > 0; }, 5), "both completed");
        CHECK(sc->maxRunning.load() == 2, "ran at the same time");
        CHECK(browser.tracks.count == 1 && provider.tracks.count == 1, "both delivered results");
    }

    // --- SoundCloud and Mixcloud browser jobs run side by side ---
    {
        g_context = "services-side-by-side";
        auto both = std::make_shared<FakeControl>();
        both->waitForPeers = 2;
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(both)
                                                                            mixcloudBackend:makeBackend(both)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* sc = [Recorder new];
        Recorder* mc = [Recorder new];
        start(d, @"s", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, sc);
        start(d, @"m", CloudServiceTypeMixcloud, CloudSearchClientBrowser, mc);
        CHECK(spinUntil([&] { return sc.calls > 0 && mc.calls > 0; }, 5), "both completed");
        CHECK(both->maxRunning.load() == 2, "ran at the same time");
        CHECK(sc.tracks.count == 1 && mc.tracks.count == 1, "both delivered results");
    }

    // --- Two jobs of one client and service run one after the other ---
    {
        g_context = "same-queue-serial";
        auto sc = std::make_shared<FakeControl>();
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(sc)
                                                                            mixcloudBackend:makeBackend(sc)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* one = [Recorder new];
        Recorder* two = [Recorder new];
        start(d, @"1", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, one);
        start(d, @"2", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, two);
        spinFor(0.1);
        CHECK(sc->entered.load() == 1, "second waits for the first");
        sc->release = true;
        CHECK(spinUntil([&] { return one.calls > 0 && two.calls > 0; }, 3), "both completed");
        CHECK(sc->maxRunning.load() == 1, "never at the same time");
    }

    // --- Nothing is delivered inside the start call ---
    {
        g_context = "not-inside-start";
        auto sc = std::make_shared<FakeControl>();
        sc->immediate = true;
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(sc)
                                                                            mixcloudBackend:makeBackend(sc)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* rec = [Recorder new];
        Recorder* empty = [Recorder new];
        start(d, @"q", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, rec);
        start(d, @"", CloudServiceTypeMixcloud, CloudSearchClientProvider, empty);
        CHECK(rec.calls == 0 && empty.calls == 0, "no completion before the run loop turns");
        CHECK(spinUntil([&] { return rec.calls > 0 && empty.calls > 0; }, 2), "completed later");
        CHECK(!rec.insideStart && !empty.insideStart, "never inside the start call");
        CHECK(rec.tracks.count == 1, "results delivered");
        CHECK(empty.error.code == CloudSearchErrorNoResults, "empty query reports no results");
        CHECK(sc->entered.load() == 1, "empty query never reaches the backend");
    }

    // --- Backend errors pass through with the raw code and networkDown ---
    {
        g_context = "error-pass-through";
        auto mc = std::make_shared<FakeControl>();
        mc->immediate = true;
        mc->failWith = JLCloudError::RateLimited;
        auto mc2 = std::make_shared<FakeControl>();
        mc2->immediate = true;
        mc2->failWith = JLCloudError::NetworkError;
        mc2->failNetworkDown = true;
        CloudSearchDispatcher* d1 = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(mc2)
                                                                             mixcloudBackend:makeBackend(mc)
                                                                              youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* limited = [Recorder new];
        Recorder* offline = [Recorder new];
        start(d1, @"q", CloudServiceTypeMixcloud, CloudSearchClientBrowser, limited);
        start(d1, @"q", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, offline);
        CHECK(spinUntil([&] { return limited.calls > 0 && offline.calls > 0; }, 2), "completed");
        CHECK(limited.error.code == CloudSearchErrorRateLimited, "rate limited code");
        CHECK([limited.error.userInfo[CloudSearchRawErrorKey] unsignedIntValue] == 24, "raw 24");
        CHECK(![limited.error.userInfo[CloudSearchNetworkDownKey] boolValue], "network not down");
        CHECK([limited.error.localizedDescription isEqualToString:@"fake failure"], "message kept");
        CHECK(offline.error.code == CloudSearchErrorNetworkError, "network error code");
        CHECK([offline.error.userInfo[CloudSearchNetworkDownKey] boolValue], "network down carried");
    }

    // --- Nothing is delivered after shutdown, and nothing starts ---
    {
        g_context = "shutdown";
        auto sc = std::make_shared<FakeControl>();
        auto fast = std::make_shared<FakeControl>();
        fast->immediate = true;
        CloudSearchDispatcher* d = [[CloudSearchDispatcher alloc] initWithSoundCloudBackend:makeBackend(sc)
                                                                            mixcloudBackend:makeBackend(fast)
                                                                             youTubeBackend:makeBackend(std::make_shared<FakeControl>())];
        Recorder* running = [Recorder new];
        Recorder* finished = [Recorder new];
        Recorder* late = [Recorder new];
        start(d, @"slow", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, running);
        CHECK(spinUntil([&] { return sc->entered.load() == 1; }, 2), "slow backend running");
        start(d, @"fast", CloudServiceTypeMixcloud, CloudSearchClientProvider, finished);
        // Let the fast backend return without spinning main, so its delivery hop is pending.
        for (int i = 0; i < 200 && fast->entered.load() == 0; i++) {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(20));

        [d shutdown];
        [d shutdown];
        CloudSearchJob* after = start(d, @"after", CloudServiceTypeSoundCloud, CloudSearchClientBrowser, late);
        CHECK(after == nil, "start after shutdown gives nil");

        CHECK(spinUntil([&] { return sc->sawAbort.load() == 1; }, 2), "running backend aborted");
        spinFor(0.2);
        CHECK(running.calls == 0, "running job delivers nothing");
        CHECK(finished.calls == 0, "finished job's pending delivery dropped");
        CHECK(late.calls == 0, "nothing delivered for a refused start");
        CHECK(sc->entered.load() == 1, "refused start never reaches the backend");
    }

    printf("\n%s: %d checks, %d failures\n",
           g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    }
    return g_failures == 0 ? 0 : 1;
}
