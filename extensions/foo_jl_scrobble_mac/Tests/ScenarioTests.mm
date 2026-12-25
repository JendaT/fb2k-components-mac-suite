//
//  ScenarioTests.mm
//  foo_jl_scrobble_mac
//
//  core/scrobble/tests/fixtures/scenarios.txt with the Mac classes. The clock,
//  the timers, the network, the Keychain and the browser are stand-ins:
//  dispatch_after and dispatch_time are renamed by the compiler's flags, the
//  rest is replaced at run time. Nothing reaches the network or the user's files.
//

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include "scrobble/tests/Scenarios.h"
#include "common/tests/Fakes.h"

#include <foobar2000/SDK/foobar2000.h>

#import "../src/Core/CoreBridge.h"
#import "../src/Core/KeychainHelper.h"
#import "../src/Core/RecentTrack.h"
#import "../src/Core/ScrobbleNotifications.h"
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Core/TopAlbum.h"
#import "../src/LastFm/LastFmAuth.h"
#import "../src/LastFm/LastFmClient.h"
#import "../src/Services/ScrobbleCache.h"
#import "../src/Services/ScrobbleService.h"

using scenarios::Play, scenarios::Tags;

namespace {

class MacRig;
MacRig* rig = nullptr;

struct Timer {
    std::int64_t due = 0;                                       // microseconds since the start
    std::int64_t interval = 0;                                  // 0: once
    std::function<void()> fire;
};
struct Sent {
    NSURLRequest* request;
    void (^done)(NSData*, NSURLResponse*, NSError*);
};

std::shared_ptr<jl::ManualClock> theClock;
std::int64_t now = 0;
std::map<std::uint64_t, Timer> timers;
std::uint64_t lastTimer = 0;
std::vector<Sent> sent;
std::map<std::string, std::string> keychain;

std::uint64_t addTimer(double seconds, bool repeats, std::function<void()> fire) {
    const std::int64_t length = std::max<std::int64_t>(std::llround(seconds * 1e6), 0);
    timers[++lastTimer] = {now + length, repeats ? length : 0, std::move(fire)};
    return lastTimer;
}

void replaceClassMethod(Class c, SEL name, id block) {
    const Method m = class_getClassMethod(c, name);
    NSCAssert(m, @"no such method");
    class_replaceMethod(object_getClass(c), name, imp_implementationWithBlock(block), method_getTypeEncoding(m));
}
void replaceMethod(Class c, SEL name, id block) {
    const Method m = class_getInstanceMethod(c, name);
    NSCAssert(m, @"no such method");
    class_replaceMethod(c, name, imp_implementationWithBlock(block), method_getTypeEncoding(m));
}

std::string shown(NSString* s) { return s ? jl::str(s) : "-"; }
std::string shown(NSURL* u) { return shown(u.absoluteString); }
std::string shown(NSError* e) { return std::to_string(e.code) + " " + shown(e.localizedDescription); }

void send(NSURLRequest* request, void (^done)(NSData*, NSURLResponse*, NSError*));

}  // namespace

@interface FakeTimer : NSObject
@property (nonatomic) std::uint64_t number;
- (void)invalidate;
@end
@implementation FakeTimer
- (void)invalidate { timers.erase(self.number); }
@end

@interface FakeTask : NSObject
@property (nonatomic, copy) dispatch_block_t start;
- (void)resume;
@end
@implementation FakeTask
- (void)resume { self.start(); }
@end

@interface FakeSession : NSObject
@end
@implementation FakeSession
- (FakeTask*)dataTaskWithRequest:(NSURLRequest*)request completionHandler:(void (^)(NSData*, NSURLResponse*, NSError*))done {
    FakeTask* task = [FakeTask new];
    task.start = ^{ send(request, done); };
    return task;
}
- (FakeTask*)dataTaskWithURL:(NSURL*)url completionHandler:(void (^)(NSData*, NSURLResponse*, NSError*))done {
    return [self dataTaskWithRequest:[NSURLRequest requestWithURL:url] completionHandler:done];
}
@end

