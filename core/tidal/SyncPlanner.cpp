//
//  SyncPlanner.cpp
//

#include "tidal/SyncPlanner.h"

#include "tidal/CharacterSets.h"
#include "tidal/TextRules.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)
namespace {

/// How often each text was added.
class Counts {
public:
    void add(const std::string &text) { ++counts_[text]; }
    std::size_t of(std::string_view text) const {
        const auto found = counts_.find(text);
        return found == counts_.end() ? 0 : found->second;
    }

private:
    std::map<std::string, std::size_t, std::less<>> counts_;
};

/// The local playlists as the sync map sees them: which one belongs to which
/// entry, and which ones are free to be found by name.
class Lookup {
public:
    Lookup(const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries) : names(entries.names()) {
        for (const LocalPlaylist &playlist : localPlaylists) {
            localNames_.add(playlist.name);
            if (playlist.guid) playlistByGuid_[*playlist.guid] = &playlist;
        }
        // A host without playlist GUIDs can't resolve the ones in the map:
        // every entry goes by name there, instead of looking deleted.
        if (!playlistByGuid_.empty()) guidByUuid_ = entries.uuidToGuid;
        for (const auto &[uuid, guid] : guidByUuid_) uuidByGuid_[guid] = uuid;
        for (const LocalPlaylist &playlist : localPlaylists) {
            if (!ownerOf(playlist)) freeByName_.try_emplace(playlist.name, &playlist);
        }
    }

    /// UUID -> name sync gave, for every entry.
    const TextMap names;

    const std::string *nameOf(std::string_view uuid) const { return lookUp(names, uuid); }

    /// True: the entry is the playlist with its GUID or none, never one by name.
    bool hasGuid(std::string_view uuid) const { return guidByUuid_.contains(uuid); }

    const LocalPlaylist *own(std::string_view uuid) const {
        const std::string *guid = lookUp(guidByUuid_, uuid);
        return guid ? find(playlistByGuid_, *guid) : nullptr;
    }

    const std::string *ownerOf(const LocalPlaylist &playlist) const {
        return playlist.guid ? lookUp(uuidByGuid_, *playlist.guid) : nullptr;
    }

    /// The first playlist with that name that no entry owns by GUID.
    const LocalPlaylist *freeNamed(std::string_view name) const { return find(freeByName_, name); }

    /// Every playlist with that name, owned or not.
    std::size_t countNamed(std::string_view name) const { return localNames_.of(name); }

    /// The entry's own playlist has another name than sync gave it.
    bool isRenamedByUser(std::string_view uuid) const {
        const LocalPlaylist *playlist = own(uuid);
        const std::string *given = nameOf(uuid);
        return playlist && !(given && playlist->name == *given);
    }

private:
    using Playlists = std::map<std::string, const LocalPlaylist *, std::less<>>;
    static const LocalPlaylist *find(const Playlists &playlists, std::string_view key) {
        const auto found = playlists.find(key);
        return found == playlists.end() ? nullptr : found->second;
    }

