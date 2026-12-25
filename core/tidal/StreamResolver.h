//
//  StreamResolver.h
//
//  Streams for tracks, with the fall to a lower quality where TIDAL has none,
//  and what is known about each track
//

#pragma once

#include "tidal/ApiClient.h"
#include "tidal/StreamCache.h"

JL_COMPONENT_BEGIN(tidal)

/// What the resolver needs of the program around it. Any thread.
struct StreamHost {
    /// Refreshes the session's token when it has run out. Runs `done` once, on
    /// any thread; a failure is the caller's answer.
    std::function<void(std::function<void(const std::optional<Failure> &failure)> done)> ensureValidToken;
    std::function<Quality()> preferredQuality;
    std::function<bool()> isDashEnabled;
};

/// Null comes with a failure.
using StreamDone = std::function<void(const Shared<PlaybackInfo> &info, const std::optional<Failure> &failure)>;

/// Neither, when TIDAL's answer names no track.
using TrackDone = std::function<void(const Shared<Track> &track, const std::optional<Failure> &failure)>;

/// Any thread. Answers come inside the call when nothing has to be asked, else
/// on any thread, and never through the main thread, which may be waiting for
/// one. Cheap to copy; copies are the same resolver.
class StreamResolver {
public:
    StreamResolver(ApiClient api, std::shared_ptr<Clock> clock, std::shared_ptr<StreamCache> streams, StreamHost host);

    /// Drops everything kept, and keeps no stream from then on.
    void shutdown() const;

    // MARK: Streams

    /// At the quality set in the preferences, or the best below it that TIDAL
    /// gives.
    void resolveStream(const std::string &trackId, StreamDone done) const;

    /// The same from an explicit quality (a playlist entry's "?q=" pin), which
    /// is the ceiling, not a guarantee.
    void resolveStream(const std::string &trackId, Quality quality, StreamDone done) const;

    /// Forgets the track's streams at every quality (e.g. after a 403).
    void forgetStreams(const std::string &trackId) const;

    // MARK: Metadata

    void fetchTrack(const std::string &trackId, TrackDone done) const;

    /// Takes tracks a list response already carried.
    ///
    /// foobar2000 opens an info reader per imported location, so without this a
    /// favourites pull of N tracks issues N authenticated GETs for data the
    /// browser and the sync engine already hold. A full cache makes room for
    /// them (MetadataSeed.h).
    void seedTracks(const ListOf<Track> &tracks) const;

    /// Null when it isn't known. Never asks TIDAL.
    Shared<Track> cachedTrack(const std::string &trackId) const;

private:
    struct State;
    std::shared_ptr<State> state_;
};

JL_COMPONENT_END