@implementation KeychainHelper
+ (BOOL)savePassword:(NSString*)password forAccount:(NSString*)account { keychain[jl::str(account)] = jl::str(password); return YES; }
+ (NSString*)loadPassword:(NSString*)account {
    const auto found = keychain.find(jl::str(account));
    return found == keychain.end() ? nil : jl::ns(found->second);
}
+ (BOOL)deletePassword:(NSString*)account { keychain.erase(jl::str(account)); return YES; }
@end

// The flags rename these two in the code under test.
extern "C" dispatch_time_t dispatch_time(dispatch_time_t, int64_t delta) { return static_cast<dispatch_time_t>(delta); }
extern "C" void dispatch_after(dispatch_time_t when, dispatch_queue_t, dispatch_block_t block) {
    addTimer(static_cast<double>(when) / NSEC_PER_SEC, false, [block] { block(); });
}

JL_BEGIN
std::shared_ptr<Clock> makeClock() { return theClock; }
JL_END

namespace {

class MacRig final : public scenarios::Rig {
public:
    MacRig() {
        rig = this;
        installOnce();
        theClock = std::make_shared<jl::ManualClock>(jl::fromUnixSeconds(scenarios::kStart));
        now = 0;
        timers.clear();
        sent.clear();
        keychain.clear();
        stub::settings.clear();
        stub::console = [this](const std::string& line) { note("log " + line); };
        NSString* folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        folder_ = folder;
        cache_ = [[ScrobbleCache alloc] init];
        [cache_ setValue:path() forKey:@"cachedFilePath"];
        client_ = [[LastFmClient alloc] init];
        auth_ = [[LastFmAuth alloc] init];
        service_ = [[ScrobbleService alloc] init];
        callback_ = stub::makeCallback();
        observe();
    }
    ~MacRig() override {
        for (id token in observers_) [NSNotificationCenter.defaultCenter removeObserver:token];
        [NSNotificationCenter.defaultCenter removeObserver:service_];
        timers.clear();
        drain();
        stub::console = nullptr;
        [NSFileManager.defaultManager removeItemAtPath:folder_ error:nil];
        rig = nullptr;
    }

    void set(const std::string& key, std::int64_t value) override { stub::settings["foo_scrobble." + key] = std::to_string(value); }
    void account(const std::string& key, const std::string& name) override {
        keychain["lastfm_session"] = key;
        keychain["lastfm_username"] = name;
    }
    void saved(const std::vector<Play>& plays) override {
        NSMutableArray* tracks = [NSMutableArray array];
        for (const Play& p : plays) [tracks addObject:track(p)];
        [[NSKeyedArchiver archivedDataWithRootObject:tracks requiringSecureCoding:YES error:nil] writeToFile:path() atomically:YES];
    }
    void advance(double seconds) override {
        const std::int64_t end = now + std::llround(seconds * 1e6);
        for (;;) {
            auto next = timers.end();
            for (auto i = timers.begin(); i != timers.end(); ++i)
                if (next == timers.end() || i->second.due < next->second.due) next = i;
            if (next == timers.end() || next->second.due > end) break;
            moveTo(std::max(next->second.due, now));
            const std::function<void()> fire = next->second.fire;
            if (next->second.interval) next->second.due += next->second.interval;
            else timers.erase(next);
            fire();
            drain();
        }
        moveTo(end);
        drain();
    }
    void answer(std::size_t index, const std::string& body) override {
        finish(index, [NSData dataWithBytes:body.data() length:body.size()], nil);
    }
    void fail(std::size_t index, std::int64_t code, const std::string& text) override {
        finish(index, nil, [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: jl::ns(text)}]);
    }

