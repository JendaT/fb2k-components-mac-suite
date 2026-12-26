//
//  SyncPlannerTests.cpp
//
//  Playlist-sync planning: naming round-trip, folder-path building, pull/push
//  change decisions, and track-ID diffing.
//

#include "common/tests/Check.h"
#include "tidal/SyncPlanner.h"
#include <algorithm>

using namespace jl;
using namespace jl::tidal;
using enum SyncChangeType;

using Ids = std::vector<std::string>;
using IdsByKey = std::map<std::string, Ids>;
using Changes = std::vector<SyncChange>;
using MaybeText = std::optional<std::string>;

static Shared<Track> track(const std::string &id, MaybeText isrc = {}) {
    return std::make_shared<const Track>(Track{.id = id, .title = id, .isrc = std::move(isrc)});
}

static ListOf<Track> tracks(const Ids &ids) {
    ListOf<Track> result;
    for (const std::string &id : ids) result.push_back(track(id));
    return result;
}

static Shared<Album> album(const std::string &id, const std::string &title, std::int64_t trackCount = 0) {
    return std::make_shared<const Album>(Album{.id = id, .title = title, .numberOfTracks = trackCount});
}

static Shared<Playlist> remote(const std::string &uuid, const std::string &title) {
    return std::make_shared<const Playlist>(Playlist{.uuid = uuid, .title = title});
}

static TextSet setOf(const Ids &ids) { return {ids.begin(), ids.end()}; }

static LocalPlaylist local(MaybeText guid, const std::string &name, const Ids &ids) {
    return {.guid = std::move(guid), .name = name, .itemCount = static_cast<std::int64_t>(ids.size()), .trackIds = setOf(ids)};
}

static MaybeText textIn(const TextMap &map, const std::string &key) {
    const std::string *text = lookUp(map, key);
    return text ? MaybeText(*text) : std::nullopt;
}

TEST(naming) {
    CHECK_EQ(syncedName("Chill"), "TIDAL » Chill");
    CHECK_EQ(syncedName("Chill", "Moods"), "TIDAL » Moods » Chill");
    CHECK_EQ(syncedName("Chill", "Moods » Evening"), "TIDAL » Moods » Evening » Chill");

    CHECK(isSyncedName("TIDAL » Chill"));
    CHECK(!isSyncedName("TIDALX » Chill"));
    CHECK(!isSyncedName("TIDAL"));
    CHECK(!isSyncedName("My Playlist"));

    CHECK_EQ(titleOfSyncedName("TIDAL » Moods » Evening » Chill"), "Chill");
    CHECK(!titleOfSyncedName("Not Synced"));
    CHECK_EQ(titleOfSyncedName(syncedName("My Mix", "A » B")), "My Mix");

    CHECK_EQ(favoriteTracksName(), "TIDAL » Favorite Tracks");
    CHECK_EQ(favoriteAlbumName("OK Computer"), "TIDAL » Favorite Albums » OK Computer");
    CHECK_EQ(favoriteAlbumKey("42"), "__favalbum_42__");
    CHECK_EQ(albumIdOfFavoriteAlbumKey("__favalbum_42__"), "42");
}

TEST(folderPaths) {
    const std::vector<FolderNode> folders = {
        {.id = "f1",
         .name = "Moods",
         .subfolders = {{.id = "f2", .name = "Evening", .playlistUuids = {"pl-deep"}}},
         .playlistUuids = {"pl-top"}},
        {.id = "f3", .name = "", .subfolders = {{.id = "f4", .name = "Inner", .playlistUuids = {"pl-inner"}}}, .playlistUuids = {"pl-none"}}};
    const TextMap paths = playlistFolderPaths(folders);
    CHECK_EQ(paths.size(), 4);
    CHECK_EQ(textIn(paths, "pl-top"), "Moods");
    CHECK_EQ(textIn(paths, "pl-deep"), "Moods » Evening");
    CHECK_EQ(textIn(paths, "pl-none"), "");
    CHECK_EQ(textIn(paths, "pl-inner"), "Inner");
}

TEST(pullChangesOfOnePlaylist) {
    const ListOf<Track> tidal = tracks({"1", "2", "3"});

    // Absent here -> Create with full count
    SyncChange c = pullChange("TIDAL » X", "u1", tidal, nullptr);
    CHECK_EQ(c.type, Create);
    CHECK_EQ(c.tracksAdded, 3);
    CHECK_EQ(c.tidalUuid, "u1");

    TextSet ids = setOf({"1", "2", "3"});
    CHECK_EQ(pullChange("TIDAL » X", "u1", tidal, &ids).type, Unchanged);

    ids = setOf({"2", "9", "10"});
    c = pullChange("TIDAL » X", "u1", tidal, &ids);
    CHECK_EQ(c.type, Update);
    CHECK_EQ(c.tracksAdded, 2);
    CHECK_EQ(c.tracksRemoved, 2);
}

TEST(favoriteAlbumChanges) {
    const auto lp = album("7", "LP", 11);
    const SyncChange c = favoriteAlbumPullChange(*lp, false);
    CHECK_EQ(c.type, Create);
    CHECK_EQ(c.tracksAdded, 11);
    CHECK_EQ(c.tidalUuid, "__favalbum_7__");
    CHECK_EQ(c.playlistName, "TIDAL » Favorite Albums » LP");
    CHECK_EQ(favoriteAlbumPullChange(*lp, true).type, Unchanged);
}

TEST(pushChangesOfOnePlaylist) {
    CHECK(isLeftOutOfPush("My Playlist"));
    CHECK(isLeftOutOfPush("TIDAL » Favorite Tracks"));
    CHECK(isLeftOutOfPush("TIDAL » Favorite Albums » X"));
    CHECK(!isLeftOutOfPush("TIDAL » Mix"));

    const TextSet known = {"u1", "u2"};
    SyncChange c = pushChange("TIDAL » Mix", std::nullopt, known, 12);
    CHECK_EQ(c.type, Create);
    CHECK_EQ(c.tracksAdded, 12);
    CHECK(!c.tidalUuid);
    CHECK_EQ(pushChange("TIDAL » Mix", "gone", known, 12).type, Create);
    c = pushChange("TIDAL » Mix", "u1", known, 12);
    CHECK_EQ(c.type, Update);
    CHECK_EQ(c.tidalUuid, "u1");
}

TEST(trackIdDiff) {
    const ListOf<Track> tidal = tracks({"1", "2"});
    CHECK(trackIdsToAdd({"4", "1", "2", "3", "4"}, tidal) == Ids({"4", "3"}));
    CHECK(trackIdsToAdd({"1"}, tidal).empty());
    CHECK(trackIdsToAdd({}, tidal).empty());
}

