//
//  ScenarioRig.h
//  foo_jl_scrobble_mac
//
//  A Scrobbler that does what scenarios.txt says and notes what comes of it
//

#pragma once

#include "FakeWorld.h"

namespace fake {

inline std::string shownUrl(const std::string& u) {
    return url::cleanLikeNSURL(u).value_or(u);
}
inline std::string shownLink(const std::string& u) { return u.empty() ? "-" : shownUrl(u); }
inline std::string shown(const std::optional<std::string>& s) { return s.value_or("-"); }
inline std::string shown(const ApiError& e) { return std::to_string(e.code) + " " + e.message; }

/// What the file asks Last.fm for directly
class AskingRig : public scenarios::Rig {
public:
    void chart(const std::string& kind, const std::string& user, const std::string& period, std::int64_t limit) override {
        const ChartKind k = kind == "albums" ? ChartKind::Albums : kind == "artists" ? ChartKind::Artists : ChartKind::Tracks;
        asked().api.fetchChart(k, user, period, limit, [this](const ApiReply<std::vector<ChartItem>>& r) {
            if (r.error) { note("chart failed: " + shown(*r.error)); return; }
            note("chart of " + std::to_string(r.value.size()));
            for (const ChartItem& i : r.value)
                note("  " + std::to_string(i.rank) + " " + i.artist + " - " + i.name + " x" + std::to_string(i.playcount) + " " + shownLink(i.imageUrl));
        });
        settle();
    }
    void recent(const std::string& user, std::int64_t limit) override {
        asked().api.fetchRecentPlays(user, limit, [this](const ApiReply<std::vector<RecentPlay>>& r) {
            if (r.error) { note("recent failed: " + shown(*r.error)); return; }
            note("recent " + std::to_string(r.value.size()));
            for (const RecentPlay& p : r.value) note("  " + p.artist + " - " + p.name + (p.isNowPlaying ? " (now)" : ""));
        });
        settle();
    }
    void count(const std::string& user, std::int64_t from) override {
        asked().api.fetchRecentCount(user, static_cast<double>(from), [this](const ApiReply<std::int64_t>& r) {
            note(r.error ? "count failed: " + shown(*r.error) : "count " + std::to_string(r.value));
        });
        settle();
    }
    void trackInfo(const std::string& artist, const std::string& title) override {
        asked().api.fetchTrackInfo(artist, title, [this](const ApiReply<LastFmReply::TrackInfo>& r) {
            note(r.error ? "track info failed: " + shown(*r.error) : "track info " + shown(r.value.albumName) + " " + shownLink(r.value.imageUrl));
        });
        settle();
    }
    void artistImage(const std::string& artist) override {
        asked().artistImages.find(artist, [this](const ApiReply<ArtistImages::Image>& r) {
            note(r.error ? "artist image failed: " + shown(*r.error) : "artist image " + (r.value ? shownUrl(*r.value) : "-"));
        });
        settle();
    }
    void streak(const std::string& user) override {
        lastStreak = asked().streaks.start(user, [this](std::int64_t days, bool complete, std::int64_t checked) {
            note("streak " + std::to_string(days) + (complete ? " complete" : "") + ", " + std::to_string(checked) + " checked");
        }, [this](const StreakDiscovery::Outcome& o) {
            note("streak ends with " + std::to_string(o.days) + (o.scrobbledToday ? ", today too" : "") + (o.complete ? ", complete" : "") + ", at " +
                 std::to_string(wholeSeconds(o.calculatedAt) - scenarios::kStart) + (o.error ? ", " + shown(*o.error) : ""));
        });
        settle();
    }
    void cancelStreak() override { asked().streaks.cancel(lastStreak); settle(); }

protected:
    virtual Scrobbler& asked() = 0;
    virtual void settle() = 0;

private:
    std::uint64_t lastStreak = 0;
};

/// The core alone. A platform puts its own parts in place of those that are virtual, and its own queue file.
class ScrobblerRig : public AskingRig {
public:
    explicit ScrobblerRig(decltype(World::queueFile) queueFile = nullptr) : w(std::move(queueFile)) {
        w.network->told = [this](const HttpRequest& r) {
            note(scenarios::shortRequest(r.method, sentUrl(r.url), std::string(r.body.begin(), r.body.end())));
        };
        w.lines->told = [this](std::string_view line) { note("log [Scrobble] " + std::string(line)); };
        w.opened = [this](const std::string& url) { note("browser " + url); };
        tokens.push_back(s.auth.changed.add([this] { note(std::string("account ") + scenarios::kAccountStates[static_cast<std::size_t>(s.auth.state())]); }));
        for (const auto& account : s.accounts.all()) {
            tokens.push_back(account->changed.add([this, a = account.get(), last = std::string("idle, Not connected")]() mutable {
                const std::string line = std::string(scenarios::kSubmitterStates[static_cast<std::size_t>(a->submitter.state())]) + ", " + a->statusText();
                if (std::exchange(last, line) != line) note(std::string(a->info().id) + ": " + line);
            }));
            tokens.push_back(account->queue.changed.add([this, a = account.get()] { note(std::string(a->info().id) + " queue changed"); }));
        }
        scrobbled = s.accounts.lastFm().scrobbled.add([this](const LastFmReply::ScrobbleCounts& c) {
            note("scrobbled " + std::to_string(c.accepted) + ", ignored " + std::to_string(c.ignored));
        });
        w.questions->answer = [this](const Prompt& p) {
            std::string line = "asks: " + p.title + " / " + p.message + " /";
            for (const std::string& button : p.buttons) line += " [" + button + "]";
            note(line);
            return pressed;
        };
        playing = s.accounts.nowPlayingChanged.add([this](const Track* t) { note(t ? "now playing " + t->displayText() : "nothing playing"); });
    }