    TextMap guidByUuid_, uuidByGuid_;
    Playlists playlistByGuid_, freeByName_;
    Counts localNames_;
};

Lookup lookupOf(const PullSnapshot &s) { return Lookup(s.localPlaylists, s.entries); }

std::string albumPrefix() { return favoriteAlbumName(""); }

bool isFavoritesKey(std::string_view uuid) { return uuid == kFavoriteTracksKey || isFavoriteAlbumKey(uuid); }

TextSet idsOf(const ListOf<Track> &tracks) {
    TextSet ids;
    for (const auto &track : tracks) ids.insert(track->id);
    return ids;
}

std::int64_t countMissing(const TextSet &wanted, const TextSet &present) {
    return std::ranges::count_if(wanted, [&](const std::string &id) { return !present.contains(id); });
}

struct ComparedTracks {
    TextSet ids;
    std::int64_t otherRows = 0;
};

/// The playlist's track IDs, with each of its own files that has the ISRC of
/// one of `tracks` as that track. otherRows: the rows that are neither.
ComparedTracks tracksComparedWith(const ListOf<Track> &tracks, const LocalPlaylist &playlist) {
    ComparedTracks result{playlist.trackIds.value_or(TextSet()), playlist.otherRowCount};
    if (playlist.otherRowIsrcs.empty()) return result;
    const TextMap byIsrc = trackIdsByIsrc(tracks);
    for (const std::string &isrc : playlist.otherRowIsrcs) {
        const std::string *id = lookUp(byIsrc, isrc);
        if (!id) continue;
        result.ids.insert(*id);
        --result.otherRows;
    }
    return result;
}

/// Whether both have the same tracks, and any at all.
bool hasTracks(const LocalPlaylist &playlist, const ListOf<Track> &tracks) {
    if (!playlist.trackIds || tracks.empty()) return false;
    return tracksComparedWith(tracks, playlist).ids == idsOf(tracks);
}

/// Update for an album whose playlist is still empty because its tracks could
/// not be fetched when it was created; missing when it has rows or needs none.
std::optional<SyncChange> refillChange(const Album &album, const LocalPlaylist &playlist) {
    if (playlist.itemCount > 0 || album.numberOfTracks <= 0) return std::nullopt;
    return SyncChange{.type = SyncChangeType::Update,
                      .playlistName = playlist.name,
                      .tracksAdded = album.numberOfTracks,
                      .tidalUuid = favoriteAlbumKey(album.id)};
}

/// Local playlists that neither an entry nor a playlist on TIDAL leads to. One
/// of them may be a synced playlist that was renamed before it had a GUID here.
std::vector<const LocalPlaylist *> unlinkedLocals(const PullSnapshot &s, const Lookup &lookup) {
    TextSet names;
    for (const auto &[uuid, name] : lookup.names) names.insert(name);
    for (const auto &[uuid, name] : wantedNames(s)) names.insert(name);
    std::vector<const LocalPlaylist *> unlinked;
    for (const LocalPlaylist &playlist : s.localPlaylists) {
        if (!lookup.ownerOf(playlist) && !names.contains(playlist.name)) unlinked.push_back(&playlist);
    }
    return unlinked;
}

const LocalPlaylist *favoriteTracksPlaylist(const Lookup &lookup) {
    return lookup.hasGuid(kFavoriteTracksKey) ? lookup.own(kFavoriteTracksKey) : lookup.freeNamed(favoriteTracksName());
}

/// Update or Unchanged for a local playlist that exists, or a Rename to
/// `newName` when that is set. Skip when TIDAL's list is empty and the local
/// one isn't: a Push that failed halfway leaves such a playlist on TIDAL.
SyncChange pullChangeForLocal(const LocalPlaylist &playlist, const std::optional<std::string> &newName,
                              std::string_view uuid, const ListOf<Track> &tidalTracks) {
    SyncChange change;
    if (tidalTracks.empty() && playlist.itemCount > 0) {
        change = SyncChange::skip(SyncSkipReason::EmptyOnTidal, playlist.name, std::string(uuid));
    } else {
        const ComparedTracks local = tracksComparedWith(tidalTracks, playlist);
        change = pullChange(playlist.name, uuid, tidalTracks, &local.ids);
        if (change.type == SyncChangeType::Update && local.otherRows > 0) change.tracksRemoved += local.otherRows;
        // Identical tracks make a pure rename.
        if (newName) {
            change = SyncChange::rename(playlist.name, *newName, change.tracksAdded, change.tracksRemoved, std::string(uuid));
        }
    }
    change.playlistGuid = playlist.guid;
    return change;
}

SyncChange unclearChange(std::string_view name, std::string_view uuid) {
    return SyncChange::skip(SyncSkipReason::UnclearName, std::string(name), std::string(uuid));
}

/// Create for a playlist that has none here, or Skip when an unlinked local
/// playlist has its tracks.
SyncChange pullCreate(std::string_view name, std::string_view uuid, const ListOf<Track> &tidalTracks,
                      const std::vector<const LocalPlaylist *> &unlinked) {
    if (std::ranges::any_of(unlinked, [&](const LocalPlaylist *playlist) { return hasTracks(*playlist, tidalTracks); })) {
        return SyncChange::skip(SyncSkipReason::SameTracks, std::string(name), std::string(uuid));
    }
    return pullChange(name, uuid, tidalTracks, nullptr);
}

/// The name an entry's own playlist (found by GUID) is renamed to, or nothing
/// to keep the one it has.
std::optional<std::string> newNameOf(std::string_view uuid, const std::string &target, const Lookup &lookup,
                                     const Counts &targetClaims) {
    const LocalPlaylist *own = lookup.own(uuid);
    if (!own || lookup.isRenamedByUser(uuid) || own->name == target) return std::nullopt;
    if (lookup.countNamed(target) > 0 || targetClaims.of(target) != 1) return std::nullopt;
    return target;
}

/// The plan of one pull, built in the order of the preview.
class PullPlan {
public:
    explicit PullPlan(const PullSnapshot &snapshot)
        : s_(snapshot), lookup_(lookupOf(snapshot)), unlinked_(unlinkedLocals(snapshot, lookup_)) {
        claimNames();
        countUsers();
    }

