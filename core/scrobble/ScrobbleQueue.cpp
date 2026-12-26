#include "scrobble/ScrobbleQueue.h"

#include <algorithm>
#include <cmath>
#include <iterator>

JL_COMPONENT_BEGIN(scrobble)

// Recent scrobbles window for duplicate detection (30 minutes)
static constexpr double kDuplicateWindow = 30 * 60;

// Timestamp tolerance for treating two submissions as the same play
static constexpr double kDuplicateTimestampTolerance = 60;

void ScrobbleQueue::enqueue(Track track) {
    pending_.push_back(std::move(track));
}

std::vector<Track> ScrobbleQueue::dequeue(std::size_t count) {
    const auto end = pending_.begin() + static_cast<std::ptrdiff_t>(std::min(count, pending_.size()));
    std::vector<Track> batch(pending_.begin(), end);
    pending_.erase(pending_.begin(), end);
    inFlight_.insert(inFlight_.end(), batch.begin(), batch.end());
    return batch;
}

std::vector<Track> ScrobbleQueue::leaveFlight(const std::vector<Track>& tracks) {
    std::vector<Track> left;
    for (const Track& track : tracks) {
        const auto it = std::find_if(inFlight_.begin(), inFlight_.end(),
                                     [&](const Track& t) { return t.submissionId == track.submissionId; });
        if (it == inFlight_.end()) continue;
        left.push_back(std::move(*it));
        inFlight_.erase(it);
    }
    return left;
}

void ScrobbleQueue::markSubmitted(const std::vector<Track>& tracks, WallTime now) {
    leaveFlight(tracks);
    recent_.insert(recent_.end(), tracks.begin(), tracks.end());
    prune(now);
}

void ScrobbleQueue::requeue(const std::vector<Track>& tracks) {
    const std::vector<Track> returning = leaveFlight(tracks);
    pending_.insert(pending_.begin(), returning.begin(), returning.end());
}

void ScrobbleQueue::requeueLast(const std::vector<Track>& tracks) {
    const std::vector<Track> returning = leaveFlight(tracks);
    pending_.insert(pending_.end(), returning.begin(), returning.end());
}

void ScrobbleQueue::remove(const std::set<std::string>& submissionIds) {
    const auto chosen = [&](const Track& t) { return submissionIds.contains(t.submissionId); };
    std::erase_if(pending_, chosen);
    std::erase_if(inFlight_, chosen);
}

void ScrobbleQueue::discardAll() {
    pending_.clear();
    inFlight_.clear();
}

std::vector<Track> ScrobbleQueue::toPersist() const {
    std::vector<Track> tracks = inFlight_;
    tracks.insert(tracks.end(), pending_.begin(), pending_.end());
    return tracks;
}

void ScrobbleQueue::prune(WallTime now) {
    const double cutoff = unixSeconds(now) - kDuplicateWindow;
    std::erase_if(recent_, [&](const Track& t) { return static_cast<double>(t.timestamp) < cutoff; });
}

// As double: a damaged file can hold any timestamp, and their difference could overflow.
static bool sameScrobble(const Track& a, const Track& b) {
    return a.artist == b.artist && a.title == b.title &&
           std::fabs(static_cast<double>(a.timestamp) - static_cast<double>(b.timestamp)) < kDuplicateTimestampTolerance;
}

bool ScrobbleQueue::isDuplicate(const Track& track, WallTime now) {
    if (track.artist.empty() || track.title.empty()) return false;

    prune(now);
    const auto same = [&](const Track& t) { return sameScrobble(t, track); };
    return std::any_of(recent_.begin(), recent_.end(), same) || std::any_of(pending_.begin(), pending_.end(), same);
}

void ScrobbleQueue::replacePending(std::vector<Track> tracks) {
    pending_ = std::move(tracks);
}

JL_COMPONENT_END
