//
//  ScenarioTests.cpp
//  foo_jl_scrobble_mac
//
//  fixtures/scenarios.txt with the core alone. The Mac component runs the same
//  file through its Objective-C classes.
//

#include "FakeWorld.h"

using namespace fake;
using scenarios::Play, scenarios::Tags;

namespace {

std::string shownUrl(const std::string& u) {
    return url::cleanLikeNSURL(u).value_or(u);
}
std::string shownLink(const std::string& u) { return u.empty() ? "-" : shownUrl(u); }
std::string shown(const std::optional<std::string>& s) { return s.value_or("-"); }
std::string shown(const ApiError& e) { return std::to_string(e.code) + " " + e.message; }

class CoreRig final : public scenarios::Rig {
public:
    CoreRig() {
        w.network->told = [this](const HttpRequest& r) {
            note(scenarios::shortRequest(r.method, shownUrl(r.url), std::string(r.body.begin(), r.body.end())));
        };
        w.lines->told = [this](std::string_view line) { note("log [Scrobble] " + std::string(line)); };
        w.opened = [this](const std::string& url) { note("browser " + url); };
        tokens.push_back(s.auth.changed.add([this] { note(std::string("account ") + scenarios::kAccountStates[static_cast<std::size_t>(s.auth.state())]); }));
        tokens.push_back(s.submitter.stateChanged.add([this] { note(std::string("service ") + scenarios::kServiceStates[static_cast<std::size_t>(s.submitter.state())]); }));
        tokens.push_back(s.queue.changed.add([this] { note("queue changed"); }));
        scrobbled = s.submitter.scrobbled.add([this](const LastFmReply::ScrobbleCounts& c) {
            note("scrobbled " + std::to_string(c.accepted) + ", ignored " + std::to_string(c.ignored));
            note("submitted");
        });
        dropped = s.submitter.dropped.add([this](const ApiError& e, std::size_t n) { note("dropped " + std::to_string(n) + ": " + shown(e)); });
        playing = s.submitter.nowPlayingChanged.add([this](const Track* t) { note(t ? "now playing " + t->displayText() : "nothing playing"); });
    }

    void set(const std::string& key, std::int64_t value) override { w.settings->setInt("foo_scrobble." + key, value); }
    void account(const std::string& key, const std::string& name) override { w.secrets->held = {{"lastfm_session", key}, {"lastfm_username", name}}; }
    void saved(const std::vector<Play>& plays) override {
        w.file->held.emplace();
        for (const Play& p : plays) w.file->held->push_back(track(p, w.clock->wall()));
    }
    void advance(double seconds) override { w.advance(seconds); }
    void answer(std::size_t index, const std::string& body) override { finish(index, FakeHttp::text(200, body)); }
    void fail(std::size_t index, std::int64_t code, const std::string& text) override {
        finish(index, index < w.network->sent.size() ? failure(w.network->sent[index].request, code, text) : Error{});
    }

    std::string file() override {
        if (!w.file->held) return "no file";
        std::vector<std::string> titles;
        for (const Track& t : *w.file->held) titles.push_back(t.title);
        return "file " + joined(titles, ", ");
    }
    std::string counts() override {
        return "pending " + std::to_string(s.queue.pendingCount()) + ", in flight " + std::to_string(s.queue.inFlightCount()) + ", accepted " +
               std::to_string(s.submitter.sessionCount());
    }
    std::string who() override {
        std::string line = "user " + (s.auth.session() ? s.auth.session()->username : "-") + ", error " + shown(s.auth.errorMessage()) + ", link " +
                           shownLink(s.auth.pictureUrl()) + (s.auth.picture() ? ", picture" : "") + (s.auth.isAuthenticated() ? ", signed in" : ", not signed in") + ", stored";
        for (const auto& [name, value] : w.secrets->held) line += " " + name + "=" + value;
        return line;
    }
    std::string raw(std::size_t index) override {
        if (index >= w.network->sent.size()) return "not sent";
        const HttpRequest& r = w.network->sent[index].request;
        std::string out = r.method + " " + shownUrl(r.url);
        for (const auto& [name, value] : r.headers) out += "\n" + name + ": " + value;
        return out + (r.body.empty() ? "" : "\n" + std::string(r.body.begin(), r.body.end()));
    }

