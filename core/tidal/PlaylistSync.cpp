//
//  PlaylistSync.cpp
//

#include "tidal/PlaylistSync.h"

#include "tidal/JoinedCalls.h"
#include "tidal/LimitedCalls.h"
#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

/// Requests of one kind open at once. The API client has four slots for all.
constexpr std::size_t kMaxOpenRequests = 4;

static void logInfo(const std::string &message) { logInfo(message.c_str()); }
static void logError(const std::string &message) { logError(message.c_str()); }
static std::string inQuotes(std::string_view name) { return "\"" + std::string(name) + "\""; }

static Failure internalFailure(std::string message) { return {.code = ErrorCode::Internal, .message = std::move(message)}; }

static void logSkipped(const SyncReport &report) {
    for (const SyncChange &change : report.changes) {
        if (change.type != SyncChangeType::Skip) continue;
        logInfo("PlaylistSync: " + inQuotes(change.playlistName) + " skipped: " + std::string(skipDescription(change.skipReason)));
    }
}

/// The tracks of several playlists. A failure leaves its playlist out of the
/// plan: it must never look like an empty one.
struct PlaylistSync::TrackAnswers {
    std::mutex mutex;
    std::map<std::string, ListOf<Track>> tracks;
    TextSet failed;
    std::optional<Failure> firstFailure;
};

struct PlaylistSync::PullAnswers {
    ListOf<Playlist> playlists;
    FolderTree folders;
    ListOf<Track> favoriteTracks;
    ListOf<Album> favoriteAlbums;
    std::optional<Failure> playlistsFailure, foldersFailure, favoriteTracksFailure, favoriteAlbumsFailure;
    std::shared_ptr<TrackAnswers> tracks;
};

/// A Pull being applied.
struct PlaylistSync::PullRun {
    SyncReport report;
    std::map<std::string, ListOf<Track>> tracks;
    ApiClient::Finished done;
    /// Every import, so that the answer comes when the last one has landed. A
    /// preview taken before that would see half-filled playlists.
    std::optional<JoinedCalls> imports;
    std::atomic<int> failures{0};
};

PlaylistSync::PlaylistSync(PlaylistSyncDeps deps) : deps_(std::move(deps)), map_(loadSyncMap(deps_.mapFile)) {}

// MARK: - The map and the account

std::string PlaylistSync::userId() const {
    const auto session = deps_.api.session();
    return session ? session->userId.value_or("") : "";
}

void PlaylistSync::begin() {
    const std::string user = userId();
    const std::lock_guard lock(mutex_);
    previewUserId_ = user;
}

/// Why this sync must not go on. Asked again after every wait: the account can
/// change while TIDAL answers or the preview is open.
std::optional<Failure> PlaylistSync::refusal(bool push) {
    const std::string user = userId();
    const std::lock_guard lock(mutex_);
    if (auto reason = map_.refusal(user, push)) return internalFailure(*std::move(reason));
    if (user != previewUserId_) {
        return internalFailure("The TIDAL account changed during the sync; nothing was changed. Start it again.");
    }
    return std::nullopt;
}

template <class Change> void PlaylistSync::changeMap(Change change) {
    const std::lock_guard lock(mutex_);
    change(map_);
}

void PlaylistSync::save() {
    const std::lock_guard lock(mutex_);
    saveSyncMap(map_, deps_.mapFile);
}

/// Links the map's entries, and on a Pull what TIDAL has without an entry, to
/// the local playlists with their names. A change is saved at once: a playlist
/// renamed after a preview that had nothing to apply would lose its link
/// otherwise. Returns the map to plan with.
SyncMap PlaylistSync::link(const std::vector<LocalPlaylist> &playlists, const TextMap &wanted) {
    const std::lock_guard lock(mutex_);
    if (linkLocalPlaylists(playlists, wanted, map_)) {
        map_.takeUserId(previewUserId_);
        saveSyncMap(map_, deps_.mapFile);
    }
    return map_;
}

