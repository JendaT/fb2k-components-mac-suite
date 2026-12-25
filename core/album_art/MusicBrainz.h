#pragma once

#include "album_art/ArtworkSource.h"
#include "common/Collections.h"

#include <deque>

JL_COMPONENT_BEGIN(album_art)

// Whether an id may go into an address. It can come from a tag, so it must be a UUID in its plain form and nothing else.
bool isReleaseId(std::string_view id);

std::string musicBrainzUrl(const TrackInfo& track);
std::optional<std::string> musicBrainzReleaseId(std::string_view reply);   // of the first release that matches well enough

// What MusicBrainz wants to be told: the program, and where to ask about it.
std::string musicBrainzUserAgent(const std::optional<std::string>& program, const std::optional<std::string>& version);

// Finds the id of a track's release. One request a second, as MusicBrainz demands, so there is one of these.
class MusicBrainz final : public std::enable_shared_from_this<MusicBrainz> {
public:
    using Done = std::function<void(std::optional<std::string> releaseId, std::optional<SourceError> error)>;

    MusicBrainz(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::string userAgent);

    // Main thread. The id comes there too, but later. One from the track's tags needs no request.
    void lookup(const TrackInfo& track, Done done);
    void cancel();

private:
    struct Lookup { std::string url; Done done; };
    using Job = std::optional<Lookup>;                             // none: cancel the request that is out, in its turn

    void add(Job job);
    void work();
    bool mayGo();
    void send(Lookup lookup);

    const std::shared_ptr<HttpClient> http_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const std::string userAgent_;
    std::atomic<bool> cancelled_ = false;
    // On the lane only.
    std::deque<Job> jobs_;
    TokenBucket bucket_;
    std::optional<WallTime> deadline_;                             // of the first job's wait
    bool waiting_ = false;
    TimerToken timer_;
    CancelToken request_;
    const std::shared_ptr<Lane> lane_;
};

JL_COMPONENT_END
