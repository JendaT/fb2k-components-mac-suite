#pragma once

#include "album_art/Retry.h"

JL_COMPONENT_BEGIN(album_art)

// Whether an id may go into an address. It can come from a tag, so it must be a UUID in its plain form and nothing else.
bool isReleaseId(std::string_view id);

std::string musicBrainzUrl(const TrackInfo& track);
struct Release { std::string id; std::optional<std::string> groupId; std::string artist = {}, album = {}; int year = 0, trackCount = 0; };
std::vector<Release> musicBrainzReleases(std::string_view reply);   // in its order. The ids are what the reply says
std::optional<TrackList> musicBrainzTracks(std::string_view reply);   // of a release. Nothing if the reply has none

// What MusicBrainz wants to be told: the program, and where to ask about it.
std::string musicBrainzUserAgent(const std::optional<std::string>& program, const std::optional<std::string>& version);

// Finds the releases that a track may be from, and what is on them. One request a second, as MusicBrainz demands, so there is one of these for
// all searches. Main thread.
class MusicBrainz final : public std::enable_shared_from_this<MusicBrainz> {
public:
    static constexpr const char* kName = "MusicBrainz";
    using Done = std::function<void(std::vector<Release> releases, std::optional<SourceError> error)>;

    MusicBrainz(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::string userAgent)
        : http_(std::move(http)), executor_(std::move(executor)), clock_(std::move(clock)), userAgent_(std::move(userAgent)) {}

    // Not inside the call, and not at all once it is cancelled. Repeats need budget. A release that the track's tags name
    // needs no request.
    void lookup(const TrackInfo& track, Millis budget, CancelToken cancel, Done done);
    // As lookup, for a release that isReleaseId allows.
    void tracks(const std::string& releaseId, Millis budget, CancelToken cancel, ArtworkSource::TracksDone done);

private:
    using Answer = std::function<void(const SourceReply& reply, std::optional<SourceError> error)>;
    static constexpr std::chrono::seconds kPause{1};
    struct Lookup { std::string url; CancelToken cancel; Answer answer; MonoTime until{}, due{}; Retry retry; };

    void ask(std::string url, Millis budget, CancelToken cancel, Answer answer);
    void work();
    void send(Lookup lookup);

    const std::shared_ptr<HttpClient> http_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const std::string userAgent_;
    std::vector<Lookup> waiting_;                                  // for their turn, or to be asked again
    MonoTime next_{};                                              // turn
    TimerToken timer_;
};

JL_COMPONENT_END