// MARK: Pull plan with Moves

// Favorites present and unchanged, so tests see only the playlists they set up.
// No GUIDs: the plan by name, as on a host without them.
static PullSnapshot snapshotWith(ListOf<Playlist> playlists, TextMap nameByUuid, const IdsByKey &remoteTracks,
                                 const IdsByKey &localTracks) {
    PullSnapshot s{.playlists = std::move(playlists), .nameByUuid = std::move(nameByUuid)};
    for (const auto &[uuid, ids] : remoteTracks) s.tracksByUuid[uuid] = tracks(ids);
    s.localPlaylists.push_back(local({}, favoriteTracksName(), {}));
    for (const auto &[name, ids] : localTracks) s.localPlaylists.push_back(local({}, name, ids));
    return s;
}

static Changes ofType(const Changes &changes, SyncChangeType type) {
    Changes result;
    for (const SyncChange &c : changes) if (c.type == type) result.push_back(c);
    return result;
}

static std::optional<SyncChange> named(const Changes &changes, const std::string &name) {
    const auto found = std::ranges::find(changes, name, &SyncChange::playlistName);
    return found == changes.end() ? std::nullopt : std::optional(*found);
}

static std::optional<SyncChangeType> typeNamed(const Changes &changes, const std::string &name) {
    const auto change = named(changes, name);
    return change ? std::optional(change->type) : std::nullopt;
}

static SyncSkipReason reasonNamed(const Changes &changes, const std::string &name) {
    const auto change = named(changes, name);
    return change && change->type == Skip ? change->skipReason : SyncSkipReason::None;
}

static MaybeText candidateFor(const std::string &target, const std::string &title, MaybeText mapped) {
    return moveCandidate(target, title, mapped ? &*mapped : nullptr);
}

TEST(moveCandidates) {
    CHECK_EQ(candidateFor("TIDAL » Moods » Chill", "Chill", "TIDAL » Chill"), "TIDAL » Chill");
    // Flat legacy name, if the tracks match too
    CHECK_EQ(candidateFor("TIDAL » Moods » Chill", "Chill", {}), "TIDAL » Chill");
    CHECK_EQ(candidateFor("TIDAL » Moods » Chill", "Chill", "TIDAL » Moods » Chill"), "TIDAL » Chill");
    // Renamed on TIDAL at the root
    CHECK_EQ(candidateFor("TIDAL » New", "New", "TIDAL » Old"), "TIDAL » Old");
    CHECK(!candidateFor("TIDAL » Chill", "Chill", {}));
    CHECK(!candidateFor("TIDAL » Chill", "Chill", "TIDAL » Chill"));

    CHECK(isFavoritesName("TIDAL » Favorite Tracks"));
    CHECK(isFavoritesName("TIDAL » Favorite Albums » LP"));
    CHECK(!isFavoritesName("TIDAL » Chill"));
}

TEST(movePlanned) {
    PullSnapshot s = snapshotWith({remote("u1", "Chill")}, {{"u1", "TIDAL » Moods » Chill"}}, {{"u1", {"1", "2", "3"}}},
                                  {{"TIDAL » Chill", {"1", "2"}}});
    s.entries.uuidToName = {{"u1", "TIDAL » Chill"}};
    s.entries.nameToUuid = {{"TIDAL » Chill", "u1"}};
    Changes changes = pullChanges(s);

    const Changes moves = ofType(changes, Rename);
    CHECK_EQ(moves.size(), 1);
    CHECK_EQ(moves.at(0).previousName, "TIDAL » Chill");
    CHECK_EQ(moves.at(0).playlistName, "TIDAL » Moods » Chill");
    CHECK_EQ(moves.at(0).tidalUuid, "u1");
    CHECK_EQ(moves.at(0).tracksAdded, 1);   // against the old playlist
    CHECK_EQ(moves.at(0).tracksRemoved, 0);
    CHECK_EQ(ofType(changes, Create).size(), 0);
    CHECK_EQ(ofType(changes, Delete).size(), 0);

    // Without any mapping the flat legacy name is the candidate, but only a
    // playlist with the same tracks is the synced one.
    s.entries = {};
    changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(typeNamed(changes, "TIDAL » Moods » Chill"), Create);
    CHECK(!named(changes, "TIDAL » Chill"));   // the user's own is left alone
    s.localPlaylists = {local({}, "TIDAL » Chill", {"3", "2", "1"})};
    changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 1);
    CHECK_EQ(ofType(changes, Delete).size(), 0);
}

TEST(moveIdenticalTracks) {
    const PullSnapshot s = snapshotWith({remote("u1", "Chill")}, {{"u1", "TIDAL » Moods » Chill"}}, {{"u1", {"1", "2"}}},
                                        {{"TIDAL » Chill", {"2", "1"}}});
    const Changes moves = ofType(pullChanges(s), Rename);
    CHECK(!moves.empty());
    CHECK(moves.at(0).tracksAdded == 0 && moves.at(0).tracksRemoved == 0);
}

TEST(moveFromMappedName) {
    // Renamed on TIDAL, still at the root: the map remembers the old name.
    PullSnapshot s = snapshotWith({remote("u1", "New")}, {{"u1", "TIDAL » New"}}, {{"u1", {"1"}}}, {{"TIDAL » Old", {"1"}}});
    s.entries.uuidToName = {{"u1", "TIDAL » Old"}};
    s.entries.nameToUuid = {{"TIDAL » Old", "u1"}};
    const Changes moves = ofType(pullChanges(s), Rename);
    CHECK_EQ(moves.at(0).previousName, "TIDAL » Old");
    CHECK_EQ(moves.at(0).playlistName, "TIDAL » New");

    // Without the mapping a root rename cannot be recognised, but
    // the same tracks are not pulled into a second playlist.
    s.entries = {};
    Changes changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(reasonNamed(changes, "TIDAL » New"), SyncSkipReason::SameTracks);
    s.tracksByUuid = {{"u1", tracks({"1", "2"})}};
    changes = pullChanges(s);
    CHECK_EQ(typeNamed(changes, "TIDAL » New"), Create);
    CHECK(!named(changes, "TIDAL » Old"));   // without a map entry it is not deleted
}