    std::vector<SyncChange> changes() && {
        for (const auto &playlist : s_.playlists) planPlaylist(*playlist);
        planFavoriteTracks();
        if (!s_.favoriteAlbumsFailed) {
            for (const auto &album : s_.favoriteAlbums) planFavoriteAlbum(*album);
        }
        planGone();
        return std::move(changes_);
    }

private:
    // Who wants which local name in this pull. Failed playlists count too:
    // their claim is unknown, not absent, so both their mapped and their
    // legacy name count as claimed. An entry with a GUID never takes over
    // another playlist by name, so it has no candidate.
    void claimNames() {
        for (const auto &playlist : s_.playlists) {
            const std::string &uuid = playlist->uuid;
            remoteKeys_.insert(uuid);
            const std::string *target = lookUp(s_.nameByUuid, uuid);
            if (!target) continue;
            if (lookup_.hasGuid(uuid)) {
                if (!lookup_.isRenamedByUser(uuid)) targetClaims_.add(*target);
                continue;
            }
            targetClaims_.add(*target);
            TextSet claimed;
            if (const auto candidate = moveCandidate(*target, playlist->title, lookup_.nameOf(uuid))) {
                candidateByUuid_[uuid] = *candidate;
                claimed.insert(*candidate);
            }
            if (s_.failedUuids.contains(uuid)) {
                const std::string legacy = syncedName(playlist->title);
                if (legacy != *target) claimed.insert(legacy);
            }
            for (const std::string &name : claimed) candidateClaims_.add(name);
        }
        if (s_.favoriteAlbumsFailed) return;
        for (const auto &album : s_.favoriteAlbums) {
            const std::string key = favoriteAlbumKey(album->id);
            remoteKeys_.insert(key);
            if (!lookup_.isRenamedByUser(key)) targetClaims_.add(favoriteAlbumName(album->title));
        }
    }

    // What TIDAL has and goes by name here, per target and per entry name.
    void countUsers() {
        for (const auto &[uuid, name] : wantedNames(s_)) {
            if (lookup_.hasGuid(uuid)) continue;
            wantedUsers_.add(name);
            if (const std::string *mapped = lookup_.nameOf(uuid)) mappedUsers_.add(*mapped);
        }
    }

    bool isUnclear(std::string_view name) const {
        return lookup_.countNamed(name) > 1 || wantedUsers_.of(name) > 1 || mappedUsers_.of(name) > 1;
    }

    void planPlaylist(const Playlist &playlist) {
        const std::string &uuid = playlist.uuid;
        const std::string *target = lookUp(s_.nameByUuid, uuid);
        if (!target) return;
        const std::string *mapped = lookup_.nameOf(uuid);

        if (s_.failedUuids.contains(uuid)) {
            // Unknown remote state: protect every name this playlist may
            // still have locally, so a flat-named playlist is never deleted
            // because its folder move could not be verified.
            usedNames_.insert(*target);
            if (mapped) usedNames_.insert(*mapped);
            usedNames_.insert(syncedName(playlist.title));
            return;
        }

        const auto fetched = s_.tracksByUuid.find(uuid);
        const ListOf<Track> tracks = fetched == s_.tracksByUuid.end() ? ListOf<Track>() : fetched->second;

        const LocalPlaylist *local = nullptr;
        std::optional<std::string> newName;
        if (lookup_.hasGuid(uuid)) {
            local = lookup_.own(uuid);
            newName = newNameOf(uuid, *target, lookup_, targetClaims_);
        } else {
            local = lookup_.freeNamed(*target);
            if (local && isUnclear(*target)) return add(unclearChange(*target, uuid));
            if (!local && mapped && lookup_.freeNamed(*mapped) && lookup_.countNamed(*mapped) > 1) {
                return add(unclearChange(*mapped, uuid));
            }
            if (const LocalPlaylist *old = playlistToMove(uuid, *target, mapped, tracks)) {
                local = old;
                newName = *target;
                consumedNames_.insert(old->name);
            }
        }
        add(local ? pullChangeForLocal(*local, newName, uuid, tracks) : pullCreate(*target, uuid, tracks, unlinked_));
    }