/// After a lost map: TIDAL's playlists are known again, so a Push may run.
void PlaylistSync::endNeedsPull() {
    const std::lock_guard lock(mutex_);
    if (!map_.needsPull) return;
    map_.needsPull = false;
    map_.takeUserId(previewUserId_);
    saveSyncMap(map_, deps_.mapFile);
}

/// The playlist that a change or an entry of the map means: the one with the
/// GUID or none, and only without a GUID the one with the name.
std::optional<std::size_t> PlaylistSync::find(const std::optional<std::string> &guid, std::string_view name) {
    return guid ? deps_.host->findGuid(*guid) : deps_.host->findName(name);
}

// MARK: - Pull, preview

void PlaylistSync::previewPull(Done<SyncReport> done) {
    logInfo("PlaylistSync: previewing pull from Tidal");
    begin();
    if (const auto refused = refusal(false)) return done(nullptr, refused);

    const auto answers = std::make_shared<PullAnswers>();
    const auto calls = std::make_shared<JoinedCalls>([self = shared_from_this(), answers, done] {
        // Without the whole list of playlists nothing can be planned, least of
        // all what to remove.
        if (answers->playlistsFailure) return done(nullptr, answers->playlistsFailure);
        // Local names have the folders in them: without the folders every
        // playlist in one would move out of it.
        if (answers->foldersFailure) return done(nullptr, answers->foldersFailure);
        self->readPlaylists(answers->playlists, [self, answers, done](std::shared_ptr<TrackAnswers> tracks) {
            answers->tracks = std::move(tracks);
            self->takeSnapshot(answers, done);
        });
    });

    calls->add();
    deps_.api.userPlaylists([answers, calls](const ListOf<Playlist> *playlists, const std::optional<Failure> &failure) {
        answers->playlistsFailure = failure;
        if (playlists) answers->playlists = *playlists;
        calls->answer();
    });
    calls->add();
    deps_.api.playlistFolderTree([answers, calls](const FolderTree *tree, const std::optional<Failure> &failure) {
        if (failure) logError("PlaylistSync: folder fetch failed: " + failure->message);
        answers->foldersFailure = failure;
        if (tree) answers->folders = *tree;
        calls->answer();
    });
    calls->add();
    deps_.api.allFavoriteTracks([answers, calls](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        answers->favoriteTracksFailure = failure;
        if (tracks) answers->favoriteTracks = *tracks;
        calls->answer();
    });
    calls->add();
    deps_.api.allFavoriteAlbums([answers, calls](const ListOf<Album> *albums, const std::optional<Failure> &failure) {
        answers->favoriteAlbumsFailure = failure;
        if (albums) answers->favoriteAlbums = *albums;
        calls->answer();
    });
    calls->answer();
}

void PlaylistSync::readPlaylists(ListOf<Playlist> playlists, std::function<void(std::shared_ptr<TrackAnswers>)> done) {
    const auto answers = std::make_shared<TrackAnswers>();
    const std::size_t count = playlists.size();
    makeLimitedCalls(
        count, kMaxOpenRequests,
        [self = shared_from_this(), answers, playlists = std::move(playlists)](std::size_t i, Task answered) {
            const std::string &uuid = playlists[i]->uuid;
            self->deps_.api.allPlaylistTracks(uuid, true, [answers, uuid, answered = std::move(answered)](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
                {
                    const std::lock_guard lock(answers->mutex);
                    if (tracks) {
                        answers->tracks[uuid] = *tracks;
                    } else {
                        answers->failed.insert(uuid);
                        if (!answers->firstFailure) answers->firstFailure = failure;
                    }
                }
                answered();
            });
        },
        [answers, done = std::move(done)] { done(answers); });
}

