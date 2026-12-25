//
//  ScenarioTests.mm
//  foo_jl_scrobble_mac
//
//  core/scrobble/tests/fixtures/scenarios.txt through what the views use: the
//  Objective-C classes, the notifications and the queue's file. ScenarioTests.cpp
//  runs it with the core alone.
//

#import <AppKit/AppKit.h>

#include "scrobble/tests/FakeWorld.h"

#import "../src/Core/CoreBridge.h"
#import "../src/Core/RecentTrack.h"
#import "../src/Core/ScrobbleConfig.h"
#import "../src/Core/ScrobbleNotifications.h"
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Core/TopAlbum.h"
#import "../src/Integration/ScrobbleEvents.h"
#import "../src/LastFm/LastFmAuth.h"
#import "../src/LastFm/LastFmClient.h"
#import "../src/Services/ScrobbleCache.h"
#import "../src/Services/ScrobbleQueueFile.h"
#import "../src/Services/ScrobbleService.h"

using scenarios::Play, scenarios::Tags;

namespace {

std::string shown(NSString* s) { return s ? jl::str(s) : "-"; }
std::string shown(NSURL* u) { return shown(u.absoluteString); }
std::string shown(NSError* e) { return std::to_string(e.code) + " " + shown(e.localizedDescription); }
std::string sentUrl(const std::string& u) { return shown([NSURL URLWithString:jl::ns(u)]); }

/// The scrobbler that the classes under test find
jl::scrobble::Scrobbler* current = nullptr;

class MacRig final : public scenarios::Rig {
public:
    MacRig() {
        folder_ = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:folder_ withIntermediateDirectories:YES attributes:nil error:nil];
        w.network->told = [this](const jl::HttpRequest& r) {
            note(scenarios::shortRequest(r.method, sentUrl(r.url), std::string(r.body.begin(), r.body.end())));
        };
        w.lines->told = [this](std::string_view line) { note("log [Scrobble] " + std::string(line)); };
        w.opened = [this](const std::string& url) { note("browser " + sentUrl(url)); };
        w.queueFile = std::make_shared<ScrobbleQueueFile>(path());
        made_ = w.scrobbler();
        current = made_.get();
        events_ = ScrobblePostEvents(*made_);
        observe();
    }
    ~MacRig() override {
        for (id token in observers_) [NSNotificationCenter.defaultCenter removeObserver:token];
        [NSFileManager.defaultManager removeItemAtPath:folder_ error:nil];
        events_.reset();
        current = nullptr;
    }

    void set(const std::string& key, std::int64_t value) override { w.settings->setInt("foo_scrobble." + key, value); }
    void account(const std::string& key, const std::string& name) override { w.secrets->held = {{"lastfm_session", key}, {"lastfm_username", name}}; }
    void saved(const std::vector<Play>& plays) override {
        NSMutableArray* tracks = [NSMutableArray array];
        for (const Play& p : plays) [tracks addObject:track(p)];
        [[NSKeyedArchiver archivedDataWithRootObject:tracks requiringSecureCoding:YES error:nil] writeToFile:path() atomically:YES];
    }
    void advance(double seconds) override { w.advance(seconds); }
    void answer(std::size_t index, const std::string& body) override { finish(index, jl::FakeHttp::text(200, body)); }
    void fail(std::size_t index, std::int64_t code, const std::string& text) override {
        finish(index, index < w.network->sent.size() ? fake::failure(w.network->sent[index].request, code, text) : jl::Error{});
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
        for (const auto& [name, value] : w.secrets->held) line += " " + name + "=" + value;
        return line;
    }
    std::string raw(std::size_t index) override {
        if (index >= w.network->sent.size()) return "not sent";
        const jl::HttpRequest& r = w.network->sent[index].request;
        std::string out = r.method + " " + sentUrl(r.url);
        for (const auto& [name, value] : r.headers) out += "\n" + name + ": " + value;
        return out + (r.body.empty() ? "" : "\n" + std::string(r.body.begin(), r.body.end()));
    }

    void start() override { made_->submitter.start(); drain(); }
    void stop() override { made_->submitter.stop(); drain(); }
    void process() override { made_->submitter.process(); drain(); }
    void queue(const Play& p) override { made_->submitter.submit(track(p).coreTrack); drain(); }
    void queueForShutdown(const Play& p) override { made_->submitter.keepForNextStart(track(p).coreTrack); drain(); }
    void nowPlaying(const Play& p) override { made_->submitter.sendNowPlaying(track(p).coreTrack); drain(); }
    void clearNowPlaying() override { made_->submitter.clearNowPlaying(); drain(); }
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

    void newTrack(const Tags& t) override { made_->playback.newTrack(tags(t)); drain(); }
    void editedTrack(const Tags& t) override { made_->playback.edited(tags(t)); drain(); }
    void time(double s) override { made_->playback.time(s); drain(); }
    void seek(double s) override { made_->playback.seek(s); drain(); }
    void pause(bool on) override { made_->playback.pause(on); drain(); }
    void stopped(int reason) override {
        using Stop = jl::scrobble::PlaybackWatcher::Stop;
        made_->playback.stop(reason == 2 ? Stop::StartingAnother : reason == 3 ? Stop::ShuttingDown : Stop::Ended);
        drain();
    }

private:
    fake::World w;
    std::unique_ptr<jl::scrobble::Scrobbler> made_;
    std::shared_ptr<void> events_;
    LastFmClient* client_ = [LastFmClient shared];
    LastFmAuth* auth_ = [LastFmAuth shared];
    ScrobbleService* service_ = [ScrobbleService shared];
    NSMutableArray* observers_ = [NSMutableArray array];
    NSUUID* streak_ = nil;
    NSString* folder_;

    NSString* path() { return [folder_ stringByAppendingPathComponent:@"queue.plist"]; }

    void observe() {
        const auto on = [&](NSNotificationName name, void (^told)(NSDictionary*)) {
            [observers_ addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                                              usingBlock:^(NSNotification* n) { told(n.userInfo); }]];
        };
        on(ScrobbleServiceStateDidChangeNotification, ^(NSDictionary*) {
            note(std::string("service ") + scenarios::kServiceStates[service_.state]);
        });
        on(LastFmAuthStateDidChangeNotification, ^(NSDictionary*) {
            note(std::string("account ") + scenarios::kAccountStates[auth_.state]);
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

    ScrobbleTrack* track(const Play& p) { return [ScrobbleTrack trackWithCoreTrack:fake::track(p, w.clock->wall())]; }
    static std::optional<jl::scrobble::TrackTags> tags(const Tags& t) {
        return jl::scrobble::TrackTags{t.artist, t.title, t.album, t.albumArtist, t.trackNumber, t.length};
    }
    void drain() { w.executor->runAll(); }
    void finish(std::size_t index, jl::Result<jl::HttpResponse> result) {
        if (!w.network->finish(index, std::move(result))) note("nothing waits for that");
        drain();
    }
};

}  // namespace

jl::scrobble::Scrobbler& jl::scrobble::scrobbler() { return *current; }

TEST(scenarios) {
    @autoreleasepool {
        scenarios::runAll([] { return std::make_unique<MacRig>(); });
    }
}