    void start() override { s.submitter.start(); settle(); }
    void stop() override { s.submitter.stop(); settle(); }
    void process() override { s.submitter.process(); settle(); }
    void queue(const Play& p) override { s.submitter.submit(track(p, w.clock->wall())); settle(); }
    void queueForShutdown(const Play& p) override { s.submitter.keepForNextStart(track(p, w.clock->wall())); settle(); }
    void nowPlaying(const Play& p) override { s.submitter.sendNowPlaying(track(p, w.clock->wall())); settle(); }
    void clearNowPlaying() override { s.submitter.clearNowPlaying(); settle(); }
    void signIn() override {
        s.auth.start([this](const std::optional<ApiError>& error) { note(error ? "sign-in failed: " + shown(*error) : "sign-in succeeded"); });
        settle();
    }
    void cancelSignIn() override { s.auth.cancel(); settle(); }
    void signOut() override { s.auth.signOut(); settle(); }
    void chart(const std::string& kind, const std::string& user, const std::string& period, std::int64_t limit) override {
        const ChartKind k = kind == "albums" ? ChartKind::Albums : kind == "artists" ? ChartKind::Artists : ChartKind::Tracks;
        s.api.fetchChart(k, user, period, limit, [this](const ApiReply<std::vector<ChartItem>>& r) {
            if (r.error) { note("chart failed: " + shown(*r.error)); return; }
            note("chart of " + std::to_string(r.value.size()));
            for (const ChartItem& i : r.value)
                note("  " + std::to_string(i.rank) + " " + i.artist + " - " + i.name + " x" + std::to_string(i.playcount) + " " + shownLink(i.imageUrl));
        });
        settle();
    }
    void recent(const std::string& user, std::int64_t limit) override {
        s.api.fetchRecentPlays(user, limit, [this](const ApiReply<std::vector<RecentPlay>>& r) {
            if (r.error) { note("recent failed: " + shown(*r.error)); return; }
            note("recent " + std::to_string(r.value.size()));
            for (const RecentPlay& p : r.value) note("  " + p.artist + " - " + p.name + (p.isNowPlaying ? " (now)" : ""));
        });
        settle();
    }
    void count(const std::string& user, std::int64_t from) override {
        s.api.fetchRecentCount(user, static_cast<double>(from), [this](const ApiReply<std::int64_t>& r) {
            note(r.error ? "count failed: " + shown(*r.error) : "count " + std::to_string(r.value));
        });
        settle();
    }
    void trackInfo(const std::string& artist, const std::string& title) override {
        s.api.fetchTrackInfo(artist, title, [this](const ApiReply<LastFmReply::TrackInfo>& r) {
            note(r.error ? "track info failed: " + shown(*r.error) : "track info " + shown(r.value.albumName) + " " + shownLink(r.value.imageUrl));
        });
        settle();
    }
    void artistImage(const std::string& artist) override {
        s.artistImages.find(artist, [this](const ApiReply<ArtistImages::Image>& r) {
            note(r.error ? "artist image failed: " + shown(*r.error) : "artist image " + (r.value ? shownUrl(*r.value) : "-"));
        });
        settle();
    }
    void streak(const std::string& user) override {
        lastStreak = s.streaks.start(user, [this](std::int64_t days, bool complete, std::int64_t checked) {
            note("streak " + std::to_string(days) + (complete ? " complete" : "") + ", " + std::to_string(checked) + " checked");
        }, [this](const StreakDiscovery::Outcome& o) {
            note("streak ends with " + std::to_string(o.days) + (o.scrobbledToday ? ", today too" : "") + (o.complete ? ", complete" : "") + ", at " +
                 std::to_string(wholeSeconds(o.calculatedAt) - scenarios::kStart) + (o.error ? ", " + shown(*o.error) : ""));
        });
        settle();
    }
    void cancelStreak() override { s.streaks.cancel(lastStreak); settle(); }

    void newTrack(const Tags& t) override { s.playback.newTrack(tags(t)); settle(); }
    void editedTrack(const Tags& t) override { s.playback.edited(tags(t)); settle(); }
    void time(double seconds) override { s.playback.time(seconds); settle(); }
    void seek(double seconds) override { s.playback.seek(seconds); settle(); }
    void pause(bool on) override { s.playback.pause(on); settle(); }
    void stopped(int reason) override {
        using Stop = PlaybackWatcher::Stop;
        s.playback.stop(reason == 2 ? Stop::StartingAnother : reason == 3 ? Stop::ShuttingDown : Stop::Ended);
        settle();
    }

private:
    World w;
    std::unique_ptr<Scrobbler> made = w.scrobbler();
    Scrobbler& s = *made;
    std::vector<ObserverList<>::Token> tokens;
    ObserverList<const LastFmReply::ScrobbleCounts&>::Token scrobbled;
    ObserverList<const ApiError&, std::size_t>::Token dropped;
    ObserverList<const Track*>::Token playing;
    std::uint64_t lastStreak = 0;

    void settle() { w.executor->runAll(); }
    void finish(std::size_t index, Result<HttpResponse> result) {
        if (!w.network->finish(index, std::move(result))) note("nothing waits for that");
        settle();
    }
    static std::optional<TrackTags> tags(const Tags& t) { return TrackTags{t.artist, t.title, t.album, t.albumArtist, t.trackNumber, t.length}; }
};

} // namespace

TEST(scenarios) {
    scenarios::runAll([] { return std::make_unique<CoreRig>(); });
}