    /// The playlist that a Rename to `target` takes over.
    const LocalPlaylist *playlistToMove(const std::string &uuid, const std::string &target, const std::string *mapped,
                                        const ListOf<Track> &tracks) const {
        const std::string *candidate = lookUp(candidateByUuid_, uuid);
        if (!candidate || lookup_.countNamed(target) != 0) return nullptr;
        const LocalPlaylist *old = lookup_.freeNamed(*candidate);
        const std::string *owner = lookUp(s_.entries.nameToUuid, *candidate);
        const bool canMove = old && lookup_.countNamed(*candidate) == 1
            // Only the flat name leads there: it may be the user's own.
            && ((mapped && *candidate == *mapped) || hasTracks(*old, tracks))
            && (!owner || *owner == uuid)
            && candidateClaims_.of(*candidate) == 1
            && targetClaims_.of(*candidate) == 0
            && targetClaims_.of(target) == 1
            && !isFavoritesName(*candidate)
            && !consumedNames_.contains(*candidate);
        return canMove ? old : nullptr;
    }

    // Skipped entirely when the fetch failed. Their name on TIDAL never
    // changes, so there is nothing to rename.
    void planFavoriteTracks() {
        const std::string name = favoriteTracksName();
        if (s_.favoriteTracksFailed) {
            usedNames_.insert(name);
            return;
        }
        const LocalPlaylist *local = favoriteTracksPlaylist(lookup_);
        if (local && !lookup_.hasGuid(kFavoriteTracksKey) && isUnclear(name)) {
            return add(unclearChange(name, kFavoriteTracksKey));
        }
        add(local ? pullChangeForLocal(*local, std::nullopt, kFavoriteTracksKey, s_.favoriteTracks)
                  : pullCreate(name, kFavoriteTracksKey, s_.favoriteTracks, unlinked_));
    }

    void planFavoriteAlbum(const Album &album) {
        const std::string name = favoriteAlbumName(album.title);
        const std::string key = favoriteAlbumKey(album.id);
        const LocalPlaylist *local = lookup_.hasGuid(key) ? lookup_.own(key) : lookup_.freeNamed(name);
        SyncChange change = favoriteAlbumPullChange(album, local != nullptr);
        if (!local) return add(std::move(change));

        if (!lookup_.hasGuid(key)) {
            // Mapped, on a host without GUIDs.
            const bool mayRefill = lookup_.nameOf(key) && !local->guid && !isUnclear(name);
            const auto refill = mayRefill ? refillChange(album, *local) : std::nullopt;
            if (refill) change = *refill;
        } else if (const auto refill = refillChange(album, *local)) {
            change = *refill;
        } else if (const auto newName = newNameOf(key, name, lookup_, targetClaims_)) {
            // An album's tracks are not compared: only its name can change.
            change = SyncChange::rename(local->name, *newName, 0, 0, key);
        } else {
            change.playlistName = local->name;
        }
        change.playlistGuid = local->guid;
        add(std::move(change));
    }

    // Map entries whose playlist no longer exists on TIDAL.
    void planGone() {
        for (const SyncChange &change : changes_) usedNames_.insert(change.playlistName);
        usedNames_.insert(consumedNames_.begin(), consumedNames_.end());
        std::vector<SyncChange> gone;
        for (const auto &[uuid, name] : lookup_.names) {
            if (remoteKeys_.contains(uuid)) continue;
            // With the album list unfetched, any album may still exist remotely -
            // do not propose deleting it.
            if (s_.favoriteAlbumsFailed && isFavoriteAlbumKey(uuid)) continue;

            const LocalPlaylist *local = nullptr;
            if (lookup_.hasGuid(uuid)) {
                local = lookup_.own(uuid);
            } else {
                const std::string *owner = lookUp(s_.entries.nameToUuid, name);
                if (usedNames_.contains(name) || (owner && *owner != uuid) || lookup_.countNamed(name) != 1) continue;
                local = lookup_.freeNamed(name);
                if (local) usedNames_.insert(name);   // at most one Delete for it
            }
            if (!local) continue;

            const bool keep = lookup_.isRenamedByUser(uuid);
            gone.push_back({.type = keep ? SyncChangeType::Unlink : SyncChangeType::Delete,
                            .playlistName = local->name,
                            .tracksRemoved = keep ? 0 : local->itemCount,
                            .tidalUuid = uuid,
                            .playlistGuid = local->guid});
        }
        // Sorted so the preview lists them in a stable order.
        std::ranges::stable_sort(gone, [](const SyncChange &a, const SyncChange &b) {
            const int order = compareText(a.playlistName, b.playlistName);
            return order != 0 ? order < 0 : compareText(*a.tidalUuid, *b.tidalUuid) < 0;
        });
        std::ranges::move(gone, std::back_inserter(changes_));
    }

