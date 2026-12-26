//
//  SyncPlanner.h
//
//  Pure planning logic for bidirectional playlist sync: naming round-trip,
//  folder-hierarchy path building, set-diff change planning, and push
//  decisions. No SDK, no network.
//
//  The sync owns the orchestration (local playlists, API calls) and feeds plain
//  values in.
//

#pragma once

#include "tidal/FolderTree.h"
#include "tidal/Models.h"
#include "tidal/SyncMap.h"
#include "tidal/SyncReport.h"

JL_COMPONENT_BEGIN(tidal)

/// Delimiter matching Playlist Organizer's path separator
inline constexpr std::string_view kSyncDelimiter = " \xC2\xBB ";

/// Root prefix for all Tidal-synced playlists
inline constexpr std::string_view kSyncPrefix = "TIDAL";

/// Special folder names
inline constexpr std::string_view kSyncFavoriteTracks = "Favorite Tracks";
inline constexpr std::string_view kSyncFavoriteAlbums = "Favorite Albums";

/// Key of the favorite tracks in the sync map and in the pull's track cache.
inline constexpr std::string_view kFavoriteTracksKey = "__favorites__";

/// One local playlist, read from the host on the main thread.
struct LocalPlaylist {
    std::size_t index = 0;
    std::optional<std::string> guid;  // missing on hosts without playlist GUIDs
    std::string name;
    std::int64_t itemCount = 0;
    /// TIDAL track IDs, read only for the playlists a Pull diffs.
    std::optional<TextSet> trackIds;
    /// Rows that are no TIDAL track (read with trackIds).
    std::int64_t otherRowCount = 0;
    /// The normalized ISRCs of those rows that have one, one per row.
    std::vector<std::string> otherRowIsrcs;
};

/// Everything the pull planner reads, captured before planning: remote state
/// from the API, local state from the host, and the sync map.
struct PullSnapshot {
    ListOf<Playlist> playlists;                 // every remote playlist, fetched or not
    TextMap nameByUuid;                         // playlist UUID -> local target name ("TIDAL » [folders »] title")
    std::map<std::string, ListOf<Track>> tracksByUuid;  // for successful track fetches only
    TextSet failedUuids;                        // playlists whose track fetch failed: their remote state is unknown
    ListOf<Track> favoriteTracks;
    bool favoriteTracksFailed = false;
    ListOf<Album> favoriteAlbums;
    bool favoriteAlbumsFailed = false;
    std::vector<LocalPlaylist> localPlaylists;  // every local playlist, in playlist order
    SyncEntries entries;                        // of the sync map
};

// MARK: Naming

/// "TIDAL » [folderPath »] title" (Playlist Organizer delimiter convention)
std::string syncedName(std::string_view title, std::string_view folderPath = {});

/// Last delimiter-separated component; missing when not in the TIDAL namespace.
std::optional<std::string> titleOfSyncedName(std::string_view name);

bool isSyncedName(std::string_view name);

/// "TIDAL » Favorite Tracks"
std::string favoriteTracksName();

/// "TIDAL » Favorite Albums » <albumTitle>"
std::string favoriteAlbumName(std::string_view albumTitle);

/// Cache key "__favalbum_<albumID>__" used to tag favorite-album changes.
std::string favoriteAlbumKey(std::string_view albumId);
bool isFavoriteAlbumKey(std::string_view uuid);
std::string albumIdOfFavoriteAlbumKey(std::string_view key);

/// The favorite-tracks name or any favorite-album name.
bool isFavoritesName(std::string_view name);

// MARK: Folder hierarchy

/// Playlist UUID -> delimiter-joined path of its folder.
TextMap playlistFolderPaths(const std::vector<FolderNode> &folders);

// MARK: Local playlists of the sync map

/// GUIDs for map entries that have none yet: UUID -> GUID of the one local
/// playlist with the entry's name. No GUID for an entry whose name matches no
/// playlist or several, is shared with another entry without a GUID, or whose
/// playlist already belongs to another entry, nor for a regular playlist under
/// a favorites name; it stays by name.
///
/// `wanted` (see wantedNames) also links what TIDAL has and the map doesn't: a
/// UUID without an entry gets the one local playlist with the name it would
/// have, when no entry and no other such UUID has that name.
TextMap guidsToAdopt(const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries, const TextMap &wanted);

/// Playlist UUID or favorites key -> target name, for everything TIDAL has.
TextMap wantedNames(const PullSnapshot &snapshot);

/// Adopts those GUIDs into the map. An entry whose playlist already has the
/// wanted name, but not the one the map says sync gave it, gets that name as
/// the given one: a Move was made and its save lost. Returns whether the map
/// changed.
bool linkLocalPlaylists(const std::vector<LocalPlaylist> &localPlaylists, const TextMap &wanted, SyncMap &map);

// MARK: Pull planning

/// Upper case without separators; missing when nothing is left or the text is no
/// UTF-8, so that a damaged tag never stands for a track.
std::optional<std::string> comparableIsrc(std::string_view value);

/// Normalized ISRC -> ID of the first track with it. A file of the user's own
/// with that ISRC counts as the track, like a downloaded file with its tag.
TextMap trackIdsByIsrc(const ListOf<Track> &tracks);