TEST(moveCollisions) {
    // Target already exists locally: Update or Unchanged.
    PullSnapshot s = snapshotWith({remote("u1", "Chill")}, {{"u1", "TIDAL » Moods » Chill"}}, {{"u1", {"1"}}},
                                  {{"TIDAL » Chill", {"1"}}, {"TIDAL » Moods » Chill", {"1"}}});
    Changes changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(typeNamed(changes, "TIDAL » Moods » Chill"), Unchanged);

    // Two remote "X" in different folders both fall back to "TIDAL » X".
    s = snapshotWith({remote("u1", "X"), remote("u2", "X")}, {{"u1", "TIDAL » A » X"}, {"u2", "TIDAL » B » X"}},
                     {{"u1", {"1"}}, {"u2", {"2"}}}, {{"TIDAL » X", {"1"}}});
    changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(reasonNamed(changes, "TIDAL » A » X"), SyncSkipReason::SameTracks);
    CHECK_EQ(typeNamed(changes, "TIDAL » B » X"), Create);

    // Candidate mapped to another UUID.
    s = snapshotWith({remote("u1", "Chill")}, {{"u1", "TIDAL » Moods » Chill"}}, {{"u1", {"1"}}}, {{"TIDAL » Chill", {"1"}}});
    s.entries.nameToUuid = {{"TIDAL » Chill", "u9"}};
    changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(typeNamed(changes, "TIDAL » Moods » Chill"), Create);

    // Favorites names are never moved.
    s = snapshotWith({remote("u1", "Favorite Tracks")}, {{"u1", "TIDAL » Moods » Favorite Tracks"}}, {{"u1", {"1"}}}, {});
    changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(typeNamed(changes, "TIDAL » Favorite Tracks"), Unchanged);

    s = snapshotWith({remote("u1", "LP")}, {{"u1", "TIDAL » Moods » LP"}}, {{"u1", {"1"}}},
                     {{"TIDAL » Favorite Albums » LP", {"1"}}});
    s.entries.uuidToName = {{"u1", "TIDAL » Favorite Albums » LP"}};
    CHECK_EQ(ofType(pullChanges(s), Rename).size(), 0);

    // Candidate is another remote playlist's target: that one keeps it.
    s = snapshotWith({remote("u1", "X"), remote("u2", "X")}, {{"u1", "TIDAL » F » X"}, {"u2", "TIDAL » X"}},
                     {{"u1", {"1"}}, {"u2", {"2"}}}, {{"TIDAL » X", {"1"}}});
    s.entries.uuidToName = {{"u1", "TIDAL » X"}};
    s.entries.nameToUuid = {{"TIDAL » X", "u1"}};
    changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Rename).size(), 0);
    CHECK_EQ(typeNamed(changes, "TIDAL » X"), Update);
    CHECK_EQ(typeNamed(changes, "TIDAL » F » X"), Create);

    // Two remote playlists with the same new target never both move there.
    s = snapshotWith({remote("u1", "C"), remote("u2", "C")}, {{"u1", "TIDAL » F » C"}, {"u2", "TIDAL » F » C"}},
                     {{"u1", {"1"}}, {"u2", {"2"}}}, {{"TIDAL » A", {"1"}}, {"TIDAL » B", {"2"}}});
    s.entries.uuidToName = {{"u1", "TIDAL » A"}, {"u2", "TIDAL » B"}};
    s.entries.nameToUuid = {{"TIDAL » A", "u1"}, {"TIDAL » B", "u2"}};
    CHECK_EQ(ofType(pullChanges(s), Rename).size(), 0);
}

TEST(deleteDetection) {
    PullSnapshot s = snapshotWith({remote("u1", "Chill")}, {{"u1", "TIDAL » Moods » Chill"}}, {{"u1", {"1"}}},
                                  {{"TIDAL » Chill", {"1"}}, {"TIDAL » Gone", {"7", "8"}}, {"My List", {}}});
    s.entries.nameToUuid = {{"TIDAL » Gone", "u-gone"}};
    const Changes changes = pullChanges(s);
    const Changes deletes = ofType(changes, Delete);
    CHECK_EQ(deletes.size(), 1);
    CHECK_EQ(deletes.at(0).playlistName, "TIDAL » Gone");
    CHECK_EQ(deletes.at(0).tracksRemoved, 2);
    CHECK_EQ(deletes.at(0).tidalUuid, "u-gone");
    CHECK(!named(changes, "TIDAL » Chill"));   // a consumed name has no change of its own
}

TEST(deletesAreSortedByName) {
    PullSnapshot s = snapshotWith({}, {}, {}, {{"TIDAL » z", {}}, {"TIDAL » é", {}}, {"TIDAL » f", {}}, {"TIDAL » Z", {}}});
    s.entries.uuidToName = {{"a", "TIDAL » z"}, {"b", "TIDAL » é"}, {"c", "TIDAL » f"}, {"d", "TIDAL » Z"}};
    std::string names;
    for (const SyncChange &c : ofType(pullChanges(s), Delete)) names += c.playlistName.substr(syncedName("").size());
    CHECK_EQ(names, "Zéfz");
}

TEST(failedFetchProtectsCandidates) {
    // u1's track fetch failed. u2 (fetched) is also called "Chill" and would
    // fall back to the same flat name.
    PullSnapshot s = snapshotWith({remote("u1", "Chill"), remote("u2", "Chill")},
                                  {{"u1", "TIDAL » Moods » Chill"}, {"u2", "TIDAL » Other » Chill"}}, {{"u2", {"5"}}},
                                  {{"TIDAL » Chill", {"1"}}, {"TIDAL » Chill Old", {"1"}}});
    s.failedUuids = {"u1"};
    s.entries.uuidToName = {{"u1", "TIDAL » Chill Old"}};
    const Changes changes = pullChanges(s);
    CHECK_EQ(ofType(changes, Delete).size(), 0);
    CHECK(!named(changes, "TIDAL » Moods » Chill"));
    CHECK_EQ(ofType(changes, Rename).size(), 0);   // a name a failed playlist may own is not taken
    CHECK_EQ(typeNamed(changes, "TIDAL » Other » Chill"), Create);
}

TEST(favoritesInPlan) {
    PullSnapshot s = snapshotWith({}, {}, {}, {{"TIDAL » Favorite Albums » Old LP", {}}});
    s.favoriteTracks = tracks({"1", "2"});
    s.favoriteAlbums = {album("7", "LP", 3)};
    Changes changes = pullChanges(s);
    CHECK(!named(changes, "TIDAL » Favorite Albums » Old LP"));
    s.entries.uuidToName = {{"__favalbum_6__", "TIDAL » Favorite Albums » Old LP"}};
    s.entries.nameToUuid = {{"TIDAL » Favorite Albums » Old LP", "__favalbum_6__"}};
    changes = pullChanges(s);
    CHECK_EQ(typeNamed(changes, "TIDAL » Favorite Tracks"), Update);
    CHECK_EQ(typeNamed(changes, "TIDAL » Favorite Albums » LP"), Create);
    CHECK_EQ(typeNamed(changes, "TIDAL » Favorite Albums » Old LP"), Delete);

    s.favoriteTracksFailed = true;
    s.favoriteAlbumsFailed = true;
    CHECK_EQ(pullChanges(s).size(), 0);
}