    std::string file() override {
        NSData* data = [NSData dataWithContentsOfFile:path()];
        if (!data) return "no file";
        NSSet* classes = [NSSet setWithObjects:NSArray.class, ScrobbleTrack.class, nil];
        NSArray<ScrobbleTrack*>* tracks = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
        std::vector<std::string> titles;
        for (ScrobbleTrack* t in tracks) titles.push_back(jl::str(t.title));
        return "file " + joined(titles, ", ");
    }
    std::string counts() override {
        return "pending " + std::to_string(service_.pendingCount) + ", in flight " + std::to_string(service_.inFlightCount) + ", accepted " +
               std::to_string(service_.sessionScrobbleCount);
    }
    std::string who() override {
        std::string line = "user " + shown(auth_.username) + ", error " + shown(auth_.errorMessage) + ", link " + shown(auth_.profileImageURL) +
                           (auth_.profileImage ? ", picture" : "") + (auth_.isAuthenticated ? ", signed in" : ", not signed in") + ", stored";
        for (const auto& [name, value] : keychain) line += " " + name + "=" + value;
        return line;
    }
    std::string raw(std::size_t index) override {
        if (index >= sent.size()) return "not sent";
        NSURLRequest* r = sent[index].request;
        std::string out = jl::str(r.HTTPMethod) + " " + shown(r.URL);
        for (NSString* name in [r.allHTTPHeaderFields.allKeys sortedArrayUsingSelector:@selector(compare:)])
            out += "\n" + jl::str(name) + ": " + jl::str(r.allHTTPHeaderFields[name]);
        return out + (r.HTTPBody ? "\n" + body(r) : "");
    }

    void start() override { [service_ start]; drain(); }
    void stop() override { [service_ stop]; drain(); }
    void process() override { [service_ processQueue]; drain(); }
    void queue(const Play& p) override { [service_ queueTrack:track(p)]; drain(); }
    void queueForShutdown(const Play& p) override { [service_ queueTrackForShutdown:track(p)]; drain(); }
    void nowPlaying(const Play& p) override { [service_ sendNowPlaying:track(p)]; drain(); }
    void clearNowPlaying() override { [service_ clearNowPlaying]; drain(); }
    void signIn() override {
        [auth_ startAuthenticationWithCompletion:^(BOOL success, NSError* error) {
            note(success ? "sign-in succeeded" : "sign-in failed: " + shown(error));
        }];
        drain();
    }
    void cancelSignIn() override { [auth_ cancelAuthentication]; drain(); }
    void signOut() override { [auth_ signOut]; drain(); }
    void chart(const std::string& kind, const std::string& user, const std::string& period, std::int64_t limit) override {
        const LastFmTopAlbumsCompletion done = ^(NSArray* items, NSError* error) {
            if (error) { note("chart failed: " + shown(error)); return; }
            note("chart of " + std::to_string(items.count));
            for (TopAlbum* a in items)
                note("  " + std::to_string(a.rank) + " " + jl::str(a.artist) + " - " + jl::str(a.name) + " x" + std::to_string(a.playcount) + " " + shown(a.imageURL));
        };
        if (kind == "albums") [client_ fetchTopAlbums:jl::ns(user) period:jl::ns(period) limit:limit completion:done];
        else if (kind == "artists") [client_ fetchTopArtists:jl::ns(user) period:jl::ns(period) limit:limit completion:done];
        else [client_ fetchTopTracks:jl::ns(user) period:jl::ns(period) limit:limit completion:done];
        drain();
    }
    void recent(const std::string& user, std::int64_t limit) override {
        [client_ fetchRecentTracks:jl::ns(user) limit:limit completion:^(NSArray<RecentTrack*>* tracks, NSError* error) {
            if (error) { note("recent failed: " + shown(error)); return; }
            note("recent " + std::to_string(tracks.count));
            for (RecentTrack* t in tracks) note("  " + jl::str(t.artist) + " - " + jl::str(t.name) + (t.isNowPlaying ? " (now)" : ""));
        }];
        drain();
    }
    void count(const std::string& user, std::int64_t from) override {
        [client_ fetchRecentTracksCount:jl::ns(user) from:static_cast<NSTimeInterval>(from) completion:^(NSInteger n, NSError* error) {
            note(error ? "count failed: " + shown(error) : "count " + std::to_string(n));
        }];
        drain();
    }
    void trackInfo(const std::string& artist, const std::string& title) override {
        [client_ fetchTrackInfo:jl::ns(artist) track:jl::ns(title) completion:^(NSString* album, NSURL* image, NSError* error) {
            note(error ? "track info failed: " + shown(error) : "track info " + shown(album) + " " + shown(image));
        }];
        drain();
    }
    void artistImage(const std::string& artist) override {
        [client_ scrapeArtistImageURL:jl::ns(artist) completion:^(NSURL* image, NSError* error) {
            note(error ? "artist image failed: " + shown(error) : "artist image " + shown(image));
        }];
        drain();
    }
    void streak(const std::string& user) override {
        streak_ = [client_ startStreakDiscovery:jl::ns(user) progress:^(NSInteger days, BOOL complete, NSInteger checked) {
            note("streak " + std::to_string(days) + (complete ? " complete" : "") + ", " + std::to_string(checked) + " checked");
        } completion:^(NSInteger days, BOOL today, BOOL complete, NSDate* at, NSError* error) {
            note("streak ends with " + std::to_string(days) + (today ? ", today too" : "") + (complete ? ", complete" : "") + ", at " +
                 std::to_string(std::llround(at.timeIntervalSince1970) - scenarios::kStart) + (error ? ", " + shown(error) : ""));
        }];
        drain();
    }
    void cancelStreak() override { [client_ cancelStreakDiscovery:streak_]; drain(); }

