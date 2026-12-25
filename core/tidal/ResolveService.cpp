//
//  ResolveService.cpp
//

#include "tidal/ResolveService.h"

#include "tidal/JoinedCalls.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include "tidal/TidalRelated.h"
#include "tidal/URLUtils.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)
namespace {

// Artist refs resolve to this many top tracks, as the browser's artist view.
constexpr std::int64_t kArtistTopTracks = 50;
// All TIDAL has for a track's radio.
constexpr std::int64_t kRadioTracks = 100;
// How long an album's tracks wait for its record, which names the album artist.
constexpr Millis kAlbumRecordGrace{2000};
// Search page size for query refs, as the browser's search.
constexpr std::int64_t kQueryPageSize = 50;

using TracksDone = Done<ListOf<Track>>;

void fail(const TracksDone &done, ErrorCode code, const char *message) { done(nullptr, Failure{code, message}); }

/// One resolve. The requests' answers keep it alive.
class Resolve : public std::enable_shared_from_this<Resolve> {
public:
    Resolve(ApiClient api, std::shared_ptr<Executor> executor, std::shared_ptr<Lane> timers, TrackSeeder seed,
            std::optional<AlbumArtistStore> albumArtists, std::vector<ResolveRef> refs, ResolveResultDone done)
        : api_(std::move(api)), timers_(std::move(timers)), seed_(std::move(seed)), albumArtists_(std::move(albumArtists)),
          refs_(std::move(refs)), outcomes_(refs_.size()),
          deliver_([executor = std::move(executor), done = std::move(done)](std::shared_ptr<const ResolveResult> result,
                                                                            std::optional<Failure> failure) {
              executor->postMain([done, result = std::move(result), failure = std::move(failure)] {
                  if (!isQuitting()) done(result, failure);
              });
          }),
          operation_(std::make_shared<OperationHandle>([deliver = deliver_] { deliver(nullptr, cancelledFailure()); })) {}

    std::shared_ptr<OperationHandle> start(bool hasSession) {
        if (!hasSession) {
            if (operation_->finish().first) deliver_(nullptr, Failure{ErrorCode::NotAuthenticated, "Not authenticated"});
            return operation_;
        }
        const auto answers = std::make_shared<JoinedCalls>([self = shared_from_this()] { self->finish(); });
        for (std::size_t i = 0; i < refs_.size() && !operation_->isCancelled(); ++i) {
            answers->add();
            fetch(refs_[i], [self = shared_from_this(), answers, i](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
                Outcome &outcome = self->outcomes_[i];
                outcome.failure = failure;
                if (tracks) outcome.tracks = *tracks;
                answers->answer();
            });
        }
        answers->answer();
        return operation_;
    }

private:
    /// Of one ref. Written once, read when all have answered.
    struct Outcome {
        ListOf<Track> tracks;
        std::optional<Failure> failure;
    };

    struct AlbumFetch {
        ListOf<Track> tracks;
        std::optional<Failure> failure;
        TimerToken grace;
    };

