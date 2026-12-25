//
//  PlaylistSync.h
//
//  Playlist sync between TIDAL and the host. A Pull makes the local "TIDAL »"
//  playlists what they are on TIDAL; a Push creates playlists there and adds
//  tracks. Both are previewed first, and what is applied is that preview.
//
//  Neither side ever loses anything to an answer that is missing: a fetch that
//  failed is never an empty collection.
//

#pragma once

#include "tidal/ApiClient.h"
#include "tidal/PlaylistHost.h"
#include "tidal/SearchService.h"
#include "tidal/SyncMapStore.h"
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

struct PlaylistSyncDeps {
    ApiClient api;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<PlaylistHost> host;
    SyncMapFile mapFile;
    /// The host reads the info of each imported track. Without this that would
    /// be a request per track, for what the sync has in hand.
    TrackSeeder seed;
};

/// One sync at a time, see SyncRunner. Calls on the main thread; answers on any
/// thread, some before the call returns.
class PlaylistSync : public std::enable_shared_from_this<PlaylistSync> {
public:
    /// Reads the sync map.
    explicit PlaylistSync(PlaylistSyncDeps deps);

    void previewPull(Done<SyncReport> done);
    /// `report` is the last preview's. Answers when every import has landed.
    void applyPull(const SyncReport &report, ApiClient::Finished done);

    void previewPush(Done<SyncReport> done);
    void applyPush(const SyncReport &report, ApiClient::Finished done);

private:
    struct PullAnswers;
    struct TrackAnswers;
    struct PullRun;
    using Self = std::shared_ptr<PlaylistSync>;

    // The map and the account
    void begin();
    std::string userId() const;
    std::optional<Failure> refusal(bool push);
    SyncMap link(const std::vector<LocalPlaylist> &playlists, const TextMap &wanted);
    void endNeedsPull();
    template <class Change> void changeMap(Change change);
    void save();

    // Pull
    void readPlaylists(ListOf<Playlist> playlists, std::function<void(std::shared_ptr<TrackAnswers>)> done);
    void takeSnapshot(std::shared_ptr<PullAnswers> answers, Done<SyncReport> done);
    void plan(const PullSnapshot &snapshot, const Done<SyncReport> &done);
    void applyChange(const SyncChange &change, const std::shared_ptr<PullRun> &run);
    void move(const SyncChange &change, const std::shared_ptr<PullRun> &run);
    void replaceTracks(std::size_t index, const std::optional<std::string> &uuid, const std::shared_ptr<PullRun> &run);
    void import(std::size_t index, const ListOf<Track> &tracks, bool isReplacing, const std::shared_ptr<PullRun> &run);
    void fillFavoriteAlbums(const std::shared_ptr<PullRun> &run);
    void endPull(const std::shared_ptr<PullRun> &run);

    // Push
    void planPush(const ListOf<Playlist> &playlists, const Done<SyncReport> &done);
    void createOnTidal(const SyncChange &change, ApiClient::Finished done);
    void addOnTidal(const SyncChange &change, ApiClient::Finished done);
    void resolveTracks(const SyncChange &change, std::function<void(const std::vector<std::string> &trackIds)> done);

    std::optional<std::size_t> find(const std::optional<std::string> &guid, std::string_view name);

    const PlaylistSyncDeps deps_;

    std::mutex mutex_;  // of all below
    SyncMap map_;
    /// The account of the last preview; its apply must have the same.
    std::string previewUserId_;
    /// What the last preview read, for its apply: never a playlist whose fetch
    /// failed.
    std::map<std::string, ListOf<Track>> tracks_;
};

JL_COMPONENT_END