    void newTrack(const Tags& t) override { callback_->on_playback_new_track(handle(t)); drain(); }
    void editedTrack(const Tags& t) override { callback_->on_playback_edited(handle(t)); drain(); }
    void time(double s) override { callback_->on_playback_time(s); drain(); }
    void seek(double s) override { callback_->on_playback_seek(s); drain(); }
    void pause(bool on) override { callback_->on_playback_pause(on); drain(); }
    void stopped(int reason) override { callback_->on_playback_stop(static_cast<play_control::t_stop_reason>(reason)); drain(); }

    static std::string body(NSURLRequest* r) { return std::string(static_cast<const char*>(r.HTTPBody.bytes), r.HTTPBody.length); }

private:
    ScrobbleCache* cache_;
    LastFmClient* client_;
    LastFmAuth* auth_;
    ScrobbleService* service_;
    std::unique_ptr<play_callback_static> callback_;
    NSMutableArray* observers_ = [NSMutableArray array];
    NSUUID* streak_ = nil;
    NSString* folder_;

    NSString* path() { return [folder_ stringByAppendingPathComponent:@"queue.plist"]; }

    static void installOnce() {
        static bool done = false;
        if (std::exchange(done, true)) return;
        // An hour ahead of UTC, the whole year
        setenv("TZ", "Etc/GMT-1", 1);
        [NSTimeZone resetSystemTimeZone];
        FakeSession* session = [FakeSession new];
        replaceClassMethod(NSURLSession.class, @selector(sessionWithConfiguration:), ^id(id, id) { return session; });
        replaceClassMethod(NSURLSession.class, @selector(sharedSession), ^id(id) { return session; });
        replaceClassMethod(NSDate.class, @selector(date), ^id(id) { return ScrobbleDate(theClock->wall()); });
        replaceClassMethod(NSTimer.class, @selector(scheduledTimerWithTimeInterval:repeats:block:),
                           ^id(id, NSTimeInterval seconds, BOOL repeats, void (^block)(NSTimer*)) {
            FakeTimer* t = [FakeTimer new];
            t.number = addTimer(seconds, repeats, [block] { block(nil); });
            return t;
        });
        replaceClassMethod(NSTimer.class, @selector(scheduledTimerWithTimeInterval:target:selector:userInfo:repeats:),
                           ^id(id, NSTimeInterval seconds, id target, SEL selector, id, BOOL repeats) {
            FakeTimer* t = [FakeTimer new];
            t.number = addTimer(seconds, repeats, [target, selector] {
                ((void (*)(id, SEL, id))[target methodForSelector:selector])(target, selector, nil);
            });
            return t;
        });
        replaceMethod(NSWorkspace.class, @selector(openURL:), ^BOOL(id, NSURL* url) { rig->note("browser " + shown(url)); return YES; });
        replaceClassMethod(ScrobbleCache.class, @selector(shared), ^id(id) { return rig->cache_; });
        replaceClassMethod(LastFmClient.class, @selector(shared), ^id(id) { return rig->client_; });
        replaceClassMethod(LastFmAuth.class, @selector(shared), ^id(id) { return rig->auth_; });
        replaceClassMethod(ScrobbleService.class, @selector(shared), ^id(id) { return rig->service_; });
    }