void PlaylistSync::takeSnapshot(std::shared_ptr<PullAnswers> answers, Done<SyncReport> done) {
    const std::size_t asked = answers->playlists.size() + 2;
    const std::size_t failed = answers->tracks->failed.size() + (answers->favoriteTracksFailure ? 1 : 0) + (answers->favoriteAlbumsFailure ? 1 : 0);
    if (failed == asked) {
        std::optional<Failure> failure = answers->tracks->firstFailure;
        if (!failure) failure = answers->favoriteTracksFailure;
        logError("PlaylistSync: preview aborted, all " + std::to_string(failed) + " fetches failed: " + failure->message);
        return done(nullptr, failure);
    }

    const auto snapshot = std::make_shared<PullSnapshot>();
    const TextMap paths = playlistFolderPaths(answers->folders.folders);
    for (const auto &playlist : answers->playlists) {
        const std::string *const path = lookUp(paths, playlist->uuid);
        snapshot->nameByUuid[playlist->uuid] = syncedName(playlist->title, path ? *path : "");
    }
    snapshot->playlists = std::move(answers->playlists);
    snapshot->tracksByUuid = std::move(answers->tracks->tracks);
    snapshot->failedUuids = std::move(answers->tracks->failed);
    snapshot->favoriteTracks = std::move(answers->favoriteTracks);
    snapshot->favoriteTracksFailed = answers->favoriteTracksFailure.has_value();
    snapshot->favoriteAlbums = std::move(answers->favoriteAlbums);
    snapshot->favoriteAlbumsFailed = answers->favoriteAlbumsFailure.has_value();

    deps_.executor->postMain([self = shared_from_this(), snapshot, done = std::move(done)] {
        if (const auto refused = self->refusal(false)) return done(nullptr, refused);
        PlaylistHost &host = *self->deps_.host;
        snapshot->localPlaylists = host.playlists();
        snapshot->entries = self->link(snapshot->localPlaylists, wantedNames(*snapshot)).entries();
        for (const std::size_t i : localPlaylistsToDiff(*snapshot)) {
            LocalPlaylist &playlist = snapshot->localPlaylists[i];
            readTracks(playlist, host.rows(playlist.index));
        }
        self->deps_.executor->post(Priority::Default, [self, snapshot, done] { self->plan(*snapshot, done); });
    });
}

void PlaylistSync::plan(const PullSnapshot &snapshot, const Done<SyncReport> &done) {
    const SyncReport report{pullChanges(snapshot), jl::tidal::unreadCount(snapshot)};
    if (isEveryPlaylistExplained(snapshot, report.changes)) endNeedsPull();
    {
        const std::lock_guard lock(mutex_);
        tracks_ = snapshot.tracksByUuid;
        if (!snapshot.favoriteTracksFailed) tracks_[std::string(kFavoriteTracksKey)] = snapshot.favoriteTracks;
    }
    if (report.unreadCount > 0) {
        logError("PlaylistSync: preview excluded " + std::to_string(report.unreadCount) +
                 " collection(s) whose fetch failed; they will not be modified or deleted");
    }
    logInfo("PlaylistSync: preview complete - " + report.summary());
    logSkipped(report);
    done(&report, std::nullopt);
}

// MARK: - Pull, apply

void PlaylistSync::applyPull(const SyncReport &report, ApiClient::Finished done) {
    logInfo("PlaylistSync: applying pull from Tidal");
    if (const auto refused = refusal(false)) return done(refused);

    const auto run = std::make_shared<PullRun>();
    run->report = report;
    run->done = std::move(done);
    {
        const std::lock_guard lock(mutex_);
        map_.takeUserId(previewUserId_);
        run->tracks = tracks_;
    }
    run->imports.emplace([self = shared_from_this(), weak = std::weak_ptr(run)] {
        // Not on the main thread, and after what the last import still does.
        if (const auto ended = weak.lock()) self->deps_.executor->post(Priority::Default, [self, ended] { self->endPull(ended); });
    });

    deps_.executor->postMain([self = shared_from_this(), run] {
        for (const SyncChange &change : run->report.changes) self->applyChange(change, run);
        self->fillFavoriteAlbums(run);
    });
}