    void add(SyncChange change) { changes_.push_back(std::move(change)); }

    const PullSnapshot &s_;
    const Lookup lookup_;
    const std::vector<const LocalPlaylist *> unlinked_;
    TextSet remoteKeys_{std::string(kFavoriteTracksKey)};   // every map key TIDAL still has, fetched or not
    Counts targetClaims_, candidateClaims_, wantedUsers_, mappedUsers_;
    TextMap candidateByUuid_;
    // Local names that no Delete may take. Until the last step only those whose
    // remote state could not be verified (fetch failed).
    TextSet usedNames_;
    TextSet consumedNames_;   // old names a Rename takes over: the playlist lives on under its new name
    std::vector<SyncChange> changes_;
};

void addPlaylistPaths(const std::vector<FolderNode> &folders, const std::string &parentPath, TextMap &paths) {
    for (const FolderNode &folder : folders) {
        const std::string path = parentPath.empty() ? folder.name : parentPath + std::string(kSyncDelimiter) + folder.name;
        for (const std::string &uuid : folder.playlistUuids) paths[uuid] = path;
        addPlaylistPaths(folder.subfolders, path, paths);
    }
}

}

// MARK: Naming

std::string syncedName(std::string_view title, std::string_view folderPath) {
    std::string name = std::string(kSyncPrefix) + std::string(kSyncDelimiter);
    if (!folderPath.empty()) name += std::string(folderPath) + std::string(kSyncDelimiter);
    return name += title;
}

bool isSyncedName(std::string_view name) { return beginsWith(name, syncedName("")); }

std::optional<std::string> titleOfSyncedName(std::string_view name) {
    if (!isSyncedName(name)) return std::nullopt;
    return std::string(splitText(name, kSyncDelimiter).back());
}

std::string favoriteTracksName() { return syncedName(kSyncFavoriteTracks); }

std::string favoriteAlbumName(std::string_view albumTitle) { return syncedName(albumTitle, kSyncFavoriteAlbums); }

constexpr std::string_view kAlbumKeyStart = "__favalbum_";

std::string favoriteAlbumKey(std::string_view albumId) {
    return std::string(kAlbumKeyStart) + std::string(albumId) + "__";
}

bool isFavoriteAlbumKey(std::string_view uuid) { return beginsWith(uuid, kAlbumKeyStart); }

std::string albumIdOfFavoriteAlbumKey(std::string_view key) {
    return replaceText(replaceText(key, kAlbumKeyStart, ""), "__", "");
}

bool isFavoritesName(std::string_view name) { return name == favoriteTracksName() || beginsWith(name, albumPrefix()); }

// MARK: Folder hierarchy

TextMap playlistFolderPaths(const std::vector<FolderNode> &folders) {
    TextMap paths;
    addPlaylistPaths(folders, "", paths);
    return paths;
}

// MARK: Local playlists of the sync map