// MARK: Playlists by GUID

static const std::string G1 = "11111111-1111-1111-1111-111111111111";
static const std::string G2 = "22222222-2222-2222-2222-222222222222";
static const std::string G3 = "33333333-3333-3333-3333-333333333333";
static const std::string GF = "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF";

static TextMap inverted(const TextMap &map) {
    TextMap result;
    for (const auto &[key, value] : map) result[value] = key;
    return result;
}

// As the orchestration does: GUIDs are adopted by name before planning.
static TextMap adoptedMap(const std::vector<LocalPlaylist> &locals, const TextMap &uuidToName, const TextMap &guids) {
    TextMap merged = guids;
    for (const auto &[uuid, guid] : guidsToAdopt(locals, {uuidToName, inverted(uuidToName), guids}, {})) merged[uuid] = guid;
    return merged;
}

static PullSnapshot guidSnapshot(ListOf<Playlist> playlists, TextMap nameByUuid, const IdsByKey &remoteTracks,
                                 std::vector<LocalPlaylist> locals, const TextMap &uuidToName, const TextMap &uuidToGuid) {
    PullSnapshot s = snapshotWith(std::move(playlists), std::move(nameByUuid), remoteTracks, {});
    s.localPlaylists = std::move(locals);
    s.localPlaylists.push_back(local(GF, favoriteTracksName(), {}));
    s.entries = {uuidToName, inverted(uuidToName), adoptedMap(s.localPlaylists, uuidToName, uuidToGuid)};
    return s;
}

static std::optional<SyncChange> forUuid(const Changes &changes, std::string_view uuid) {
    std::optional<SyncChange> found;
    for (const SyncChange &c : changes) {
        if (c.tidalUuid != uuid) continue;
        CHECK(!found);   // one change per playlist
        found = c;
    }
    return found;
}

static std::optional<SyncChangeType> typeFor(const Changes &changes, std::string_view uuid) {
    const auto change = forUuid(changes, uuid);
    return change ? std::optional(change->type) : std::nullopt;
}

static SyncSkipReason reasonFor(const Changes &changes, std::string_view uuid) {
    const auto change = forUuid(changes, uuid);
    return change && change->type == Skip ? change->skipReason : SyncSkipReason::None;
}

static SyncChange changeFor(const Changes &changes, std::string_view uuid) { return forUuid(changes, uuid).value(); }

// Everything but the favorites, which guidSnapshot keeps unchanged.
static std::int64_t countOfOthers(const Changes &changes) {
    return std::ranges::count_if(changes, [](const SyncChange &c) { return c.tidalUuid != kFavoriteTracksKey; });
}

TEST(pullOfRenamed) {
    const TextMap names = {{"u1", "TIDAL » Chill"}}, guids = {{"u1", G1}};
    // Same name on TIDAL, renamed there as well, moved to a folder
    for (const char *target : {"TIDAL » Chill", "TIDAL » Calm", "TIDAL » Moods » Chill"}) {
        for (const std::string mine : {"TIDAL » Mine", "Mine"}) {
            PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, {{"u1", target}}, {{"u1", {"1", "2"}}},
                                          {local(G1, mine, {"1"})}, names, guids);
            CHECK(localPlaylistsToDiff(s) == std::vector<std::size_t>{0});

            Changes changes = pullChanges(s);
            const SyncChange c = changeFor(changes, "u1");
            CHECK_EQ(countOfOthers(changes), 1);
            CHECK_EQ(c.type, Update);
            CHECK_EQ(c.playlistName, mine);
            CHECK_EQ(c.playlistGuid, G1);
            CHECK_EQ(c.tracksAdded, 1);

            s.localPlaylists[0].trackIds = setOf({"1", "2"});
            changes = pullChanges(s);
            CHECK_EQ(typeFor(changes, "u1"), Unchanged);
            CHECK_EQ(countOfOthers(changes), 1);
        }
    }

    // Track fetch failed: nothing at all.
    PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, {{"u1", "TIDAL » Chill"}}, {}, {local(G1, "TIDAL » Mine", {"1"})},
                                  names, guids);
    s.failedUuids = {"u1"};
    CHECK_EQ(countOfOthers(pullChanges(s)), 0);
}

TEST(pullMoveByGuid) {
    const TextMap names = {{"u1", "TIDAL » Chill"}};
    PullSnapshot s = guidSnapshot({remote("u1", "Calm")}, {{"u1", "TIDAL » Moods » Calm"}}, {{"u1", {"1"}}},
                                  {local(G1, "TIDAL » Chill", {"1"})}, names, {{"u1", G1}});
    SyncChange c = changeFor(pullChanges(s), "u1");
    CHECK_EQ(c.type, Rename);   // the name sync gave follows TIDAL
    CHECK_EQ(c.previousName, "TIDAL » Chill");
    CHECK_EQ(c.playlistName, "TIDAL » Moods » Calm");
    CHECK_EQ(c.playlistGuid, G1);
    CHECK(c.tracksAdded == 0 && c.tracksRemoved == 0);

    // The new name is taken: it keeps the old one and still gets its tracks.
    s = guidSnapshot({remote("u1", "Calm")}, {{"u1", "TIDAL » Calm"}}, {{"u1", {"1", "2"}}},
                     {local(G2, "TIDAL » Calm", {"9"}), local(G1, "TIDAL » Chill", {"1"})}, names, {{"u1", G1}});
    Changes changes = pullChanges(s);
    c = changeFor(changes, "u1");
    CHECK_EQ(c.type, Update);
    CHECK_EQ(c.playlistGuid, G1);
    CHECK_EQ(countOfOthers(changes), 1);

    // Another TIDAL playlist now has the old name and gets a playlist of its own.
    s = guidSnapshot({remote("u2", "X"), remote("u1", "X")}, {{"u1", "TIDAL » F » X"}, {"u2", "TIDAL » X"}},
                     {{"u1", {"1"}}, {"u2", {"2"}}}, {local(G1, "TIDAL » X", {"1"})}, {{"u1", "TIDAL » X"}}, {{"u1", G1}});
    changes = pullChanges(s);
    CHECK_EQ(typeFor(changes, "u1"), Rename);
    CHECK_EQ(typeFor(changes, "u2"), Create);
}