void PlaylistSync::applyChange(const SyncChange &change, const std::shared_ptr<PullRun> &run) {
    PlaylistHost &host = *deps_.host;
    const auto record = [&](std::size_t index, const std::string &name) {
        if (!change.tidalUuid) return;
        const auto guid = host.guid(index);
        changeMap([&](SyncMap &map) { map.setName(name, guid, *change.tidalUuid); });
    };

    switch (change.type) {
        case SyncChangeType::Create: {
            const auto index = host.create(change.playlistName);
            if (!index) break;
            const auto tracks = run->tracks.find(change.tidalUuid.value_or(""));
            if (tracks != run->tracks.end()) import(*index, tracks->second, false, run);
            host.lock(*index);
            record(*index, change.playlistName);
            break;
        }
        case SyncChangeType::Update: {
            // Filled by fillFavoriteAlbums.
            if (change.tidalUuid && isFavoriteAlbumKey(*change.tidalUuid)) break;
            const auto index = find(change.playlistGuid, change.playlistName);
            if (!index) break;
            replaceTracks(*index, change.tidalUuid, run);
            // Found by name until now.
            bool isMapped = false;
            changeMap([&](const SyncMap &map) { isMapped = lookUp(map.entries().uuidToGuid, change.tidalUuid.value_or("")) != nullptr; });
            if (!isMapped) record(*index, host.name(*index));
            break;
        }
        case SyncChangeType::Delete: {
            const auto index = find(change.playlistGuid, change.playlistName);
            if (index && host.name(*index) != change.playlistName) {
                // The user's now. The next Pull unlinks it.
                logInfo(inQuotes(change.playlistName) + " was renamed since the preview; not removed");
                break;
            }
            // The entry goes only with the playlist: without it the next Push
            // would create the playlist again on TIDAL.
            if (index && !host.remove(*index)) {
                logError("Could not remove playlist " + inQuotes(change.playlistName) + "; keeping its mapping");
                break;
            }
            if (change.tidalUuid) changeMap([&](SyncMap &map) { map.remove(*change.tidalUuid); });
            break;
        }
        case SyncChangeType::Unlink:
            if (change.tidalUuid) changeMap([&](SyncMap &map) { map.unlink(*change.tidalUuid); });
            logInfo(inQuotes(change.playlistName) + " is gone from TIDAL; the playlist you renamed stays and is no longer synced");
            break;
        case SyncChangeType::Rename: move(change, run); break;
        case SyncChangeType::Skip:
        case SyncChangeType::Unchanged: break;
    }
}

/// Renames the playlist in place, so it keeps its tracks, order, position and
/// GUID. After a failure the entry stays as it was, and the next Pull plans the
/// move again.
void PlaylistSync::move(const SyncChange &change, const std::shared_ptr<PullRun> &run) {
    PlaylistHost &host = *deps_.host;
    const std::string oldName = change.previousName.value_or(""), &newName = change.playlistName;
    const auto fail = [&](const std::string &why) {
        logError("Move: " + why);
        ++run->failures;
    };

    const auto index = find(change.playlistGuid, oldName);
    if (!index) return fail(inQuotes(oldName) + " no longer exists; keeping its mapping");
    // The user's name wins.
    if (host.name(*index) != oldName) return fail(inQuotes(oldName) + " was renamed since the preview; left as it is");
    // Two playlists would have the name.
    if (host.findName(newName, index)) return fail(inQuotes(newName) + " already exists; " + inQuotes(oldName) + " left as it is");
    if (!host.rename(*index, newName)) return fail("could not rename " + inQuotes(oldName) + " to " + inQuotes(newName) + "; keeping its mapping");

    const bool hasOtherTracks = change.tracksAdded > 0 || change.tracksRemoved > 0;
    if (hasOtherTracks) replaceTracks(*index, change.tidalUuid, run);
    if (change.tidalUuid) {
        const auto guid = host.guid(*index);
        changeMap([&](SyncMap &map) { map.setName(newName, guid, *change.tidalUuid); });
    }
    logInfo("Move: " + inQuotes(oldName) + " -> " + inQuotes(newName) + (hasOtherTracks ? " (tracks re-synced)" : ""));
}

