//
//  ScenarioRig.h
//  foo_jl_scrobble_mac
//
//  What scenarios.txt asks Last.fm for directly. No platform has classes of its own around that.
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

} // namespace fake