TextMap guidsToAdopt(const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries, const TextMap &wanted) {
    const Lookup lookup(localPlaylists, entries);
    Counts nameClaims;
    for (const auto &[uuid, name] : lookup.names) {
        if (!entries.uuidToGuid.contains(uuid)) nameClaims.add(name);
    }

    TextMap adopted;
    // The one playlist here with that name, if it fits the kind of the entry.
    const auto adopt = [&](const std::string &uuid, const std::string &name) {
        if (isFavoritesName(name) != isFavoritesKey(uuid) || lookup.countNamed(name) != 1) return;
        const LocalPlaylist *playlist = lookup.freeNamed(name);
        if (playlist && playlist->guid) adopted[uuid] = *playlist->guid;
    };
    for (const auto &[uuid, name] : lookup.names) {
        if (entries.uuidToGuid.contains(uuid)) continue;
        const std::string *nameOwner = lookUp(entries.nameToUuid, name);
        if (nameClaims.of(name) == 1 && (!nameOwner || *nameOwner == uuid)) adopt(uuid, name);
    }

    // Without an entry. Every entry that goes by name has a claim on its name.
    Counts wantedClaims;
    for (const auto &[uuid, name] : wanted) {
        if (!entries.uuidToGuid.contains(uuid)) wantedClaims.add(name);
    }
    for (const auto &[uuid, name] : wanted) {
        if (entries.uuidToGuid.contains(uuid) || lookup.nameOf(uuid)) continue;
        if (wantedClaims.of(name) == 1 && nameClaims.of(name) == 0 && !entries.nameToUuid.contains(name)) adopt(uuid, name);
    }
    return adopted;
}

TextMap wantedNames(const PullSnapshot &s) {
    TextMap names = s.nameByUuid;
    names.insert_or_assign(std::string(kFavoriteTracksKey), favoriteTracksName());
    if (!s.favoriteAlbumsFailed) {
        for (const auto &album : s.favoriteAlbums) names[favoriteAlbumKey(album->id)] = favoriteAlbumName(album->title);
    }
    return names;
}

bool linkLocalPlaylists(const std::vector<LocalPlaylist> &localPlaylists, const TextMap &wanted, SyncMap &map) {
    bool changed = map.adoptGuids(guidsToAdopt(localPlaylists, map.entries(), wanted), wanted);
    const Lookup lookup(localPlaylists, map.entries());
    for (const auto &[uuid, name] : wanted) {
        const LocalPlaylist *own = lookup.own(uuid);
        if (!own || !lookup.isRenamedByUser(uuid) || own->name != name) continue;
        map.setName(own->name, own->guid, uuid);
        changed = true;
    }
    return changed;
}

// MARK: Pull planning

std::optional<std::string> comparableIsrc(std::string_view value) {
    if (!text::isValidUtf8(value)) return std::nullopt;
    std::string kept;
    for (std::size_t at = 0; at < value.size();) {
        const std::size_t start = at;
        if (isAlphanumeric(readCharacter(value, at))) kept += value.substr(start, at - start);
    }
    return kept.empty() ? std::nullopt : std::optional(text::upper(kept));
}

TextMap trackIdsByIsrc(const ListOf<Track> &tracks) {
    TextMap ids;
    for (const auto &track : tracks) {
        if (const auto isrc = comparableIsrc(track->isrc.value_or(""))) ids.try_emplace(*isrc, track->id);
    }
    return ids;
}

SyncChange pullChange(std::string_view name, std::string_view uuid, const ListOf<Track> &tidalTracks,
                      const TextSet *localTrackIds) {
    SyncChange change{.playlistName = std::string(name), .tidalUuid = std::string(uuid)};
    if (!localTrackIds) {
        change.type = SyncChangeType::Create;
        change.tracksAdded = static_cast<std::int64_t>(tidalTracks.size());
        return change;
    }
    const TextSet tidalIds = idsOf(tidalTracks);
    change.tracksAdded = countMissing(tidalIds, *localTrackIds);
    change.tracksRemoved = countMissing(*localTrackIds, tidalIds);
    if (change.tracksAdded > 0 || change.tracksRemoved > 0) change.type = SyncChangeType::Update;
    return change;
}

SyncChange favoriteAlbumPullChange(const Album &album, bool exists) {
    return {.type = exists ? SyncChangeType::Unchanged : SyncChangeType::Create,
            .playlistName = favoriteAlbumName(album.title),
            .tracksAdded = exists ? 0 : album.numberOfTracks,
            .tidalUuid = favoriteAlbumKey(album.id)};
}

std::optional<std::string> moveCandidate(std::string_view targetName, std::string_view title, const std::string *mappedName) {
    if (mappedName && !mappedName->empty() && *mappedName != targetName) return *mappedName;
    std::string legacy = syncedName(title);
    return legacy == targetName ? std::nullopt : std::optional(std::move(legacy));
}