void PlaylistSync::replaceTracks(std::size_t index, const std::optional<std::string> &uuid, const std::shared_ptr<PullRun> &run) {
    const auto tracks = run->tracks.find(uuid.value_or(""));
    if (tracks == run->tracks.end() || tracks->second.empty()) {
        // Not planned: an empty list on TIDAL never empties a playlist.
        logError("Sync: no tracks for a planned update; playlist left as it is");
        ++run->failures;
        return;
    }
    import(index, tracks->second, true, run);
}

void PlaylistSync::import(std::size_t index, const ListOf<Track> &tracks, bool isReplacing, const std::shared_ptr<PullRun> &run) {
    if (tracks.empty()) return;
    deps_.seed(tracks);

    std::vector<std::string> ids;
    ids.reserve(tracks.size());
    for (const auto &track : tracks) ids.push_back(track->id);
    run->imports->add();
    deps_.host->import(index, ids, isReplacing ? std::optional(trackIdsByIsrc(tracks)) : std::nullopt, [run, hasLanded = false](bool succeeded) mutable {
        if (!succeeded) ++run->failures;
        if (!std::exchange(hasLanded, true)) run->imports->answer();
    });
}

/// The preview didn't read the albums' tracks.
void PlaylistSync::fillFavoriteAlbums(const std::shared_ptr<PullRun> &run) {
    std::vector<SyncChange> albums;
    for (const SyncChange &change : run->report.changes) {
        const bool isFilled = change.type == SyncChangeType::Create || change.type == SyncChangeType::Update;
        if (isFilled && change.tidalUuid && isFavoriteAlbumKey(*change.tidalUuid)) albums.push_back(change);
    }
    const auto end = [self = shared_from_this(), run] {
        self->save();
        run->imports->answer();
    };
    if (albums.empty()) return end();

    const auto calls = std::make_shared<JoinedCalls>([self = shared_from_this(), end] { self->deps_.executor->postMain(end); });
    for (const SyncChange &change : albums) {
        calls->add();
        deps_.api.allAlbumTracks(albumIdOfFavoriteAlbumKey(*change.tidalUuid), true,
                                 [self = shared_from_this(), run, change, calls](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
            if (!tracks) {
                logError("Could not fetch the tracks of " + inQuotes(change.playlistName) + ": " + failure->message);
                ++run->failures;
                return calls->answer();
            }
            self->deps_.executor->postMain([self, run, change, calls, tracks = *tracks] {
                PlaylistHost &host = *self->deps_.host;
                // The playlist that Create made: two albums can share a title.
                // Without a GUID on a host that has them, Create failed.
                std::optional<std::string> guid;
                self->changeMap([&](const SyncMap &map) {
                    if (const std::string *const mapped = lookUp(map.entries().uuidToGuid, *change.tidalUuid)) guid = *mapped;
                });
                const auto index = self->find(guid, change.playlistName);
                if (index && (guid || !host.guid(*index))) {
                    // Only while it is empty, so that no track comes twice.
                    if (host.rowCount(*index) == 0) self->import(*index, tracks, false, run);
                } else {
                    logError("No playlist for the tracks of " + inQuotes(change.playlistName));
                    ++run->failures;
                }
                calls->answer();
            });
        });
    }
    calls->answer();
}

void PlaylistSync::endPull(const std::shared_ptr<PullRun> &run) {
    if (const int failures = run->failures; failures > 0) {
        logError("PlaylistSync: pull finished with " + std::to_string(failures) + " failed import(s) or move(s)");
        return run->done(internalFailure(std::to_string(failures) + " playlist import(s) or move(s) failed"));
    }
    endNeedsPull();
    run->done(std::nullopt);
}

// MARK: - Push, preview

void PlaylistSync::previewPush(Done<SyncReport> done) {
    logInfo("PlaylistSync: previewing push to Tidal");
    begin();
    if (const auto refused = refusal(true)) return done(nullptr, refused);

    deps_.api.userPlaylists([self = shared_from_this(), done = std::move(done)](const ListOf<Playlist> *playlists, const std::optional<Failure> &failure) {
        if (!playlists) return done(nullptr, failure);
        self->deps_.executor->postMain([self, playlists = *playlists, done] {
            if (const auto refused = self->refusal(true)) return done(nullptr, refused);
            self->planPush(playlists, done);
        });
    });
}