    void set(const std::string& key, std::int64_t value) override { w.settings->setInt("foo_scrobble." + key, value); }
    void account(const std::string& key, const std::string& name) override { w.secrets->held = {{"lastfm_session", key}, {"lastfm_username", name}}; }
    void setText(const std::string& key, const std::string& value) override { w.settings->setString("foo_scrobble." + key, value); }
    void secret(const std::string& name, const std::string& value) override { w.secrets->held[name] = value; }
    void saved(const std::string& service, const std::vector<scenarios::Play>& plays) override {
        std::vector<Track>& held = fileOf(service).held.emplace();
        for (const scenarios::Play& p : plays) held.push_back(track(p, w.clock->wall()));
    }
    void advance(double seconds) override { w.advance(seconds); }
    void answer(std::size_t index, int status, const std::map<std::string, std::string>& headers, const std::string& body) override {
        HttpResponse response = FakeHttp::text(status, body);
        for (const auto& [name, value] : headers) response.headers.emplace_back(name, value);
        finish(index, std::move(response));
    }
    void fail(std::size_t index, std::int64_t code, const std::string& text) override {
        finish(index, index < w.network->sent.size() ? failure(w.network->sent[index].request, code, text) : Error{});
    }

    std::string file(const std::string& service) override {
        const File& f = fileOf(service);
        if (!f.held) return "no file";
        std::vector<std::string> titles;
        for (const Track& t : *f.held) titles.push_back(t.title);
        return "file " + joined(titles, ", ");
    }
    std::string counts() override {
        const Account& a = s.accounts.lastFm();
        return "pending " + std::to_string(a.queue.pendingCount()) + ", in flight " + std::to_string(a.queue.inFlightCount()) + ", accepted " +
               std::to_string(a.submitter.sessionCount());
    }
    std::string service(const std::string& id) override {
        const Account& a = named(s, id);
        std::string line = a.statusText() + "; " + scenarios::kSubmitterStates[static_cast<std::size_t>(a.submitter.state())] + "; pending " +
                           std::to_string(a.queue.pendingCount()) + ", in flight " + std::to_string(a.queue.inFlightCount()) + ", sent " +
                           std::to_string(a.submitter.sessionCount()) + "; stored";
        for (const char* key : {"connection", "enabled", "server", "username", "account_id", "queue_owner", "queue_secret"}) {
            const std::string name = "foo_scrobble.service_" + id + "_" + key;
            const std::int64_t one = w.settings->getInt(name, -7);
            const std::string value = one == -7 || one != w.settings->getInt(name, -8) ? w.settings->getString(name, "") : std::to_string(one);
            if (!value.empty()) line += std::string(" ") + key + "=" + value;
        }
        return line;
    }
    void connect(const std::string& id, const std::string& server, const std::string& username, const std::string& secret) override {
        named(s, id).connect(server, username, secret, [this, id](const std::optional<std::string>& error) { note("connecting " + id + ": " + error.value_or("ok")); });
        settle();
    }
    void cancelConnecting(const std::string& id) override { named(s, id).cancelSignIn(); settle(); }
    void disconnect(const std::string& id, bool discard) override { named(s, id).disconnect(discard); settle(); }
    void enable(const std::string& id, bool on) override { named(s, id).setEnabled(on); settle(); }
    std::string who() override {
        std::string line = "user " + (s.auth.session() ? s.auth.session()->username : "-") + ", error " + shown(s.auth.errorMessage()) + ", link " +
                           shownLink(s.auth.pictureUrl()) + (s.auth.picture() ? ", picture" : "") + (s.auth.isAuthenticated() ? ", signed in" : ", not signed in") + ", stored";
        for (const auto& [name, value] : w.secrets->held) line += " " + name + "=" + value;
        return line;
    }
    std::string raw(std::size_t index) override {
        if (index >= w.network->sent.size()) return "not sent";
        const HttpRequest& r = w.network->sent[index].request;
        std::string out = r.method + " " + sentUrl(r.url);
        for (const auto& [name, value] : std::map(r.headers.begin(), r.headers.end())) out += "\n" + name + ": " + value;
        return out + (r.body.empty() ? "" : "\n" + scenarios::shownBody(std::string(r.body.begin(), r.body.end())));
    }