TEST(pullSameNames) {
    // Two synced playlists and one of the user's, all with one name.
    const std::string name = "TIDAL » C";
    PullSnapshot s = guidSnapshot({remote("u1", "C"), remote("u2", "C")}, {{"u1", name}, {"u2", name}},
                                  {{"u1", {"1"}}, {"u2", {"2"}}},
                                  {local(G3, name, {"9"}), local(G2, name, {"2"}), local(G1, name, {"0"})},
                                  {{"u1", name}, {"u2", name}}, {{"u1", G1}, {"u2", G2}});
    Changes changes = pullChanges(s);
    CHECK_EQ(changeFor(changes, "u1").playlistGuid, G1);
    CHECK_EQ(typeFor(changes, "u1"), Update);
    CHECK_EQ(changeFor(changes, "u2").playlistGuid, G2);
    CHECK_EQ(typeFor(changes, "u2"), Unchanged);
    CHECK_EQ(countOfOthers(changes), 2);

    // One goes away on TIDAL: exactly that one is deleted.
    s.playlists = {remote("u2", "C")};
    changes = pullChanges(s);
    const SyncChange d = changeFor(changes, "u1");
    CHECK_EQ(d.type, Delete);
    CHECK_EQ(d.playlistGuid, G1);
    CHECK_EQ(countOfOthers(changes), 2);
}

TEST(goneFromTidal) {
    const TextMap names = {{"u1", "TIDAL » Chill"}}, guids = {{"u1", G1}};
    PullSnapshot s = guidSnapshot({}, {}, {}, {local(G1, "TIDAL » Chill", {"1", "2"})}, names, guids);
    SyncChange c = changeFor(pullChanges(s), "u1");
    CHECK_EQ(c.type, Delete);
    CHECK_EQ(c.playlistGuid, G1);
    CHECK_EQ(c.tracksRemoved, 2);

    // Renamed by the user: kept
    s = guidSnapshot({}, {}, {}, {local(G1, "TIDAL » Mine", {"1"})}, names, guids);
    const SyncReport report{pullChanges(s)};
    c = changeFor(report.changes, "u1");
    CHECK_EQ(c.type, Unlink);
    CHECK_EQ(c.playlistName, "TIDAL » Mine");
    CHECK(report.count(Unlink) == 1 && report.count(Delete) == 0);
    CHECK_EQ(report.summary(), "1 no longer synced, 1 unchanged");

    // The GUID is gone; a playlist that has the name isn't the entry's.
    s = guidSnapshot({}, {}, {}, {local(G2, "TIDAL » Chill", {"1"})}, names, guids);
    CHECK_EQ(countOfOthers(pullChanges(s)), 0);
}

TEST(localPlaylistDeleted) {
    const std::vector<LocalPlaylist> none, namesake = {local(G2, "TIDAL » Chill", {"9"})};
    for (const auto &locals : {none, namesake}) {
        const Changes changes = pullChanges(guidSnapshot({remote("u1", "Chill")}, {{"u1", "TIDAL » Chill"}}, {{"u1", {"1"}}},
                                                         locals, {{"u1", "TIDAL » Chill"}}, {{"u1", G1}}));
        CHECK_EQ(typeFor(changes, "u1"), Create);
        CHECK(!changeFor(changes, "u1").playlistGuid);
        CHECK_EQ(countOfOthers(changes), 1);   // a playlist with the name is left alone
    }
}

TEST(adoptGuids) {
    const TextMap names = {{"u1", "TIDAL » Chill"}};
    const std::string chill = "TIDAL » Chill";
    CHECK_EQ(adoptedMap({local(G2, "TIDAL » Other", {})}, names, {}).size(), 0);
    CHECK_EQ(textIn(adoptedMap({local(G1, chill, {})}, names, {}), "u1"), G1);
    CHECK_EQ(adoptedMap({local(G1, chill, {}), local(G2, chill, {})}, names, {}).size(), 0);
    CHECK_EQ(adoptedMap({local({}, chill, {})}, names, {}).size(), 0);
    CHECK_EQ(textIn(adoptedMap({local(G2, chill, {})}, names, {{"u1", G1}}), "u1"), G1);   // a GUID is kept
    CHECK_EQ(adoptedMap({local(G1, chill, {})}, {{"u1", chill}, {"u2", chill}}, {}).size(), 0);
    CHECK(!textIn(adoptedMap({local(G2, chill, {})}, {{"u1", chill}, {"u2", "TIDAL » Old"}}, {{"u2", G2}}), "u1"));

    // Not adopted, gone from TIDAL: no match and two matches never delete.
    const std::vector<LocalPlaylist> none = {local(G2, "TIDAL » Other", {})};
    const std::vector<LocalPlaylist> two = {local(G1, chill, {}), local(G2, chill, {})};
    for (const auto &locals : {none, two}) CHECK_EQ(countOfOthers(pullChanges(guidSnapshot({}, {}, {}, locals, names, {}))), 0);
    CHECK_EQ(typeFor(pullChanges(guidSnapshot({}, {}, {}, {local(G1, chill, {})}, names, {})), "u1"), Delete);

    // Still on TIDAL: none is created, two are left alone.
    const auto onTidal = [&](const std::vector<LocalPlaylist> &locals, const TextMap &guids) {
        return guidSnapshot({remote("u1", "Chill")}, {{"u1", chill}}, {{"u1", {"1"}}}, locals, names, guids);
    };
    CHECK_EQ(typeFor(pullChanges(onTidal(none, {})), "u1"), Create);
    CHECK_EQ(typeFor(pullChanges(onTidal(two, {})), "u1"), Skip);

    // A map with GUIDs on a host without them goes by name.
    PullSnapshot s = onTidal({}, {{"u1", G1}});
    s.localPlaylists = {local({}, chill, {"1"})};
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Unchanged);
}

static SyncMap mapWith(const TextMap &names, const TextMap &guids) {
    SyncMap map;
    for (const auto &[uuid, name] : names) map.setName(name, textIn(guids, uuid), uuid);
    return map;
}