void PlaylistSync::planPush(const ListOf<Playlist> &playlists, const Done<SyncReport> &done) {
    std::vector<LocalPlaylist> local = deps_.host->playlists();
    // Only a Pull knows the folders, so only it links by the wanted name.
    const SyncMap map = link(local, {});

    // What would be created is compared with the playlists on TIDAL that lead
    // nowhere here; only then are their tracks needed.
    const auto keyOf = [](const std::optional<std::string> &guid, const std::string &name) { return guid.value_or(name); };
    TextSet created;
    for (const SyncChange &change : pushChanges(local, map.entries(), map.keptGuids(), playlists, {})) {
        if (change.type == SyncChangeType::Create) created.insert(keyOf(change.playlistGuid, change.playlistName));
    }
    ListOf<Playlist> unlinked;
    if (!created.empty()) {
        for (LocalPlaylist &playlist : local) {
            if (created.contains(keyOf(playlist.guid, playlist.name))) readTracks(playlist, deps_.host->rows(playlist.index));
        }
        for (const std::size_t i : unlinkedPlaylists(playlists, local, map.entries())) unlinked.push_back(playlists[i]);
    }

    deps_.executor->post(Priority::Default, [self = shared_from_this(), local = std::move(local), map, playlists, unlinked = std::move(unlinked), done] {
        self->readPlaylists(unlinked, [local, map, playlists, done](const std::shared_ptr<TrackAnswers> &answers) {
            if (answers->firstFailure) {
                logError("PlaylistSync: " + std::to_string(answers->failed.size()) + " playlist(s) on TIDAL could not be compared: " + answers->firstFailure->message);
            }
            std::vector<ListOf<Track>> tracks;
            for (const auto &[uuid, list] : answers->tracks) tracks.push_back(list);
            const SyncReport report{pushChanges(local, map.entries(), map.keptGuids(), playlists, tracks), static_cast<std::int64_t>(answers->failed.size())};
            logInfo("PlaylistSync: push preview - " + report.summary());
            logSkipped(report);
            done(&report, std::nullopt);
        });
    });
}

// MARK: - Push, apply

void PlaylistSync::applyPush(const SyncReport &report, ApiClient::Finished done) {
    logInfo("PlaylistSync: applying push to Tidal");
    if (const auto refused = refusal(true)) return done(refused);
    changeMap([&](SyncMap &map) { map.takeUserId(previewUserId_); });

    struct Run {
        std::mutex mutex;
        std::optional<Failure> firstFailure;
    };
    const auto run = std::make_shared<Run>();
    const auto calls = std::make_shared<JoinedCalls>([self = shared_from_this(), run, done = std::move(done)] {
        self->deps_.executor->postMain([self, run, done] {
            if (run->firstFailure) {
                logError("PlaylistSync: push failed: " + run->firstFailure->message);
                return done(run->firstFailure);
            }
            self->save();
            logInfo("PlaylistSync: push complete");
            done(std::nullopt);
        });
    });
    const auto finished = [run, calls](const std::optional<Failure> &failure) {
        {
            const std::lock_guard lock(run->mutex);
            if (failure && !run->firstFailure) run->firstFailure = failure;
        }
        calls->answer();
    };
    for (const SyncChange &change : report.changes) {
        if (change.type == SyncChangeType::Create) {
            calls->add();
            createOnTidal(change, finished);
        } else if (change.type == SyncChangeType::Update && change.tidalUuid) {
            calls->add();
            addOnTidal(change, finished);
        }
    }
    calls->answer();
}

