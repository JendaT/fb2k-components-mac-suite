//
//  AlbumArtistStore.cpp
//

#include "tidal/AlbumArtistStore.h"

#include "common/Collections.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include <deque>

JL_COMPONENT_BEGIN(tidal)

// Two short strings an album; this only bounds a long session.
static constexpr std::size_t kMaxAlbumArtists = 2000;

static OptionalText unlessEmpty(const std::string &artist) { return artist.empty() ? std::nullopt : OptionalText(artist); }

struct AlbumArtistStore::State : std::enable_shared_from_this<State> {
    explicit State(ApiClient a) : api(std::move(a)) {}

    const ApiClient api;
    std::mutex mutex;
    BoundedCache<std::string, std::string> artists{kMaxAlbumArtists, 0};  // "": the album has none
    std::map<std::string, std::vector<AlbumArtistDone>> waiting;
    std::deque<std::string> queue;  // albums still to ask for, oldest first
    bool isAsking = false;

    void note(const ListOf<Album> &albums) {
        const std::lock_guard lock(mutex);
        for (const Shared<Album> &album : albums) {
            if (!album->artist.value_or("").empty()) artists.put(album->id, *album->artist);
        }
    }

    void askForNext() {
        for (;;) {
            std::string albumId;
            {
                const std::lock_guard lock(mutex);
                if (isAsking || queue.empty()) return;
                isAsking = true;
                albumId = std::move(queue.front());
                queue.pop_front();
            }
            if (!isQuitting()) {
                api.album(albumId, [self = shared_from_this(), albumId](const Album *album, const std::optional<Failure> &failure) {
                    if (failure) logDebug("Album " + albumId + " artist not fetched: " + failure->message);
                    OptionalText artist;
                    if (album) artist = album->artist.value_or("");
                    else if (failure && failure->code == ErrorCode::TrackNotFound) artist = "";
                    self->end(albumId, artist);
                    self->askForNext();
                });
                return;
            }
            end(albumId, std::nullopt);
        }
    }

    /// `artist` is remembered unless missing; "" doesn't replace an artist
    /// noted meanwhile.
    void end(const std::string &albumId, const OptionalText &artist) {
        std::vector<AlbumArtistDone> answered;
        {
            const std::lock_guard lock(mutex);
            if (artist && (!artist->empty() || !artists.peek(albumId))) artists.put(albumId, *artist);
            if (const auto it = waiting.find(albumId); it != waiting.end()) {
                answered = std::move(it->second);
                waiting.erase(it);
            }
            isAsking = false;
        }
        const OptionalText named = unlessEmpty(artist.value_or(""));
        for (const AlbumArtistDone &done : answered) done(named);
    }
};

AlbumArtistStore::AlbumArtistStore(ApiClient api) : state_(std::make_shared<State>(std::move(api))) {}

OptionalText AlbumArtistStore::cachedArtist(const std::string &albumId) const {
    const std::lock_guard lock(state_->mutex);
    const std::string *artist = state_->artists.get(albumId);
    return artist ? unlessEmpty(*artist) : std::nullopt;
}

bool AlbumArtistStore::hasAnswer(const std::string &albumId) const {
    const std::lock_guard lock(state_->mutex);
    return state_->artists.get(albumId) != nullptr;
}

void AlbumArtistStore::noteAlbums(const ListOf<Album> &albums) const { state_->note(albums); }

AlbumNoter AlbumArtistStore::noter() const {
    return [state = std::weak_ptr(state_)](const ListOf<Album> &albums) {
        if (const auto alive = state.lock()) alive->note(albums);
    };
}

void AlbumArtistStore::lookUpArtist(const std::string &albumId, AlbumArtistDone done) const {
    if (albumId.empty()) return done(std::nullopt);
    OptionalText known;
    {
        const std::lock_guard lock(state_->mutex);
        if (const std::string *artist = state_->artists.get(albumId)) {
            known = *artist;
        } else {
            std::vector<AlbumArtistDone> &waiting = state_->waiting[albumId];
            if (waiting.empty()) state_->queue.push_back(albumId);
            waiting.push_back(std::move(done));
        }
    }
    if (known) return done(unlessEmpty(*known));
    state_->askForNext();
}

JL_COMPONENT_END