    void start() override { s.accounts.start(); settle(); }
    void stop() override { s.accounts.stop(); settle(); }
    void process() override { s.accounts.lastFm().submitter.process(); settle(); }
    void queue(const scenarios::Play& p) override { s.accounts.submit(track(p, w.clock->wall())); settle(); }
    void queueForShutdown(const scenarios::Play& p) override { s.accounts.keepForNextStart(track(p, w.clock->wall())); settle(); }
    void nowPlaying(const scenarios::Play& p) override { s.accounts.sendNowPlaying(track(p, w.clock->wall())); settle(); }
    void clearNowPlaying() override { s.accounts.clearNowPlaying(); settle(); }
    void signIn() override {
        s.auth.start([this](const std::optional<ApiError>& error) { note(error ? "sign-in failed: " + shown(*error) : "sign-in succeeded"); });
        settle();
    }
    void cancelSignIn() override { s.auth.cancel(); settle(); }
    void signOut() override { s.auth.signOut(); settle(); }
    void newTrack(const scenarios::Tags& t) override { s.playback.newTrack(tags(t)); settle(); }
    void editedTrack(const scenarios::Tags& t) override { s.playback.edited(tags(t)); settle(); }
    void time(double seconds) override { s.playback.time(seconds); settle(); }
    void seek(double seconds) override { s.playback.seek(seconds); settle(); }
    void pause(bool on) override { s.playback.pause(on); settle(); }
    void stopped(int reason) override {
        using Stop = PlaybackWatcher::Stop;
        s.playback.stop(reason == 2 ? Stop::StartingAnother : reason == 3 ? Stop::ShuttingDown : Stop::Ended);
        settle();
    }

protected:
    struct RigWorld : World {
        explicit RigWorld(decltype(World::queueFile) own) { if (own) queueFile = std::move(own); }
    } w;
    std::unique_ptr<Scrobbler> made = w.scrobbler();
    Scrobbler& s = *made;

    void settle() override { w.advance(0); w.executor->runAll(); }
    File& fileOf(const std::string& service) const { return *w.files.at(named(s, service).info().queueName()); }
    /// The address as the platform's client sends it
    virtual std::string sentUrl(const std::string& u) const { return shownUrl(u); }

private:
    std::vector<ObserverList<>::Token> tokens;
    ObserverList<const LastFmReply::ScrobbleCounts&>::Token scrobbled;
    ObserverList<const Track*>::Token playing;

    Scrobbler& asked() override { return s; }
    void finish(std::size_t index, Result<HttpResponse> result) {
        if (!w.network->finish(index, std::move(result))) note("nothing waits for that");
        settle();
    }
    static std::optional<TrackTags> tags(const scenarios::Tags& t) { return TrackTags{t.artist, t.title, t.album, t.albumArtist, t.trackNumber, t.length}; }
};

} // namespace fake