void PlaylistSync::createOnTidal(const SyncChange &change, ApiClient::Finished done) {
    const std::string title = titleOfSyncedName(change.playlistName).value_or("");
    deps_.api.createPlaylist(title, "", [self = shared_from_this(), change, done = std::move(done)](const Playlist *playlist, const std::optional<Failure> &failure) {
        if (!playlist) return done(failure);
        const std::string uuid = playlist->uuid;
        // At once, whatever becomes of the rest: without the entry the next Push
        // would create the playlist again.
        self->changeMap([&](SyncMap &map) { map.setName(change.playlistName, change.playlistGuid, uuid); });
        self->save();

        self->resolveTracks(change, [self, change, uuid, done](const std::vector<std::string> &trackIds) {
            if (trackIds.empty()) return done(std::nullopt);
            self->deps_.api.playlistETag(uuid, [self, change, uuid, trackIds, done](const std::string *etag, const std::optional<Failure> &failure) {
                if (!etag) {
                    logError("Push: created " + inQuotes(change.playlistName) + " but could not read its ETag: " + failure->message);
                    return done(failure);
                }
                self->deps_.api.addTracks(trackIds, uuid, *etag, done);
            });
        });
    });
}

void PlaylistSync::addOnTidal(const SyncChange &change, ApiClient::Finished done) {
    const std::string uuid = *change.tidalUuid;
    deps_.api.allPlaylistTracks(uuid, true, [self = shared_from_this(), change, uuid, done = std::move(done)](const ListOf<Track> *tracks, const std::optional<Failure> &failure) {
        if (!tracks) return done(failure);
        self->resolveTracks(change, [self, uuid, tracks = *tracks, done](const std::vector<std::string> &localIds) {
            const std::vector<std::string> added = trackIdsToAdd(localIds, tracks);
            if (added.empty()) return done(std::nullopt);
            self->deps_.api.playlistETag(uuid, [self, uuid, added, done](const std::string *etag, const std::optional<Failure> &failure) {
                if (!etag) return done(failure);
                self->deps_.api.addTracks(added, uuid, *etag, done);
            });
        });
    });
}

/// The TIDAL tracks of the change's playlist, a file by its tag or its ISRC. One
/// that TIDAL doesn't have is left out. Nothing when the playlist is gone.
void PlaylistSync::resolveTracks(const SyncChange &change, std::function<void(const std::vector<std::string> &trackIds)> done) {
    deps_.executor->postMain([self = shared_from_this(), change, done = std::move(done)] {
        const auto index = self->find(change.playlistGuid, change.playlistName);
        if (!index) return done({});
        const auto rows = std::make_shared<PushedRows>(readForPush(self->deps_.host->rows(*index)));
        if (rows->lookups.empty()) return done(rows->found());

        self->deps_.executor->post(Priority::Default, [self, rows, done] {
            const auto mutex = std::make_shared<std::mutex>();
            makeLimitedCalls(
                rows->lookups.size(), kMaxOpenRequests,
                [self, rows, mutex](std::size_t i, Task answered) {
                    const std::string &isrc = rows->lookups[i].first;
                    self->deps_.api.tracksByIsrc(isrc, [rows, mutex, i, answered = std::move(answered)](const ListOf<Track> *tracks, const std::optional<Failure> &) {
                        const auto &[isrc, positions] = rows->lookups[i];
                        if (tracks && !tracks->empty()) {
                            const std::string &trackId = tracks->front()->id;
                            {
                                const std::lock_guard lock(*mutex);
                                for (const std::size_t row : positions) rows->trackIds[row] = trackId;
                            }
                            logDebug("PlaylistSync: ISRC " + isrc + " resolved to track " + trackId);
                        } else {
                            logDebug("PlaylistSync: ISRC " + isrc + " not found on TIDAL");
                        }
                        answered();
                    });
                },
                [rows, done] {
                    const std::vector<std::string> found = rows->found();
                    logInfo("PlaylistSync: resolved " + std::to_string(found.size()) + "/" + std::to_string(rows->trackIds.size()) + " tracks (including " +
                            std::to_string(rows->lookups.size()) + " unique ISRC lookups)");
                    done(found);
                });
        });
    });
}

JL_COMPONENT_END