TEST(linkAtPreview) {
    const std::string name = "TIDAL » Chill";
    const std::vector<LocalPlaylist> one = {local(G1, name, {})}, two = {local(G1, name, {}), local(G2, name, {})};

    SyncMap map;
    CHECK(linkLocalPlaylists(one, {{"u1", name}}, map));
    CHECK(map.entries().uuidToGuid == TextMap({{"u1", G1}}) && map.entries().uuidToName == TextMap({{"u1", name}}));
    CHECK(!linkLocalPlaylists(one, {{"u1", name}}, map));   // nothing more to save

    map = {};
    CHECK(!linkLocalPlaylists(two, {{"u1", name}}, map));
    CHECK(!linkLocalPlaylists(one, {{"u1", name}, {"u2", name}}, map));
    CHECK(!linkLocalPlaylists(one, {}, map));
    CHECK_EQ(map.entries().uuidToName.size(), 0);
    map = mapWith({{"u2", name}}, {{"u2", G1}});
    CHECK(!linkLocalPlaylists(one, {{"u1", name}}, map));   // belongs to another entry
    map = mapWith({{"u2", name}, {"u3", name}}, {});
    CHECK(!linkLocalPlaylists(one, {{"u1", name}}, map));   // other entries claim the name
    map = {};
    CHECK(!linkLocalPlaylists({local(G1, favoriteTracksName(), {})}, {{"u1", favoriteTracksName()}}, map));

    // Moved, then a crash before the save: the name is the one sync gave.
    map = mapWith({{"u1", "TIDAL » Old"}}, {{"u1", G1}});
    CHECK(linkLocalPlaylists(one, {{"u1", name}}, map));
    CHECK(map.entries().uuidToName == TextMap({{"u1", name}}) && map.entries().uuidToGuid == TextMap({{"u1", G1}}));
    map = mapWith({{"u1", "TIDAL » Old"}}, {{"u1", G1}});
    CHECK(!linkLocalPlaylists(one, {{"u1", "TIDAL » Else"}}, map));   // a user's name is not
}

TEST(pullUnclearNames) {
    const std::string name = "TIDAL » C";
    const ListOf<Playlist> both = {remote("u1", "C"), remote("u2", "C")};
    const TextMap targets = {{"u1", name}, {"u2", name}}, onlyFirst = {{"u1", name}}, nothing;
    const IdsByKey remoteIds = {{"u1", {"1"}}, {"u2", {"2"}}};
    const std::vector<LocalPlaylist> one = {local(G1, name, {"1"})};

    // Two TIDAL playlists and one local playlist, with and without entries.
    for (const TextMap &names : {nothing, onlyFirst, targets}) {
        const Changes changes = pullChanges(guidSnapshot(both, targets, remoteIds, one, names, {}));
        CHECK(std::ranges::count(changes, MaybeText(G1), &SyncChange::playlistGuid) <= 1);
        CHECK_EQ(ofType(changes, Update).size(), 0);
        CHECK_EQ(ofType(changes, Delete).size(), 0);
    }
    CHECK_EQ(ofType(pullChanges(guidSnapshot(both, targets, remoteIds, one, targets, {})), Skip).size(), 2);

    // Two entries with the name, one of them retitled: whose it is stays open.
    const Changes changes = pullChanges(guidSnapshot({remote("u1", "D"), remote("u2", "C")}, {{"u1", "TIDAL » D"}, {"u2", name}},
                                                     remoteIds, one, targets, {}));
    CHECK_EQ(typeFor(changes, "u2"), Skip);
    CHECK_EQ(typeFor(changes, "u1"), Create);

    // Two local playlists have the old name: neither is moved.
    PullSnapshot s = guidSnapshot({remote("u1", "D")}, {{"u1", "TIDAL » D"}}, {{"u1", {"1"}}},
                                  {local(G1, name, {}), local(G2, name, {})}, onlyFirst, {});
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Skip);

    // Favorite tracks under a name that two playlists have.
    s = guidSnapshot({}, {}, {}, {local(G1, favoriteTracksName(), {"1"})}, {}, {});
    const SyncReport report{pullChanges(s)};
    CHECK_EQ(report.changes.at(0).type, Skip);
    CHECK_EQ(report.count(Skip), 1);
    CHECK_EQ(report.summary(), "1 skipped");
}

TEST(otherRows) {
    const TextMap names = {{"u1", "TIDAL » Chill"}};
    PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, names, {{"u1", {"1", "2"}}}, {local(G1, "TIDAL » Chill", {"1", "9"})},
                                  names, {{"u1", G1}});
    s.localPlaylists[0].otherRowCount = 3;
    SyncChange c = changeFor(pullChanges(s), "u1");
    CHECK(c.type == Update && c.tracksAdded == 1);
    CHECK_EQ(c.tracksRemoved, 4);   // a TIDAL track and three other rows go
    s.nameByUuid = {{"u1", "TIDAL » F » Chill"}};
    c = changeFor(pullChanges(s), "u1");
    CHECK(c.type == Rename && c.tracksRemoved == 4);

    s.localPlaylists[0].trackIds = setOf({"1", "2"});
    c = changeFor(pullChanges(s), "u1");
    CHECK(c.type == Rename && c.tracksAdded == 0 && c.tracksRemoved == 0);   // a pure rename keeps them
    s.nameByUuid = names;
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Unchanged);
}

TEST(emptyOnTidal) {
    const std::string name = "TIDAL » Chill";
    const TextMap mapped = {{"u1", name}}, unmapped;
    // Mapped, moved, and an unlinked leftover that is linked by its name.
    for (const std::string &target : {name, std::string("TIDAL » F » Chill")}) {
        for (const TextMap &names : {mapped, unmapped}) {
            const LocalPlaylist playlist = local(G1, name, {"1", "2"});
            SyncMap map = mapWith(names, {});
            linkLocalPlaylists({playlist}, {{"u1", target}}, map);
            const PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, {{"u1", target}}, {{"u1", {}}}, {playlist},
                                                map.entries().uuidToName, map.entries().uuidToGuid);
            const Changes changes = pullChanges(s);
            for (const SyncChange &c : changes) CHECK(c.type != Update && c.type != Delete && c.type != Rename);
            if (map.entries().uuidToGuid.empty()) continue;
            CHECK_EQ(reasonFor(changes, "u1"), SyncSkipReason::EmptyOnTidal);
        }
    }
    // Rows that are no TIDAL track count as well; an empty one stays unchanged.
    LocalPlaylist files = local(G1, name, {});
    files.itemCount = files.otherRowCount = 2;
    PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, mapped, {{"u1", {}}}, {files}, mapped, {});
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Skip);
    s = guidSnapshot({remote("u1", "Chill")}, mapped, {{"u1", {}}}, {local(G1, name, {})}, mapped, {});
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Unchanged);
    // Favorite tracks too.
    s.localPlaylists = {local(GF, favoriteTracksName(), {"1"})};
    CHECK_EQ(reasonFor(pullChanges(s), kFavoriteTracksKey), SyncSkipReason::EmptyOnTidal);
}