    void observe() {
        const auto on = [&](NSNotificationName name, void (^told)(NSDictionary*)) {
            [observers_ addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                                              usingBlock:^(NSNotification* n) { told(n.userInfo); }]];
        };
        on(ScrobbleServiceStateDidChangeNotification, ^(NSDictionary*) {
            static const char* const names[] = {"unauthenticated", "idle", "processing", "sleeping", "suspended", "shutting down", "shut down"};
            note(std::string("service ") + names[service_.state]);
        });
        on(LastFmAuthStateDidChangeNotification, ^(NSDictionary*) {
            static const char* const names[] = {"signed out", "requesting token", "waiting for approval", "exchanging token", "signed in", "error"};
            note(std::string("account ") + names[auth_.state]);
        });
        on(ScrobbleCacheDidChangeNotification, ^(NSDictionary*) { note("queue changed"); });
        on(ScrobbleServiceDidScrobbleNotification, ^(NSDictionary* info) {
            note("scrobbled " + jl::str([info[@"accepted"] stringValue]) + ", ignored " + jl::str([info[@"ignored"] stringValue]));
        });
        on(ScrobbleDidSubmitNotification, ^(NSDictionary*) { note("submitted"); });
        on(ScrobbleServiceDidFailNotification, ^(NSDictionary* info) {
            note("dropped " + jl::str([info[@"droppedCount"] stringValue]) + ": " + shown((NSError*)info[@"error"]));
        });
        on(ScrobbleServiceNowPlayingDidChangeNotification, ^(NSDictionary* info) {
            ScrobbleTrack* t = info[@"track"];
            note(t ? "now playing " + jl::str(t.artist) + " - " + jl::str(t.title) : "nothing playing");
        });
    }

    static ScrobbleTrack* track(const Play& p) {
        ScrobbleTrack* t = [[ScrobbleTrack alloc] initWithArtist:jl::ns(p.artist) title:jl::ns(p.title) duration:p.duration];
        t.timestamp -= p.secondsAgo;
        return t;
    }
    static metadb_handle_ptr handle(const Tags& t) {
        const auto info = std::make_shared<metadb_info_container>();
        const auto tag = [&](const char* name, const std::optional<std::string>& value) { if (value) info->held.tags[name] = *value; };
        tag("artist", t.artist);
        tag("title", t.title);
        tag("album", t.album);
        tag("album artist", t.albumArtist);
        tag("tracknumber", t.trackNumber);
        info->held.length = t.length;
        return {info};
    }

    void moveTo(std::int64_t t) {
        theClock->advance(std::chrono::microseconds(t - now));
        now = t;
    }
    void finish(std::size_t index, NSData* data, NSError* error) {
        void (^done)(NSData*, NSURLResponse*, NSError*) = nil;
        if (index < sent.size()) std::swap(done, sent[index].done);
        if (!done) { note("nothing waits for that"); return; }
        done(data, nil, error);
        drain();
    }
    // Until neither the main queue nor the queue file's two have anything left
    void drain() {
        for (int i = 0; i < 4; ++i) {
            __block bool reached = false;
            dispatch_async(dispatch_get_main_queue(), ^{ reached = true; });
            while (!reached) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
            dispatch_sync((dispatch_queue_t)[cache_ valueForKey:@"syncQueue"], ^{});
            dispatch_sync((dispatch_queue_t)[cache_ valueForKey:@"writeQueue"], ^{});
        }
    }
};

void send(NSURLRequest* request, void (^done)(NSData*, NSURLResponse*, NSError*)) {
    sent.push_back({request, done});
    rig->note(scenarios::shortRequest(jl::str(request.HTTPMethod), jl::str(request.URL.absoluteString), MacRig::body(request)));
}

}  // namespace

TEST(scenarios) {
    @autoreleasepool {
        scenarios::runAll([] { return std::make_unique<MacRig>(); });
    }
}
