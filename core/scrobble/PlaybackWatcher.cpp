//
//  PlaybackWatcher.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/PlaybackWatcher.h"

#include "common/Text.h"

#include <cstdlib>

JL_COMPONENT_BEGIN(scrobble)

std::optional<Track> trackFrom(const TrackTags& tags, WallTime now) {
    // A tag that isn't UTF-8 is none
    const auto text = [](const std::optional<std::string>& tag) { return tag ? text::decodeLikeNSString(*tag).value_or("") : std::string(); };
    std::string artist = text(tags.artist), title = text(tags.title);
    if (artist.empty() || title.empty() || !ScrobbleRules::isTrackLongEnough(tags.length)) return std::nullopt;

    Track track = makeTrack(std::move(artist), std::move(title), static_cast<std::int64_t>(tags.length), now);
    track.album = text(tags.album);
    track.albumArtist = text(tags.albumArtist);
    if (tags.trackNumber) track.trackNumber = std::atoi(tags.trackNumber->c_str());     // "3/12" is 3
    return track;
}

PlaybackWatcher::PlaybackWatcher(Submitter& submitter, std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, std::shared_ptr<Log> log)
    : submitter_(submitter), clock_(std::move(clock)), executor_(std::move(executor)), log_(std::move(log)) {}

/// `startedAt` is the time that Last.fm gets
void PlaybackWatcher::submit(Track& track, std::int64_t startedAt) {
    track.timestamp = startedAt;
    later([this, copy = track] { submitter_.submit(copy); });
}

void PlaybackWatcher::newTrack(const std::optional<TrackTags>& tags) {
    log_->line("on_playback_new_track called");
    const WallTime now = clock_->wall();
    // The previous track goes out here, not once it was heard long enough: on the profile it would stand beside the
    // Now Playing entry of the same play.
    std::optional<Track> previous = std::exchange(track_, tags ? trackFrom(*tags, now) : std::nullopt);
    const bool valid = track_ && track_->isValid(wholeSeconds(now));
    const PlaybackDecision decision = tracker_.beginTrack(track_.has_value(), track_ ? static_cast<double>(track_->duration) : 0, valid, wholeSeconds(now));

    if (decision.scrobble && previous) {
        log_->line("Finalizing previous track");
        submit(*previous, decision.timestamp);
    }
    if (valid) log_->line("New track: " + track_->artist + " - " + track_->title + " (duration: " + std::to_string(track_->duration) + "s)");
    else log_->line("Track extraction failed or invalid");
}

void PlaybackWatcher::edited(const std::optional<TrackTags>& tags) {
    const WallTime now = clock_->wall();
    std::optional<Track> updated = tags ? trackFrom(*tags, now) : std::nullopt;
    if (!updated || !updated->isValid(wholeSeconds(now))) return;
    track_ = std::move(updated);
    tracker_.onTrackEdited(static_cast<double>(track_->duration), true);
}

// Once is enough: Last.fm shows a play as the current one for the length that comes with it
void PlaybackWatcher::time(double seconds) {
    if (!track_ || !tracker_.onTime(seconds).sendNowPlaying) return;
    log_->line("Sending Now Playing: " + track_->artist + " - " + track_->title);
    later([this, copy = *track_] { submitter_.sendNowPlaying(copy); });
}

void PlaybackWatcher::pause(bool on) {
    const PlaybackDecision decision = tracker_.onPause(on);
    if (!decision.scrobble || !track_) return;
    log_->line("Finalizing on pause");
    submit(*track_, decision.timestamp);
}

void PlaybackWatcher::stop(Stop reason) {
    if (reason == Stop::StartingAnother) return;    // newTrack() does it
    const PlaybackDecision decision = tracker_.onStop(false);
    if (decision.scrobble && track_) {
        if (reason == Stop::ShuttingDown) {
            // The main thread doesn't get to what is posted before the process ends
            track_->timestamp = decision.timestamp;
            log_->line("Saving scrobble at shutdown");
            submitter_.keepForNextStart(*track_);
        } else {
            submit(*track_, decision.timestamp);
        }
    }
    track_.reset();
    later([this] { submitter_.clearNowPlaying(); });
}

JL_COMPONENT_END