TEST(filesByIsrc) {
    CHECK_EQ(comparableIsrc(" us-abc-12-34567 "), "USABC1234567");
    CHECK(!comparableIsrc(" - ") && !comparableIsrc(""));
    CHECK(!comparableIsrc("USABC12\xFF" "34567"));   // not UTF-8
    const ListOf<Track> remoteTracks = {track("1", "USABC1234567"), track("2", "us-abc-12-34567"), track("3")};
    CHECK(trackIdsByIsrc(remoteTracks) == TextMap({{"USABC1234567", "1"}}));

    const TextMap names = {{"u1", "TIDAL » Chill"}};
    PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, names, {}, {local(G1, "TIDAL » Chill", {"3"})}, names, {});
    s.localPlaylists[0].otherRowCount = 1;
    s.localPlaylists[0].otherRowIsrcs = {"USABC1234567"};
    s.tracksByUuid = {{"u1", {track("1", "US-ABC-12-34567"), track("3")}}};
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Unchanged);   // an own file with the ISRC is the track

    s.localPlaylists[0].otherRowCount = 3;
    s.localPlaylists[0].otherRowIsrcs = {"USABC1234567", "GBXYZ0000001"};
    s.tracksByUuid = {{"u1", {track("1", "USABC1234567"), track("3"), track("4")}}};
    const SyncChange c = changeFor(pullChanges(s), "u1");
    CHECK(c.type == Update && c.tracksAdded == 1);
    CHECK_EQ(c.tracksRemoved, 2);   // the rows with neither
}

TEST(createOfSameTracks) {
    // Renamed before it had a GUID: the entry still has the old name.
    const TextMap names = {{"u1", "TIDAL » Chill"}}, nothing;
    const std::vector<LocalPlaylist> locals = {local(G1, "Mine", {"2", "1"}), local(G2, "Short", {"1"})};
    for (const TextMap &entries : {names, nothing}) {
        PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, names, {{"u1", {"1", "2"}}}, locals, entries, {});
        CHECK(localPlaylistsToDiff(s) == std::vector<std::size_t>{0});   // read when it can have the tracks
        CHECK_EQ(reasonFor(pullChanges(s), "u1"), SyncSkipReason::SameTracks);
        s.localPlaylists[0].trackIds.reset();
        CHECK_EQ(typeFor(pullChanges(s), "u1"), Create);
    }
    // One that belongs to another entry doesn't count.
    const PullSnapshot s = guidSnapshot({remote("u1", "Chill"), remote("u2", "Mine")}, {{"u1", "TIDAL » Chill"}, {"u2", "TIDAL » Mine"}},
                                        {{"u1", {"1", "2"}}, {"u2", {"1", "2"}}}, locals, {{"u2", "TIDAL » Mine"}}, {{"u2", G1}});
    CHECK_EQ(typeFor(pullChanges(s), "u1"), Create);

    // Push: the same the other way round.
    const ListOf<Playlist> onTidal = {remote("u1", "Chill"), remote("u2", "Linked"), remote("u3", "Other")};
    const std::vector<LocalPlaylist> here = {local(G1, "TIDAL » Mine", {"1", "2"}), local(G2, "TIDAL » Linked", {})};
    const TextMap uuidToName = {{"u1", "TIDAL » Chill"}, {"u2", "TIDAL » Linked"}};
    const SyncEntries entries = {uuidToName, inverted(uuidToName), {{"u2", G2}}};
    CHECK(unlinkedPlaylists(onTidal, here, entries) == std::vector<std::size_t>({0, 2}));
    const auto pushed = [&](const Ids &remoteIds) { return pushChanges(here, entries, {}, onTidal, {tracks(remoteIds)}); };
    CHECK_EQ(reasonNamed(pushed({"2", "1"}), "TIDAL » Mine"), SyncSkipReason::SameTracks);
    CHECK_EQ(typeNamed(pushed({"1"}), "TIDAL » Mine"), Create);
    CHECK_EQ(typeNamed(pushed({}), "TIDAL » Mine"), Create);
}

TEST(explained) {
    const std::string name = "TIDAL » Chill";
    const TextMap names = {{"u1", name}};
    const auto isExplained = [&](const std::vector<LocalPlaylist> &locals, const TextMap &entries, TextSet failed = {}) {
        PullSnapshot s = guidSnapshot({remote("u1", "Chill")}, names, {{"u1", {"1"}}}, locals, entries, {});
        s.failedUuids = std::move(failed);
        return isEveryPlaylistExplained(s, pullChanges(s));
    };
    CHECK(isExplained({local(G1, name, {"1"})}, names));
    CHECK(!isExplained({}, {}));                       // to be created
    CHECK(!isExplained({}, {}, {"u1"}));               // not read
    CHECK(isExplained({local(G1, "Mine", {"1"})}, {}));   // skipped with a reason
}

TEST(keptPlaylist) {
    const std::string name = "TIDAL » Mine";
    SyncMap map = mapWith({{"u1", "TIDAL » Chill"}}, {{"u1", G1}});
    map.unlink("u1");
    const Changes changes = pushChanges({local(G1, name, {"1"}), local(G2, "TIDAL » New", {"2"})}, map.entries(),
                                        map.keptGuids(), {}, {});
    CHECK_EQ(reasonNamed(changes, name), SyncSkipReason::NoLongerSynced);
    CHECK_EQ(typeNamed(changes, "TIDAL » New"), Create);
}

TEST(unread) {
    PullSnapshot s = guidSnapshot({}, {}, {}, {}, {}, {});
    CHECK_EQ(unreadCount(s), 0);
    s.failedUuids = {"u1"};
    s.favoriteTracksFailed = true;
    s.favoriteAlbumsFailed = true;
    CHECK_EQ(unreadCount(s), 3);
}

TEST(emptyAlbumIsFilled) {
    const std::string key = "__favalbum_7__", name = "TIDAL » Favorite Albums » LP";
    for (const MaybeText &own : {MaybeText(G1), MaybeText()}) {
        PullSnapshot s = guidSnapshot({}, {}, {}, {}, {{key, name}}, own ? TextMap({{key, *own}}) : TextMap());
        s.favoriteAlbums = {album("7", "LP", 3)};
        s.localPlaylists = {local(own, name, {})};
        const SyncChange c = changeFor(pullChanges(s), key);
        CHECK(c.type == Update && c.tracksAdded == 3);
        s.localPlaylists = {local(own, name, {"1"})};
        CHECK_EQ(typeFor(pullChanges(s), key), Unchanged);
    }
}

TEST(favoriteTracksBySet) {
    PullSnapshot s = guidSnapshot({}, {}, {}, {}, {}, {});
    s.localPlaylists = {local(GF, favoriteTracksName(), {"1", "2"})};
    s.favoriteTracks = tracks({"2", "3"});
    CHECK(localPlaylistsToDiff(s) == std::vector<std::size_t>{0});
    SyncChange c = changeFor(pullChanges(s), kFavoriteTracksKey);
    CHECK_EQ(c.type, Update);   // same count, other tracks
    CHECK(c.tracksAdded == 1 && c.tracksRemoved == 1);
    s.favoriteTracks = tracks({"2", "1"});
    CHECK_EQ(typeFor(pullChanges(s), kFavoriteTracksKey), Unchanged);
    s.localPlaylists = {local(G1, "Other", {})};
    c = changeFor(pullChanges(s), kFavoriteTracksKey);
    CHECK(c.type == Create && c.tracksAdded == 2);
}