    /// Calls `done` exactly once. A track ref answers with no tracks: its
    /// location comes from the ref itself.
    void fetch(const ResolveRef &ref, TracksDone done) {
        const std::string &id = ref.id;
        if (id.empty()) return fail(done, ErrorCode::InvalidURL, "Empty TIDAL id");
        if ((ref.kind == ts_kind_album || ref.kind == ts_kind_artist) && isOfTrackId(id)) return fetchOfTrack(ref, std::move(done));
        switch (ref.kind) {
            case ts_kind_track: {
                if (!isNumericId(id)) return fail(done, ErrorCode::InvalidURL, "Not a TIDAL track id");
                const ListOf<Track> none;
                return done(&none, std::nullopt);
            }
            case ts_kind_album: return fetchAlbum(id, std::move(done));
            case ts_kind_playlist: operation_->addChild(api_.allPlaylistTracks(id, false, std::move(done))); return;
            case ts_kind_artist: operation_->addChild(api_.artistTopTracks(id, kArtistTopTracks, std::move(done))); return;
            case ts_kind_mix: return fetchRadio(id, std::move(done));
            case ts_kind_query: return fetchQuery(id, 0, std::make_shared<ListOf<Track>>(), std::move(done));
        }
        fail(done, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this kind");
    }

    /// The album's tracks and, for their ALBUM ARTIST, its record when the
    /// artist isn't known. The client notes the record before its completion
    /// runs, so the artist is there when the tracks are delivered. A record
    /// still missing kAlbumRecordGrace after the tracks came is given up: it
    /// must not cost the album.
    void fetchAlbum(const std::string &albumId, TracksDone done) {
        if (!albumArtists_ || albumArtists_->hasAnswer(albumId)) {
            operation_->addChild(api_.allAlbumTracks(albumId, false, std::move(done)));
            return;
        }
        // The record's answer drops the last hold on `fetched`, and its timer.
        const auto fetched = std::make_shared<AlbumFetch>();
        const auto both = std::make_shared<JoinedCalls>([fetched, done = std::move(done)] {
            done(fetched->failure ? nullptr : &fetched->tracks, fetched->failure);
        });
        both->add();
        const ApiClient::Handle record = api_.album(albumId, [albumId, both](const Album *, const std::optional<Failure> &failure) {
            if (failure) logDebug("Album " + albumId + " artist not fetched: " + failure->message);
            both->answer();
        });
        operation_->addChild(record);
        both->add();
        operation_->addChild(api_.allAlbumTracks(
            albumId, false,
            [record, both, fetched, timers = timers_](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
                fetched->failure = failure;
                if (tracks) fetched->tracks = *tracks;
                // Nothing when the record has answered; else it answers as cancelled.
                if (record && failure) record->cancel();
                if (record && !failure) fetched->grace = timers->after(kAlbumRecordGrace, [record] { record->cancel(); });
                both->answer();
            }));
        both->answer();
    }

    /// The album or artist of a track: the track's own record names it, then it
    /// expands as if the host had asked for that id.
    void fetchOfTrack(const ResolveRef &ref, TracksDone done) {
        const auto trackId = trackIdOfOfTrackId(ref.id);
        if (!trackId) return fail(done, ErrorCode::InvalidURL, "Not a TIDAL track id");
        operation_->addChild(api_.trackMetadata(*trackId, [self = shared_from_this(), kind = ref.kind, done = std::move(done)](
                                                              const Json *json, const std::optional<Failure> &failure) {
            if (failure) return done(nullptr, failure);
            if (self->operation_->isCancelled()) return done(nullptr, cancelledFailure());
            const auto track = readTrack(*json);
            const std::string related = track ? (kind == ts_kind_album ? track->albumId : track->artistId).value_or("") : "";
            if (!isNumericId(related)) return fail(done, ErrorCode::InvalidResponse, "The track names no album or artist");
            self->fetch({kind, related}, done);
        }));
    }

    /// A track's radio, the only mix there is. TIDAL answers 404 for a track
    /// that has none; an empty list means the same.
    void fetchRadio(const std::string &id, TracksDone done) {
        const auto trackId = trackIdOfRadioId(id);
        if (!trackId) return fail(done, ErrorCode::UnsupportedURLType, "TIDAL cannot resolve this mix");
        operation_->addChild(api_.trackRadio(*trackId, kRadioTracks, [done = std::move(done)](const ListOf<Track> *tracks,
                                                                                              const std::optional<Failure> &failure) {
            if (failure ? failure->code == ErrorCode::TrackNotFound : tracks->empty()) {
                return fail(done, ErrorCode::NoRadio, "No radio for this track");
            }
            done(tracks, failure);
        }));
    }

    /// Search pages until a short page or kResolveQueryMaxTracks. A cancel stops
    /// before the next page; the page in flight is cancelled with the operation.
    void fetchQuery(const std::string &text, std::int64_t offset, std::shared_ptr<ListOf<Track>> found, TracksDone done) {
        if (operation_->isCancelled()) return done(nullptr, cancelledFailure());
        const std::int64_t want = std::min(kQueryPageSize, kResolveQueryMaxTracks - std::ssize(*found));
        operation_->addChild(api_.searchTracks(
            text, want, offset,
            [=, self = shared_from_this(), done = std::move(done)](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
                if (failure) return done(nullptr, failure);
                found->insert(found->end(), tracks->begin(), tracks->end());
                if (std::ssize(*tracks) < want || std::ssize(*found) >= kResolveQueryMaxTracks) return done(found.get(), std::nullopt);
                self->fetchQuery(text, offset + std::ssize(*tracks), found, done);
            }));
    }

    /// Every ref has answered.
    void finish() {
        if (!operation_->finish().first) return;  // a cancel answered already
        ResolveResult result;
        ListOf<Track> fetched;
        std::optional<Failure> firstFailure;
        for (std::size_t i = 0; i < refs_.size(); ++i) {
            const Outcome &outcome = outcomes_[i];
            if (outcome.failure) {
                ++result.failedRefCount;
                if (!firstFailure) firstFailure = outcome.failure;
                continue;
            }
            if (refs_[i].kind == ts_kind_track) {
                result.locations.push_back(trackUrl(refs_[i].id));
                continue;
            }
            for (const Shared<Track> &track : outcome.tracks) {
                result.locations.push_back(trackUrl(track->id));
                result.tracksByLocation[result.locations.back()] = track;
                fetched.push_back(track);
            }
        }
        if (!fetched.empty() && seed_) seed_(fetched);
        const std::string failed = std::to_string(result.failedRefCount), total = std::to_string(refs_.size());
        logDebug("Resolve: " + total + " ref(s) -> " + std::to_string(result.locations.size()) + " track(s), " + failed + " failed");
        if (result.failedRefCount > 0) {
            result.message = failed + " of " + total + (refs_.size() == 1 ? " item" : " items") + " could not be resolved";
        }
        if (result.failedRefCount < refs_.size()) firstFailure.reset();
        deliver_(std::make_shared<const ResolveResult>(std::move(result)), std::move(firstFailure));
    }

    const ApiClient api_;
    const std::shared_ptr<Lane> timers_;
    const TrackSeeder seed_;
    const std::optional<AlbumArtistStore> albumArtists_;
    const std::vector<ResolveRef> refs_;
    std::vector<Outcome> outcomes_;
    /// The one way out: a hop to main that drops the answer during quit.
    const std::function<void(std::shared_ptr<const ResolveResult>, std::optional<Failure>)> deliver_;
    const std::shared_ptr<OperationHandle> operation_;
};

}

ResolveService::ResolveService(ApiClient api, std::shared_ptr<Executor> executor, SessionCheck hasSession, TrackSeeder seed,
                               std::optional<AlbumArtistStore> albumArtists)
    : api_(std::move(api)), executor_(std::move(executor)),
      timers_(executor_->makeLane("com.foobar2000.tidal.resolve", Priority::UserInitiated)), hasSession_(std::move(hasSession)),
      seed_(std::move(seed)), albumArtists_(std::move(albumArtists)) {}

std::shared_ptr<OperationHandle> ResolveService::resolve(std::vector<ResolveRef> refs, ResolveResultDone done) const {
    return std::make_shared<Resolve>(api_, executor_, timers_, seed_, albumArtists_, std::move(refs), std::move(done))
        ->start(hasSession_());
}

JL_COMPONENT_END
