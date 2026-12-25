//
//  PlaybackWatcher.h
//  foo_jl_scrobble_mac
//
//  Follows playback and hands over what is to be scrobbled. Main thread.
//

#pragma once

#include "scrobble/PlaybackTracker.h"
#include "scrobble/Submitter.h"

JL_COMPONENT_BEGIN(scrobble)

/// The first value of each tag, as foobar2000 has it
struct TrackTags {
    std::optional<std::string> artist, title, album, albumArtist, trackNumber;
    double length = 0;                              // seconds
};

/// Nothing without an artist and a title, or if the length can't be scrobbled
std::optional<Track> trackFrom(const TrackTags& tags, WallTime now);

class PlaybackWatcher {
public:
    PlaybackWatcher(Submitter& submitter, std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, std::shared_ptr<Log> log);

    enum class Stop { Ended, StartingAnother, ShuttingDown };

    // No tags: foobar2000 knows nothing about the track
    void newTrack(const std::optional<TrackTags>& tags);
    void edited(const std::optional<TrackTags>& tags);
    void time(double seconds);
    void seek(double seconds) { tracker_.onSeek(seconds); }
    void pause(bool on);
    void stop(Stop reason);

private:
    void submit(Track& track, std::int64_t startedAt);
    void later(std::function<void()> f) { executor_->postMain(life_.guard(std::move(f))); }

    Submitter& submitter_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<Executor> executor_;
    std::shared_ptr<Log> log_;
    std::optional<Track> track_;
    PlaybackTracker tracker_;
    LifeToken life_;
};

JL_COMPONENT_END