TEST(mayReplace) {
    const Ids requested = {"1", "2", "3"};
    CHECK(mayReplaceTracks({"1", "9"}, requested, requested));
    CHECK(mayReplaceTracks({"1", "9"}, {"1", "2"}, requested));    // a new one is missing
    CHECK(!mayReplaceTracks({"1", "9"}, {"2", "3"}, requested));   // one it has is missing
    CHECK(!mayReplaceTracks({}, {}, requested));
}

TEST(favoritesByGuid) {
    const std::string favorites(kFavoriteTracksKey), key = "__favalbum_7__";
    const TextMap names = {{favorites, "TIDAL » Favorite Tracks"}, {key, "TIDAL » Favorite Albums » LP"}};
    PullSnapshot s = guidSnapshot({}, {}, {}, {}, names, {{favorites, G1}, {key, G2}});
    s.localPlaylists = {local(G1, "Loved", {"1"}), local(G2, "My LP", {"1"})};
    s.favoriteTracks = tracks({"1", "2"});
    s.favoriteAlbums = {album("7", "LP", 3)};
    Changes changes = pullChanges(s);
    CHECK_EQ(changes.size(), 2);
    CHECK_EQ(typeFor(changes, favorites), Update);
    CHECK_EQ(changeFor(changes, favorites).playlistName, "Loved");
    CHECK_EQ(changeFor(changes, favorites).playlistGuid, G1);
    CHECK_EQ(typeFor(changes, key), Unchanged);

    // Unfavorited: the renamed one stays, the other is deleted.
    s.favoriteAlbums = {};
    CHECK_EQ(typeFor(pullChanges(s), key), Unlink);
    s.favoriteAlbumsFailed = true;
    CHECK(!forUuid(pullChanges(s), key));
    s.favoriteAlbumsFailed = false;
    s.localPlaylists = {local(G1, "Loved", {"1"}), local(G2, "TIDAL » Favorite Albums » LP", {})};
    CHECK_EQ(typeFor(pullChanges(s), key), Delete);

    // Retitled on TIDAL: the name sync gave follows.
    s.favoriteAlbums = {album("7", "LP (Deluxe)")};
    const SyncChange c = changeFor(pullChanges(s), key);
    CHECK_EQ(c.type, Rename);
    CHECK(c.tracksAdded == 0 && c.tracksRemoved == 0);

    // Deleted locally: created again, as by name.
    s.localPlaylists = {local(G3, "Other", {})};
    changes = pullChanges(s);
    CHECK_EQ(typeFor(changes, favorites), Create);
    CHECK_EQ(typeFor(changes, key), Create);
}

static Changes push(const std::vector<LocalPlaylist> &locals, const TextMap &names, const TextMap &guids, const Ids &known) {
    ListOf<Playlist> playlists;
    for (const std::string &uuid : known) playlists.push_back(remote(uuid, "On TIDAL"));
    return pushChanges(locals, {names, inverted(names), adoptedMap(locals, names, guids)}, {}, playlists, {});
}

TEST(pushByGuid) {
    const std::string chill = "TIDAL » Chill";
    const TextMap names = {{"u1", chill}}, guids = {{"u1", G1}};
    for (const char *mine : {"TIDAL » Mine", "Mine", "TIDAL » Favorite Tracks 2"}) {
        const Changes changes = push({local(G1, mine, {"1"})}, names, guids, {"u1"});
        CHECK_EQ(changes.size(), 1);
        CHECK_EQ(changes.at(0).type, Update);
        CHECK_EQ(changes.at(0).tidalUuid, "u1");
        CHECK_EQ(changes.at(0).playlistGuid, G1);
    }

    // A second playlist with the synced name, before and after a rename.
    for (const char *own : {"TIDAL » Chill", "TIDAL » Mine"}) {
        const Changes changes = push({local(G2, chill, {"9"}), local(G1, own, {"1"})}, names, guids, {"u1"});
        CHECK_EQ(changes.size(), 1);
        CHECK_EQ(changes.at(0).playlistGuid, G1);
    }
    CHECK_EQ(push({local(G2, chill, {"9"})}, names, guids, {"u1"}).size(), 0);

    // Not migrated: one match, two matches, a host without GUIDs.
    CHECK_EQ(push({local(G1, chill, {})}, names, {}, {"u1"}).at(0).tidalUuid, "u1");
    for (const bool hasGuids : {true, false}) {
        const Changes changes = push({local(hasGuids ? MaybeText(G1) : std::nullopt, chill, {}),
                                      local(hasGuids ? MaybeText(G2) : std::nullopt, chill, {})}, names, {}, {"u1"});
        CHECK_EQ(changes.size(), 2);
        CHECK_EQ(ofType(changes, Skip).size(), 2);   // neither is pushed by guess
    }
    // Two entries with one name.
    Changes changes = push({local(G1, chill, {})}, {{"u1", chill}, {"u2", chill}}, {}, {"u1", "u2"});
    CHECK(changes.size() == 1 && changes[0].type == Skip);

    // TIDAL has the title, but no entry knows that playlist.
    changes = push({local(G1, "TIDAL » On TIDAL", {})}, {}, {}, {"u1"});
    CHECK(changes.size() == 1 && changes[0].type == Skip);

    // Unknown to the map -> create; gone from TIDAL -> create under a TIDAL name only.
    changes = push({local(G2, "TIDAL » New", {"1"})}, names, guids, {"u1"});
    CHECK_EQ(changes.at(0).type, Create);
    CHECK_EQ(changes.at(0).playlistGuid, G2);
    CHECK_EQ(push({local(G1, "TIDAL » Mine", {"1"})}, names, guids, {}).at(0).type, Create);
    CHECK_EQ(push({local(G1, "Mine", {"1"})}, names, guids, {}).size(), 0);

    // Favorites never push, whatever they are called.
    const std::string favorites(kFavoriteTracksKey), key = "__favalbum_7__";
    CHECK_EQ(push({local(G1, "TIDAL » Loved", {}), local(G2, "TIDAL » My LP", {})},
                  {{favorites, "TIDAL » Favorite Tracks"}, {key, "TIDAL » Favorite Albums » LP"}}, {{favorites, G1}, {key, G2}}, {})
                 .size(), 0);
}