/// Change for one Tidal playlist. `localTrackIds` is nullptr when the local
/// playlist does not exist (-> Create); otherwise the track-ID sets are
/// diffed (-> Update or Unchanged).
SyncChange pullChange(std::string_view name, std::string_view uuid, const ListOf<Track> &tidalTracks,
                      const TextSet *localTrackIds);

/// Change for one favorite album (Create when absent, else Unchanged).
SyncChange favoriteAlbumPullChange(const Album &album, bool exists);

/// The local name a remote playlist may have had before: the sync map's name
/// for its UUID when that differs from the target, else the flat legacy name
/// "TIDAL » <title>" (every playlist pulled before folders were read).
/// Missing when that is the target itself. `mappedName` may be nullptr.
std::optional<std::string> moveCandidate(std::string_view targetName, std::string_view title, const std::string *mappedName);

/// The local playlists pullChanges compares with TIDAL, as indexes into
/// snapshot.localPlaylists. Their trackIds have to be read before planning.
std::vector<std::size_t> localPlaylistsToDiff(const PullSnapshot &snapshot);

/// The whole pull plan: one change per remote playlist (Create, Rename,
/// Update or Unchanged), the favorites, then Delete or Unlink for map entries
/// TIDAL no longer has. An empty playlist on TIDAL never empties a local one,
/// and a Create whose tracks an unlinked local playlist has is no Create: both
/// are Skip.
///
/// An entry with a GUID is that local playlist, whatever its name:
/// - a playlist the user renamed (its name is not the one sync gave) keeps
///   its name and still gets TIDAL's tracks;
/// - one that still has the name sync gave is renamed to the target when no
///   local playlist has that name and no other remote one wants it;
/// - when the GUID is gone the user deleted the playlist: Create, as for any
///   missing playlist. Another playlist with the name is not touched.
///
/// Without a GUID the name decides, among the playlists no other entry owns.
/// A name that fits several local playlists, or that several playlists on
/// TIDAL have in the map or as their target, is Skip: nothing is cleared by
/// guess. A Rename is planned only when all of these hold, otherwise Create,
/// Update or Unchanged:
/// - no local playlist has the target name, and no other remote playlist
///   has the same target;
/// - exactly one local playlist has the move candidate's name;
/// - the sync map maps that name to no UUID or to this one;
/// - no other remote playlist claims that name, as candidate or as target;
/// - it is not a favorites name;
/// - the map gave that name, or the playlist has exactly TIDAL's tracks.
///
/// A Rename's track diff is against the old playlist.
///
/// Delete needs a map entry whose playlist is not on TIDAL and a local
/// playlist that is certainly the entry's: the one with its GUID, or without
/// a GUID the only one with its name, unless a remote playlist (planned, or
/// with a failed track fetch) uses that name. A playlist the user renamed is
/// theirs: Unlink. Local TIDAL names without an entry are left alone.
std::vector<SyncChange> pullChanges(const PullSnapshot &snapshot);

/// Whether every playlist on TIDAL has an entry in the snapshot's map or was
/// found or skipped by the plan, so that a Push after a lost map knows them.
/// One to create, or that could not be read, is neither.
bool isEveryPlaylistExplained(const PullSnapshot &snapshot, const std::vector<SyncChange> &changes);

/// Playlists and favorites lists whose fetch failed.
std::int64_t unreadCount(const PullSnapshot &snapshot);

// MARK: Push planning

/// Playlists outside the TIDAL namespace and the special favorites
/// playlists never push.
bool isLeftOutOfPush(std::string_view name);

/// Create when the mapping is missing or Tidal no longer has the UUID;
/// otherwise a potential Update (track diff happens at apply time).
SyncChange pushChange(std::string_view name, const std::optional<std::string> &uuid, const TextSet &knownUuids,
                      std::int64_t itemCount);

/// The whole push plan. A playlist with a map entry goes to its own TIDAL
/// playlist under any name; the favorites' playlists never push, renamed or
/// not. One without an entry whose name belongs to another entry still on
/// TIDAL is left out: it is neither that playlist nor a reason to create a
/// second one there. Skip instead of an Update or Create by guess:
/// - the name fits several local playlists or several entries still on TIDAL;
/// - it would be created, but TIDAL has a playlist with that title which no
///   entry knows. A Pull tells whether they are the same;
/// - it would be created, but has the tracks of one of `unlinkedTracks`, the
///   track lists of unlinkedPlaylists;
/// - its GUID is in `keptGuids` (see SyncMap).
std::vector<SyncChange> pushChanges(const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries,
                                    const TextSet &keptGuids, const ListOf<Playlist> &tidalPlaylists,
                                    const std::vector<ListOf<Track>> &unlinkedTracks);

/// The playlists on TIDAL that lead to no local playlist, as indexes into
/// `tidalPlaylists`.
std::vector<std::size_t> unlinkedPlaylists(const ListOf<Playlist> &tidalPlaylists,
                                           const std::vector<LocalPlaylist> &localPlaylists, const SyncEntries &entries);

// MARK: Tracks

/// Whether an import may take the place of a playlist's rows: it delivered
/// something, and every requested track the playlist has now.
bool mayReplaceTracks(const TextSet &current, const std::vector<std::string> &delivered,
                      const std::vector<std::string> &requested);

/// Local track IDs not yet present on Tidal, each once, in their order.
std::vector<std::string> trackIdsToAdd(const std::vector<std::string> &localIds, const ListOf<Track> &tidalTracks);

JL_COMPONENT_END