std::vector<std::size_t> localPlaylistsToDiff(const PullSnapshot &s) {
    const Lookup lookup = lookupOf(s);
    std::vector<std::size_t> result;
    const auto add = [&](const LocalPlaylist *playlist) {
        const auto at = static_cast<std::size_t>(playlist - s.localPlaylists.data());
        if (std::ranges::find(result, at) == result.end()) result.push_back(at);
    };
    // The fewest tracks of a playlist that has none here yet; 0 for no such one.
    std::size_t fewest = 0;
    const auto noteMissing = [&](const ListOf<Track> &tracks) {
        const std::size_t count = idsOf(tracks).size();
        if (count > 0 && (fewest == 0 || count < fewest)) fewest = count;
    };
    for (const auto &playlist : s.playlists) {
        const std::string &uuid = playlist->uuid;
        const std::string *target = lookUp(s.nameByUuid, uuid);
        const auto tracks = s.tracksByUuid.find(uuid);
        if (!target || tracks == s.tracksByUuid.end()) continue;

        const LocalPlaylist *local = lookup.hasGuid(uuid) ? lookup.own(uuid) : lookup.freeNamed(*target);
        if (local) add(local);
        else noteMissing(tracks->second);
        if (lookup.hasGuid(uuid)) continue;
        // A Move diffs against the old playlist's tracks.
        const auto candidate = moveCandidate(*target, playlist->title, lookup.nameOf(uuid));
        const LocalPlaylist *atCandidate = candidate ? lookup.freeNamed(*candidate) : nullptr;
        if (atCandidate) add(atCandidate);
    }
    if (!s.favoriteTracksFailed && !s.favoriteTracks.empty()) {
        if (const LocalPlaylist *favorites = favoriteTracksPlaylist(lookup)) add(favorites);
        else noteMissing(s.favoriteTracks);
    }
    if (fewest > 0) {
        for (const LocalPlaylist *playlist : unlinkedLocals(s, lookup)) {
            if (playlist->itemCount >= static_cast<std::int64_t>(fewest)) add(playlist);
        }
    }
    return result;
}

std::vector<SyncChange> pullChanges(const PullSnapshot &snapshot) { return PullPlan(snapshot).changes(); }

bool isEveryPlaylistExplained(const PullSnapshot &s, const std::vector<SyncChange> &changes) {
    const TextMap entries = s.entries.names();
    TextSet open;
    for (const auto &playlist : s.playlists) {
        if (!entries.contains(playlist->uuid)) open.insert(playlist->uuid);
    }
    for (const SyncChange &change : changes) {
        if (change.tidalUuid && change.type != SyncChangeType::Create) open.erase(*change.tidalUuid);
    }
    return open.empty();
}

std::int64_t unreadCount(const PullSnapshot &s) {
    return static_cast<std::int64_t>(s.failedUuids.size()) + s.favoriteTracksFailed + s.favoriteAlbumsFailed;
}

// MARK: Push planning

bool isLeftOutOfPush(std::string_view name) {
    return !isSyncedName(name) || containsText(name, kSyncFavoriteTracks) || containsText(name, kSyncFavoriteAlbums);
}

SyncChange pushChange(std::string_view name, const std::optional<std::string> &uuid, const TextSet &knownUuids,
                      std::int64_t itemCount) {
    if (!uuid || !knownUuids.contains(*uuid)) {
        return {.type = SyncChangeType::Create, .playlistName = std::string(name), .tracksAdded = itemCount};
    }
    // Existing - track diff would require fetching Tidal tracks; mark as
    // potential update for the preview
    return {.type = SyncChangeType::Update, .playlistName = std::string(name), .tidalUuid = uuid};
}

std::vector<std::size_t> unlinkedPlaylists(const ListOf<Playlist> &tidalPlaylists,
                                           const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries) {
    const Lookup lookup(localPlaylists, entries);
    std::vector<std::size_t> unlinked;
    for (std::size_t i = 0; i < tidalPlaylists.size(); ++i) {
        const std::string &uuid = tidalPlaylists[i]->uuid;
        const std::string *name = lookup.nameOf(uuid);
        const LocalPlaylist *linked = lookup.hasGuid(uuid) ? lookup.own(uuid) : name ? lookup.freeNamed(*name) : nullptr;
        if (!linked) unlinked.push_back(i);
    }
    return unlinked;
}

