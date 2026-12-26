//
//  AlbumTrackStore.cpp
//

#include "tidal/AlbumTrackStore.h"

#include "common/Collections.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <condition_variable>

JL_COMPONENT_BEGIN(tidal)

// Lists are small (an album is ~100 bytes a track); this only bounds a long
// session of browsing.
static constexpr std::size_t kMaxAlbums = 300;

struct AlbumTrackStore::State : std::enable_shared_from_this<State> {
    struct Fetch {
        bool hasEnded = false;
    };

    State(ApiClient a, TrackSeeder s) : api(std::move(a)), seed(std::move(s)) {}

    const ApiClient api;
    const TrackSeeder seed;
    std::mutex mutex;
    std::condition_variable ended;
    BoundedCache<std::string, TrackList> tracks{kMaxAlbums, 0};
    std::map<std::string, std::shared_ptr<Fetch>> inFlight;

    /// The fetch to wait for; null when the album is already known (or has no
    /// id).
    std::shared_ptr<Fetch> fetchIfNeeded(const std::string &albumId) {
        if (albumId.empty()) return nullptr;
        const auto fetch = std::make_shared<Fetch>();
        {
            const std::lock_guard lock(mutex);
            if (tracks.get(albumId)) return nullptr;
            const auto [running, isNew] = inFlight.emplace(albumId, fetch);
            if (!isNew) return running->second;
        }
        api.allAlbumTracks(albumId, false, [self = shared_from_this(), albumId, fetch](const ListOf<Track> *list,
                                                                                       const std::optional<Failure> &failure) {
            if (failure) {
                logDebug("Album " + albumId + " track list not fetched: " + failure->message);
            } else {
                // Saves the info reader a request per track once they are dropped.
                self->seed(*list);
            }
            {
                const std::lock_guard lock(self->mutex);
                if (!failure) self->tracks.put(albumId, std::make_shared<const ListOf<Track>>(*list));
                self->inFlight.erase(albumId);
                fetch->hasEnded = true;
            }
            self->ended.notify_all();
        });
        return fetch;
    }
};

AlbumTrackStore::AlbumTrackStore(ApiClient api, TrackSeeder seed)
    : state_(std::make_shared<State>(std::move(api), std::move(seed))) {}

void AlbumTrackStore::setTracks(const std::string &albumId, ListOf<Track> tracks) const {
    if (albumId.empty()) return;
    const auto list = std::make_shared<const ListOf<Track>>(std::move(tracks));
    const std::lock_guard lock(state_->mutex);
    state_->tracks.put(albumId, list);
}

void AlbumTrackStore::prefetch(const std::string &albumId) const { state_->fetchIfNeeded(albumId); }

TrackList AlbumTrackStore::cachedTracks(const std::string &albumId) const {
    const std::lock_guard lock(state_->mutex);
    const TrackList *tracks = state_->tracks.get(albumId);
    return tracks ? *tracks : nullptr;
}

std::map<std::string, TrackList> AlbumTrackStore::waitForAlbums(std::span<const std::string> albumIds, Millis limit) const {
    std::vector<std::shared_ptr<State::Fetch>> pending;
    for (const std::string &albumId : albumIds) {
        if (auto fetch = state_->fetchIfNeeded(albumId)) pending.push_back(std::move(fetch));
    }
    std::map<std::string, TrackList> found;
    std::unique_lock lock(state_->mutex);
    state_->ended.wait_for(lock, limit, [&] { return std::ranges::all_of(pending, [](const auto &fetch) { return fetch->hasEnded; }); });
    for (const std::string &albumId : albumIds) {
        if (const TrackList *tracks = state_->tracks.get(albumId)) found[albumId] = *tracks;
    }
    return found;
}

JL_COMPONENT_END