std::vector<SyncChange> pushChanges(const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries,
                                    const TextSet &keptGuids, const ListOf<Playlist> &tidalPlaylists,
                                    const std::vector<ListOf<Track>> &unlinkedTracks) {
    TextSet known;
    for (const auto &playlist : tidalPlaylists) known.insert(playlist->uuid);
    const Lookup lookup(localPlaylists, entries);

    // Name -> UUID as Push has always read it, plus entries that lost their
    // name to another UUID.
    TextMap uuidByName = entries.nameToUuid;
    std::vector<std::string> uuids;
    for (const auto &[uuid, name] : lookup.names) uuids.push_back(uuid);
    std::ranges::stable_sort(uuids, [](const std::string &a, const std::string &b) { return compareText(a, b) < 0; });
    for (const std::string &uuid : uuids) {
        const std::string &name = *lookup.nameOf(uuid);
        const std::string *mapped = lookUp(uuidByName, name);
        if (!mapped || (!known.contains(*mapped) && known.contains(uuid))) uuidByName[name] = uuid;
    }

    // Entries still on TIDAL that go by name, per name.
    Counts nameUsers;
    for (const auto &[uuid, name] : lookup.names) {
        if (known.contains(uuid) && !lookup.hasGuid(uuid)) nameUsers.add(name);
    }
    TextSet unlinkedTitles;
    for (const auto &playlist : tidalPlaylists) {
        if (!lookup.nameOf(playlist->uuid)) unlinkedTitles.insert(playlist->title);
    }

    std::vector<SyncChange> changes;
    for (const LocalPlaylist &playlist : localPlaylists) {
        const std::string &name = playlist.name;
        const std::string *uuid = lookup.ownerOf(playlist);
        SyncSkipReason reason = SyncSkipReason::None;
        if (uuid) {
            if (isFavoritesKey(*uuid)) continue;
            // Still on TIDAL: the name sync gave decides, so a renamed
            // playlist pushes exactly when it did before the rename. Gone
            // from TIDAL: its own name would become a title there.
            const std::string *deciding = known.contains(*uuid) ? lookup.nameOf(*uuid) : &name;
            if (!deciding || isLeftOutOfPush(*deciding)) continue;
        } else {
            if (isLeftOutOfPush(name)) continue;
            uuid = lookUp(uuidByName, name);
            if (playlist.guid && keptGuids.contains(*playlist.guid)) {
                reason = SyncSkipReason::NoLongerSynced;
            } else if (uuid && known.contains(*uuid)) {
                if (lookup.hasGuid(*uuid)) continue;   // another playlist's name
                if (lookup.countNamed(name) > 1 || nameUsers.of(name) > 1) reason = SyncSkipReason::UnclearName;
            }
        }
        const auto target = uuid ? std::optional(*uuid) : std::nullopt;
        SyncChange change = pushChange(name, target, known, playlist.itemCount);
        if (reason == SyncSkipReason::None && change.type == SyncChangeType::Create) {
            const auto title = titleOfSyncedName(name);
            if (title && unlinkedTitles.contains(*title)) reason = SyncSkipReason::SameTitle;
            for (const ListOf<Track> &tracks : unlinkedTracks) {
                if (hasTracks(playlist, tracks)) reason = SyncSkipReason::SameTracks;
            }
        }
        if (reason != SyncSkipReason::None) change = SyncChange::skip(reason, name, target);
        change.playlistGuid = playlist.guid;
        changes.push_back(std::move(change));
    }
    return changes;
}

// MARK: Tracks

bool mayReplaceTracks(const TextSet &current, const std::vector<std::string> &delivered,
                      const std::vector<std::string> &requested) {
    if (delivered.empty()) return false;
    const TextSet arrived(delivered.begin(), delivered.end());
    return std::ranges::none_of(requested, [&](const std::string &id) { return current.contains(id) && !arrived.contains(id); });
}

std::vector<std::string> trackIdsToAdd(const std::vector<std::string> &localIds, const ListOf<Track> &tidalTracks) {
    TextSet present = idsOf(tidalTracks);
    std::vector<std::string> toAdd;
    for (const std::string &id : localIds) {
        if (present.insert(id).second) toAdd.push_back(id);
    }
    return toAdd;
}

JL_COMPONENT_END
