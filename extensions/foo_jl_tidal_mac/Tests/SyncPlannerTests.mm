//
//  SyncPlannerTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for playlist-sync planning: naming round-trip, folder-path
//  building, pull/push change decisions, and track-ID diffing.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalSyncPlanner.h"
#import "../src/Core/TidalSyncMap.h"
#include "TestHarness.h"

typedef JLTidalSyncPlanner Planner;

static JLTidalTrack *track(NSString *trackID) {
    return [[JLTidalTrack alloc] initWithDictionary:@{@"id": trackID, @"title": trackID}];
}

static NSArray<JLTidalTrack *> *tracks(NSArray<NSString *> *ids) {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *i in ids) [result addObject:track(i)];
    return result;
}

static void testNaming(void) {
    CHECK_STREQ([Planner foobarNameForTitle:@"Chill" folderPath:nil],
                @"TIDAL » Chill", "no folder");
    CHECK_STREQ([Planner foobarNameForTitle:@"Chill" folderPath:@"Moods"],
                @"TIDAL » Moods » Chill", "one folder");
    CHECK_STREQ([Planner foobarNameForTitle:@"Chill" folderPath:@"Moods » Evening"],
                @"TIDAL » Moods » Evening » Chill", "nested folder path");

    CHECK([Planner isTidalSyncedName:@"TIDAL » Chill"], "synced name recognized");
    CHECK(![Planner isTidalSyncedName:@"TIDALX » Chill"], "wrong prefix rejected");
    CHECK(![Planner isTidalSyncedName:@"TIDAL"], "bare prefix without delimiter rejected");
    CHECK(![Planner isTidalSyncedName:@"My Playlist"], "unrelated name rejected");

    CHECK_STREQ([Planner tidalTitleFromFoobarName:@"TIDAL » Moods » Evening » Chill"],
                @"Chill", "title is last component");
    CHECK([Planner tidalTitleFromFoobarName:@"Not Synced"] == nil, "non-synced -> nil");

    // Round-trip
    NSString *name = [Planner foobarNameForTitle:@"My Mix" folderPath:@"A » B"];
    CHECK_STREQ([Planner tidalTitleFromFoobarName:name], @"My Mix", "name round-trips");

    CHECK_STREQ([Planner favoriteTracksName], @"TIDAL » Favorite Tracks", "favorites name");
    CHECK_STREQ([Planner favoriteAlbumNameForTitle:@"OK Computer"],
                @"TIDAL » Favorite Albums » OK Computer", "favorite album name");

    CHECK_STREQ([Planner favoriteAlbumKeyForAlbumID:@"42"], @"__favalbum_42__", "album key");
    CHECK_STREQ([Planner albumIDFromFavoriteAlbumKey:@"__favalbum_42__"], @"42", "album key round-trip");
}

static void testFolderPaths(void) {
    // The shape JLTidalFolderTreeWalker builds: one folder per listing, with
    // subfolders and playlists attached as each folder is listed.
    JLTidalPlaylistFolder *root = [[JLTidalPlaylistFolder alloc] initWithFolderID:@"f1" name:@"Moods"];
    JLTidalPlaylistFolder *evening = [[JLTidalPlaylistFolder alloc] initWithFolderID:@"f2" name:@"Evening"];
    [evening.playlistUUIDs addObject:@"pl-deep"];
    [root.subfolders addObject:evening];
    [root.playlistUUIDs addObject:@"pl-top"];

    NSDictionary *paths = [Planner folderPathsForFolders:@[root]];
    CHECK_STREQ(paths[@"f1"], @"Moods", "root folder path");
    CHECK_STREQ(paths[@"f2"], @"Moods » Evening", "nested folder path");

    NSDictionary *playlistPaths = [Planner playlistFolderPathsForFolders:@[root] folderPaths:paths];
    CHECK_STREQ(playlistPaths[@"pl-top"], @"Moods", "playlist in root folder");
    CHECK_STREQ(playlistPaths[@"pl-deep"], @"Moods » Evening", "playlist in nested folder");
}

static void testPullChanges(void) {
    NSArray *tidal = tracks(@[@"1", @"2", @"3"]);

    // Absent foobar playlist -> Create with full count
    JLTidalSyncChange *c = [Planner pullChangeForName:@"TIDAL » X" uuid:@"u1"
                                          tidalTracks:tidal foobarTrackIDs:nil];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeCreate, "absent -> create");
    CHECK_EQ(c.tracksAdded, (NSInteger)3, "create adds all tracks");
    CHECK_STREQ(c.tidalUUID, @"u1", "uuid carried");

    // Identical sets -> Unchanged
    c = [Planner pullChangeForName:@"TIDAL » X" uuid:@"u1"
                       tidalTracks:tidal
                    foobarTrackIDs:[NSSet setWithArray:@[@"1", @"2", @"3"]]];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeUnchanged, "same sets -> unchanged");

    // Divergent sets -> Update with add/remove counts
    c = [Planner pullChangeForName:@"TIDAL » X" uuid:@"u1"
                       tidalTracks:tidal
                    foobarTrackIDs:[NSSet setWithArray:@[@"2", @"9", @"10"]]];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeUpdate, "diff -> update");
    CHECK_EQ(c.tracksAdded, (NSInteger)2, "adds 1,3 -> 2 tracks");
    CHECK_EQ(c.tracksRemoved, (NSInteger)2, "removes 9,10 -> 2 tracks");
}

static void testFavoritesChanges(void) {
    JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:@{
        @"id": @7, @"title": @"LP", @"numberOfTracks": @11}];
    JLTidalSyncChange *c = [Planner favoriteAlbumPullChangeForAlbum:album exists:NO];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeCreate, "absent album -> create");
    CHECK_EQ(c.tracksAdded, (NSInteger)11, "album track count");
    CHECK_STREQ(c.tidalUUID, @"__favalbum_7__", "album key as uuid");
    CHECK_STREQ(c.playlistName, @"TIDAL » Favorite Albums » LP", "album playlist name");

    c = [Planner favoriteAlbumPullChangeForAlbum:album exists:YES];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeUnchanged, "existing album -> unchanged");
}

static void testPushPlanning(void) {
    CHECK([Planner shouldSkipPushForName:@"My Playlist"], "non-synced skipped");
    CHECK([Planner shouldSkipPushForName:@"TIDAL » Favorite Tracks"], "favorite tracks skipped");
    CHECK([Planner shouldSkipPushForName:@"TIDAL » Favorite Albums » X"], "favorite albums skipped");
    CHECK(![Planner shouldSkipPushForName:@"TIDAL » Mix"], "regular synced name pushes");

    NSSet *known = [NSSet setWithArray:@[@"u1", @"u2"]];

    JLTidalSyncChange *c = [Planner pushChangeForName:@"TIDAL » Mix" uuid:nil
                                      knownTidalUUIDs:known itemCount:12];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeCreate, "no mapping -> create");
    CHECK_EQ(c.tracksAdded, (NSInteger)12, "create carries item count");
    CHECK(c.tidalUUID == nil, "create has no uuid");

    c = [Planner pushChangeForName:@"TIDAL » Mix" uuid:@"gone"
                   knownTidalUUIDs:known itemCount:12];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeCreate, "uuid deleted on Tidal -> create");

    c = [Planner pushChangeForName:@"TIDAL » Mix" uuid:@"u1"
                   knownTidalUUIDs:known itemCount:12];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeUpdate, "known uuid -> update");
    CHECK_STREQ(c.tidalUUID, @"u1", "update carries uuid");
}

static void testTrackIDDiff(void) {
    NSArray *tidal = tracks(@[@"1", @"2"]);
    NSArray *toAdd = [Planner trackIDsToAddFromLocalIDs:@[@"1", @"2", @"3", @"4"] tidalTracks:tidal];
    NSSet *added = [NSSet setWithArray:toAdd];
    CHECK_EQ(added.count, (NSUInteger)2, "two new tracks");
    CHECK([added containsObject:@"3"] && [added containsObject:@"4"], "3 and 4 are new");

    CHECK_EQ([Planner trackIDsToAddFromLocalIDs:@[@"1"] tidalTracks:tidal].count, (NSUInteger)0,
             "subset adds nothing");
    CHECK_EQ([Planner trackIDsToAddFromLocalIDs:@[] tidalTracks:tidal].count, (NSUInteger)0,
             "empty local adds nothing");
}

#pragma mark - Pull plan with Moves

static JLTidalPlaylist *remote(NSString *uuid, NSString *title) {
    return [[JLTidalPlaylist alloc] initWithDictionary:@{@"uuid": uuid, @"title": title}];
}

static NSSet<NSString *> *ids(NSArray<NSString *> *list) {
    return [NSSet setWithArray:list];
}

static JLTidalLocalPlaylist *localPlaylist(NSString *guid, NSString *name, NSArray<NSString *> *trackIDs) {
    JLTidalLocalPlaylist *playlist = [[JLTidalLocalPlaylist alloc] initWithIndex:0 playlistGUID:guid name:name
                                                                       itemCount:(NSInteger)trackIDs.count];
    playlist.trackIDs = ids(trackIDs);
    return playlist;
}

// Favorites present and unchanged, so tests see only the playlists they set up.
static JLTidalPullSnapshot *snapshotWith(NSArray<JLTidalPlaylist *> *playlists,
                                         NSDictionary<NSString *, NSString *> *nameByUUID,
                                         NSDictionary<NSString *, NSArray<NSString *> *> *remoteTrackIDs,
                                         NSDictionary<NSString *, NSArray<NSString *> *> *localTrackIDs) {
    JLTidalPullSnapshot *s = [[JLTidalPullSnapshot alloc] init];
    s.playlists = playlists;
    s.nameByUUID = nameByUUID;
    NSMutableDictionary *byUUID = [NSMutableDictionary dictionary];
    for (NSString *uuid in remoteTrackIDs) byUUID[uuid] = tracks(remoteTrackIDs[uuid]);
    s.tracksByUUID = byUUID;
    // No GUIDs: the plan by name, as on a host without them.
    NSMutableArray *local = [NSMutableArray arrayWithObject:localPlaylist(nil, [Planner favoriteTracksName], @[])];
    for (NSString *name in localTrackIDs) {
        [local addObject:localPlaylist(nil, name, localTrackIDs[name])];
    }
    s.localPlaylists = local;
    return s;
}

static NSArray<JLTidalSyncChange *> *ofType(NSArray<JLTidalSyncChange *> *changes, JLTidalSyncChangeType type) {
    NSMutableArray *result = [NSMutableArray array];
    for (JLTidalSyncChange *c in changes) if (c.changeType == type) [result addObject:c];
    return result;
}

static JLTidalSyncChange *named(NSArray<JLTidalSyncChange *> *changes, NSString *name) {
    for (JLTidalSyncChange *c in changes) if ([c.playlistName isEqualToString:name]) return c;
    return nil;
}

static void testMoveCandidate(void) {
    CHECK_STREQ([Planner moveCandidateForTargetName:@"TIDAL » Moods » Chill" title:@"Chill"
                                         mappedName:@"TIDAL » Chill"],
                @"TIDAL » Chill", "mapped name differing from the target");
    CHECK_STREQ([Planner moveCandidateForTargetName:@"TIDAL » Moods » Chill" title:@"Chill"
                                         mappedName:nil],
                @"TIDAL » Chill", "no mapping -> flat legacy name, if the tracks match too");
    CHECK_STREQ([Planner moveCandidateForTargetName:@"TIDAL » Moods » Chill" title:@"Chill"
                                         mappedName:@"TIDAL » Moods » Chill"],
                @"TIDAL » Chill", "mapping equal to the target -> flat legacy name, if the tracks match too");
    CHECK_STREQ([Planner moveCandidateForTargetName:@"TIDAL » New" title:@"New"
                                         mappedName:@"TIDAL » Old"],
                @"TIDAL » Old", "renamed on TIDAL at the root");
    CHECK([Planner moveCandidateForTargetName:@"TIDAL » Chill" title:@"Chill" mappedName:nil] == nil,
          "root playlist without mapping has no candidate");
    CHECK([Planner moveCandidateForTargetName:@"TIDAL » Chill" title:@"Chill"
                                   mappedName:@"TIDAL » Chill"] == nil,
          "root playlist mapped to its own name has no candidate");

    CHECK([Planner isFavoritesName:@"TIDAL » Favorite Tracks"], "favorite tracks is a favorites name");
    CHECK([Planner isFavoritesName:@"TIDAL » Favorite Albums » LP"], "album is a favorites name");
    CHECK(![Planner isFavoritesName:@"TIDAL » Chill"], "regular name is not");
}

static void testMovePlanned(void) {
    JLTidalPullSnapshot *s = snapshotWith(@[remote(@"u1", @"Chill")],
                                          @{@"u1": @"TIDAL » Moods » Chill"},
                                          @{@"u1": @[@"1", @"2", @"3"]},
                                          @{@"TIDAL » Chill": @[@"1", @"2"]});
    s.uuidToName = @{@"u1": @"TIDAL » Chill"};
    s.nameToUUID = @{@"TIDAL » Chill": @"u1"};
    NSArray *changes = [Planner pullChangesForSnapshot:s];

    NSArray *moves = ofType(changes, JLTidalSyncChangeTypeRename);
    CHECK_EQ(moves.count, (NSUInteger)1, "one move, got %lu", (unsigned long)moves.count);
    JLTidalSyncChange *m = moves.firstObject;
    CHECK_STREQ(m.previousName, @"TIDAL » Chill", "old name");
    CHECK_STREQ(m.playlistName, @"TIDAL » Moods » Chill", "new name");
    CHECK_STREQ(m.tidalUUID, @"u1", "uuid carried");
    CHECK_EQ(m.tracksAdded, (NSInteger)1, "diff against the old playlist: +1");
    CHECK_EQ(m.tracksRemoved, (NSInteger)0, "diff against the old playlist: -0");
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeCreate).count, (NSUInteger)0, "no create");
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeDelete).count, (NSUInteger)0, "old name is not deleted");

    // Without any mapping the flat legacy name is the candidate, but only a
    // playlist with the same tracks is the synced one.
    s.uuidToName = @{};
    s.nameToUUID = @{};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "other tracks: not renamed");
    CHECK(named(changes, @"TIDAL » Moods » Chill").changeType == JLTidalSyncChangeTypeCreate, "but created");
    CHECK(named(changes, @"TIDAL » Chill") == nil, "and the user's own is left alone");
    s.localPlaylists = @[localPlaylist(nil, @"TIDAL » Chill", @[@"3", @"2", @"1"])];
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)1, "same tracks: legacy name moves");
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeDelete).count, (NSUInteger)0, "and is not deleted");
}

static void testMoveIdenticalTracks(void) {
    JLTidalPullSnapshot *s = snapshotWith(@[remote(@"u1", @"Chill")],
                                          @{@"u1": @"TIDAL » Moods » Chill"},
                                          @{@"u1": @[@"1", @"2"]},
                                          @{@"TIDAL » Chill": @[@"2", @"1"]});
    JLTidalSyncChange *m = ofType([Planner pullChangesForSnapshot:s], JLTidalSyncChangeTypeRename).firstObject;
    CHECK(m != nil, "move planned");
    CHECK(m.tracksAdded == 0 && m.tracksRemoved == 0, "identical set -> pure rename");
}

static void testMoveFromMappedName(void) {
    // Renamed on TIDAL, still at the root: the map remembers the old name.
    JLTidalPullSnapshot *s = snapshotWith(@[remote(@"u1", @"New")],
                                          @{@"u1": @"TIDAL » New"},
                                          @{@"u1": @[@"1"]},
                                          @{@"TIDAL » Old": @[@"1"]});
    s.uuidToName = @{@"u1": @"TIDAL » Old"};
    s.nameToUUID = @{@"TIDAL » Old": @"u1"};
    JLTidalSyncChange *m = ofType([Planner pullChangesForSnapshot:s], JLTidalSyncChangeTypeRename).firstObject;
    CHECK_STREQ(m.previousName, @"TIDAL » Old", "renamed from the mapped name");
    CHECK_STREQ(m.playlistName, @"TIDAL » New", "to the new title");

    // Without the mapping a root rename cannot be recognised, but
    // the same tracks are not pulled into a second playlist.
    s.uuidToName = @{};
    s.nameToUUID = @{};
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "no candidate, no move");
    CHECK(named(changes, @"TIDAL » New").skipReason == JLTidalSyncSkipReasonSameTracks, "same tracks -> skip");
    s.tracksByUUID = @{@"u1": tracks(@[@"1", @"2"])};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK(named(changes, @"TIDAL » New").changeType == JLTidalSyncChangeTypeCreate, "other tracks -> create");
    CHECK(named(changes, @"TIDAL » Old") == nil, "a playlist without a map entry is not deleted");
}

static void testMoveCollisions(void) {
    // Target already exists locally: Update or Unchanged, as today.
    JLTidalPullSnapshot *s = snapshotWith(@[remote(@"u1", @"Chill")],
                                          @{@"u1": @"TIDAL » Moods » Chill"},
                                          @{@"u1": @[@"1"]},
                                          @{@"TIDAL » Chill": @[@"1"], @"TIDAL » Moods » Chill": @[@"1"]});
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "target exists -> no move");
    CHECK(named(changes, @"TIDAL » Moods » Chill").changeType == JLTidalSyncChangeTypeUnchanged,
          "target exists -> unchanged");

    // Two remote "X" in different folders both fall back to "TIDAL » X".
    s = snapshotWith(@[remote(@"u1", @"X"), remote(@"u2", @"X")],
                     @{@"u1": @"TIDAL » A » X", @"u2": @"TIDAL » B » X"},
                     @{@"u1": @[@"1"], @"u2": @[@"2"]},
                     @{@"TIDAL » X": @[@"1"]});
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "two claimants -> no move");
    CHECK(named(changes, @"TIDAL » A » X").skipReason == JLTidalSyncSkipReasonSameTracks, "the one it has the tracks of is skipped");
    CHECK(named(changes, @"TIDAL » B » X").changeType == JLTidalSyncChangeTypeCreate, "the other is created as before");

    // Candidate mapped to another UUID.
    s = snapshotWith(@[remote(@"u1", @"Chill")],
                     @{@"u1": @"TIDAL » Moods » Chill"},
                     @{@"u1": @[@"1"]},
                     @{@"TIDAL » Chill": @[@"1"]});
    s.nameToUUID = @{@"TIDAL » Chill": @"u9"};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "candidate owned by another uuid");
    CHECK(named(changes, @"TIDAL » Moods » Chill").changeType == JLTidalSyncChangeTypeCreate, "-> create");

    // Favorites names are never moved.
    s = snapshotWith(@[remote(@"u1", @"Favorite Tracks")],
                     @{@"u1": @"TIDAL » Moods » Favorite Tracks"},
                     @{@"u1": @[@"1"]},
                     @{});
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "favorite tracks never moves");
    CHECK(named(changes, @"TIDAL » Favorite Tracks").changeType == JLTidalSyncChangeTypeUnchanged,
          "favorites untouched");

    s = snapshotWith(@[remote(@"u1", @"LP")],
                     @{@"u1": @"TIDAL » Moods » LP"},
                     @{@"u1": @[@"1"]},
                     @{@"TIDAL » Favorite Albums » LP": @[@"1"]});
    s.uuidToName = @{@"u1": @"TIDAL » Favorite Albums » LP"};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "favorite album never moves");

    // Candidate is another remote playlist's target: that one keeps it.
    s = snapshotWith(@[remote(@"u1", @"X"), remote(@"u2", @"X")],
                     @{@"u1": @"TIDAL » F » X", @"u2": @"TIDAL » X"},
                     @{@"u1": @[@"1"], @"u2": @[@"2"]},
                     @{@"TIDAL » X": @[@"1"]});
    s.uuidToName = @{@"u1": @"TIDAL » X"};
    s.nameToUUID = @{@"TIDAL » X": @"u1"};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "candidate is a target -> no move");
    CHECK(named(changes, @"TIDAL » X").changeType == JLTidalSyncChangeTypeUpdate, "root playlist updates it");
    CHECK(named(changes, @"TIDAL » F » X").changeType == JLTidalSyncChangeTypeCreate, "folder one is created");

    // Two remote playlists with the same new target never both move there.
    s = snapshotWith(@[remote(@"u1", @"C"), remote(@"u2", @"C")],
                     @{@"u1": @"TIDAL » F » C", @"u2": @"TIDAL » F » C"},
                     @{@"u1": @[@"1"], @"u2": @[@"2"]},
                     @{@"TIDAL » A": @[@"1"], @"TIDAL » B": @[@"2"]});
    s.uuidToName = @{@"u1": @"TIDAL » A", @"u2": @"TIDAL » B"};
    s.nameToUUID = @{@"TIDAL » A": @"u1", @"TIDAL » B": @"u2"};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "shared target -> no move");
}

static void testDeleteDetection(void) {
    JLTidalPullSnapshot *s = snapshotWith(@[remote(@"u1", @"Chill")],
                                          @{@"u1": @"TIDAL » Moods » Chill"},
                                          @{@"u1": @[@"1"]},
                                          @{@"TIDAL » Chill": @[@"1"], @"TIDAL » Gone": @[@"7", @"8"],
                                            @"My List": @[]});
    s.nameToUUID = @{@"TIDAL » Gone": @"u-gone"};
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    NSArray *deletes = ofType(changes, JLTidalSyncChangeTypeDelete);
    CHECK_EQ(deletes.count, (NSUInteger)1, "only the stale TIDAL playlist, got %lu", (unsigned long)deletes.count);
    JLTidalSyncChange *d = deletes.firstObject;
    CHECK_STREQ(d.playlistName, @"TIDAL » Gone", "stale playlist deleted");
    CHECK_EQ(d.tracksRemoved, (NSInteger)2, "delete reports its item count");
    CHECK_STREQ(d.tidalUUID, @"u-gone", "delete carries the mapped uuid");
    CHECK(named(changes, @"TIDAL » Chill") == nil, "consumed name has no change of its own");
}

static void testFailedFetchProtectsCandidates(void) {
    // u1's track fetch failed. u2 (fetched) is also called "Chill" and would
    // fall back to the same flat name.
    JLTidalPullSnapshot *s = snapshotWith(@[remote(@"u1", @"Chill"), remote(@"u2", @"Chill")],
                                          @{@"u1": @"TIDAL » Moods » Chill", @"u2": @"TIDAL » Other » Chill"},
                                          @{@"u2": @[@"5"]},
                                          @{@"TIDAL » Chill": @[@"1"], @"TIDAL » Chill Old": @[@"1"]});
    s.failedUUIDs = [NSSet setWithObject:@"u1"];
    s.uuidToName = @{@"u1": @"TIDAL » Chill Old"};
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeDelete).count, (NSUInteger)0,
             "neither the mapped nor the flat name of a failed playlist is deleted");
    CHECK(named(changes, @"TIDAL » Moods » Chill") == nil, "failed playlist is not planned");
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0,
             "a name a failed playlist may own is not taken by a move");
    CHECK(named(changes, @"TIDAL » Other » Chill").changeType == JLTidalSyncChangeTypeCreate,
          "the fetched one is created instead");
}

static void testFavoritesInPlan(void) {
    JLTidalAlbum *lp = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @7, @"title": @"LP", @"numberOfTracks": @3}];
    JLTidalPullSnapshot *s = snapshotWith(@[], @{}, @{}, @{@"TIDAL » Favorite Albums » Old LP": @[]});
    s.favoriteTracks = tracks(@[@"1", @"2"]);
    s.favoriteAlbums = @[lp];
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK(named(changes, @"TIDAL » Favorite Albums » Old LP") == nil, "album without a map entry is not deleted");
    s.uuidToName = @{@"__favalbum_6__": @"TIDAL » Favorite Albums » Old LP"};
    s.nameToUUID = @{@"TIDAL » Favorite Albums » Old LP": @"__favalbum_6__"};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK(named(changes, @"TIDAL » Favorite Tracks").changeType == JLTidalSyncChangeTypeUpdate,
          "favorite tracks count differs -> update");
    CHECK(named(changes, @"TIDAL » Favorite Albums » LP").changeType == JLTidalSyncChangeTypeCreate,
          "new favorite album -> create");
    CHECK(named(changes, @"TIDAL » Favorite Albums » Old LP").changeType == JLTidalSyncChangeTypeDelete,
          "unfavorited album -> delete");

    s.favoriteTracksFailed = YES;
    s.favoriteAlbumsFailed = YES;
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(changes.count, (NSUInteger)0, "failed favorites fetches plan nothing and delete nothing, got %lu",
             (unsigned long)changes.count);
}

#pragma mark - Playlists by GUID

static NSString * const G1 = @"11111111-1111-1111-1111-111111111111";
static NSString * const G2 = @"22222222-2222-2222-2222-222222222222";
static NSString * const G3 = @"33333333-3333-3333-3333-333333333333";
static NSString * const GF = @"FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF";

static NSDictionary *inverted(NSDictionary<NSString *, NSString *> *map) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *key in map) result[map[key]] = key;
    return result;
}

// As the orchestration does: GUIDs are adopted by name before planning.
static NSDictionary *adoptedMap(NSArray<JLTidalLocalPlaylist *> *local, NSDictionary *uuidToName, NSDictionary *guids) {
    NSMutableDictionary *merged = [guids mutableCopy];
    [merged addEntriesFromDictionary:[Planner playlistGUIDsToAdoptFrom:local uuidToName:uuidToName
                                                            nameToUUID:inverted(uuidToName) uuidToGUID:guids
                                                           wantedNames:@{}]];
    return merged;
}

static JLTidalPullSnapshot *guidSnapshot(NSArray<JLTidalPlaylist *> *playlists,
                                         NSDictionary<NSString *, NSString *> *nameByUUID,
                                         NSDictionary<NSString *, NSArray<NSString *> *> *remoteTrackIDs,
                                         NSArray<JLTidalLocalPlaylist *> *local,
                                         NSDictionary<NSString *, NSString *> *uuidToName,
                                         NSDictionary<NSString *, NSString *> *uuidToGUID) {
    JLTidalPullSnapshot *s = snapshotWith(playlists, nameByUUID, remoteTrackIDs, @{});
    s.localPlaylists = [local arrayByAddingObject:localPlaylist(GF, [Planner favoriteTracksName], @[])];
    s.uuidToName = uuidToName;
    s.nameToUUID = inverted(uuidToName);
    s.uuidToGUID = adoptedMap(s.localPlaylists, uuidToName, uuidToGUID);
    return s;
}

static JLTidalSyncChange *forUUID(NSArray<JLTidalSyncChange *> *changes, NSString *uuid) {
    JLTidalSyncChange *found = nil;
    for (JLTidalSyncChange *c in changes) {
        if (![c.tidalUUID isEqualToString:uuid]) continue;
        CHECK(found == nil, "one change per playlist");
        found = c;
    }
    return found;
}

// Everything but the favorites, which guidSnapshot keeps unchanged.
static NSUInteger countOfOthers(NSArray<JLTidalSyncChange *> *changes) {
    NSUInteger count = 0;
    for (JLTidalSyncChange *c in changes) if (![c.tidalUUID isEqualToString:[Planner favoriteTracksKey]]) count++;
    return count;
}

static void testPullOfRenamed(void) {
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    NSDictionary *guids = @{@"u1": G1};
    // {the target, what the test is}
    NSArray *targets = @[@[@"TIDAL » Chill", @"same name on TIDAL"],
                         @[@"TIDAL » Calm", @"renamed on TIDAL as well"],
                         @[@"TIDAL » Moods » Chill", @"moved to a folder"]];
    for (NSArray *t in targets) {
        const char *what = [t[1] UTF8String];
        for (NSString *mine in @[@"TIDAL » Mine", @"Mine"]) {
            JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": t[0]}, @{@"u1": @[@"1", @"2"]},
                                                  @[localPlaylist(G1, mine, @[@"1"])], names, guids);
            NSArray *toDiff = [Planner localPlaylistsToDiffForSnapshot:s];
            CHECK(toDiff.count == 1 && toDiff.firstObject == s.localPlaylists[0], "%s: its tracks are read", what);

            NSArray *changes = [Planner pullChangesForSnapshot:s];
            JLTidalSyncChange *c = forUUID(changes, @"u1");
            CHECK_EQ(countOfOthers(changes), (NSUInteger)1, "%s: nothing else planned", what);
            CHECK(c.changeType == JLTidalSyncChangeTypeUpdate, "%s: updated", what);
            CHECK_STREQ(c.playlistName, mine, "%s: under the user's name", what);
            CHECK_STREQ(c.playlistGUID, G1, "%s: by GUID", what);
            CHECK_EQ(c.tracksAdded, (NSInteger)1, "%s: one new track", what);

            s.localPlaylists[0].trackIDs = ids(@[@"1", @"2"]);
            changes = [Planner pullChangesForSnapshot:s];
            CHECK(forUUID(changes, @"u1").changeType == JLTidalSyncChangeTypeUnchanged, "%s: unchanged", what);
            CHECK_EQ(countOfOthers(changes), (NSUInteger)1, "%s: unchanged, nothing else", what);
        }
    }

    // Track fetch failed: nothing at all.
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{},
                                          @[localPlaylist(G1, @"TIDAL » Mine", @[@"1"])], names, guids);
    s.failedUUIDs = [NSSet setWithObject:@"u1"];
    CHECK_EQ(countOfOthers([Planner pullChangesForSnapshot:s]), (NSUInteger)0, "failed fetch plans nothing");
}

static void testPullMoveByGUID(void) {
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Calm")], @{@"u1": @"TIDAL » Moods » Calm"},
                                          @{@"u1": @[@"1"]}, @[localPlaylist(G1, @"TIDAL » Chill", @[@"1"])],
                                          names, @{@"u1": G1});
    JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeRename, "the name sync gave follows TIDAL");
    CHECK_STREQ(c.previousName, @"TIDAL » Chill", "from");
    CHECK_STREQ(c.playlistName, @"TIDAL » Moods » Calm", "to");
    CHECK_STREQ(c.playlistGUID, G1, "by GUID");
    CHECK(c.tracksAdded == 0 && c.tracksRemoved == 0, "pure rename");

    // The new name is taken: it keeps the old one and still gets its tracks.
    s = guidSnapshot(@[remote(@"u1", @"Calm")], @{@"u1": @"TIDAL » Calm"}, @{@"u1": @[@"1", @"2"]},
                     @[localPlaylist(G2, @"TIDAL » Calm", @[@"9"]), localPlaylist(G1, @"TIDAL » Chill", @[@"1"])],
                     names, @{@"u1": G1});
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    c = forUUID(changes, @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeUpdate, "name taken -> update");
    CHECK_STREQ(c.playlistGUID, G1, "its own playlist, not the one with the name");
    CHECK_EQ(countOfOthers(changes), (NSUInteger)1, "the other playlist is left alone");

    // Another TIDAL playlist now has the old name and gets a playlist of its own.
    s = guidSnapshot(@[remote(@"u2", @"X"), remote(@"u1", @"X")],
                     @{@"u1": @"TIDAL » F » X", @"u2": @"TIDAL » X"}, @{@"u1": @[@"1"], @"u2": @[@"2"]},
                     @[localPlaylist(G1, @"TIDAL » X", @[@"1"])], @{@"u1": @"TIDAL » X"}, @{@"u1": G1});
    changes = [Planner pullChangesForSnapshot:s];
    CHECK(forUUID(changes, @"u1").changeType == JLTidalSyncChangeTypeRename, "the synced one moves");
    CHECK(forUUID(changes, @"u2").changeType == JLTidalSyncChangeTypeCreate, "the new one is created");
}

static void testPullSameNames(void) {
    // Two synced playlists and one of the user's, all with one name.
    NSString *name = @"TIDAL » C";
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"C"), remote(@"u2", @"C")], @{@"u1": name, @"u2": name},
                                          @{@"u1": @[@"1"], @"u2": @[@"2"]},
                                          @[localPlaylist(G3, name, @[@"9"]), localPlaylist(G2, name, @[@"2"]),
                                            localPlaylist(G1, name, @[@"0"])],
                                          @{@"u1": name, @"u2": name}, @{@"u1": G1, @"u2": G2});
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK_STREQ(forUUID(changes, @"u1").playlistGUID, G1, "first by GUID");
    CHECK(forUUID(changes, @"u1").changeType == JLTidalSyncChangeTypeUpdate, "first compared with its own tracks");
    CHECK_STREQ(forUUID(changes, @"u2").playlistGUID, G2, "second by GUID");
    CHECK(forUUID(changes, @"u2").changeType == JLTidalSyncChangeTypeUnchanged, "second compared with its own tracks");
    CHECK_EQ(countOfOthers(changes), (NSUInteger)2, "the third is left alone");

    // One goes away on TIDAL: exactly that one is deleted.
    s.playlists = @[remote(@"u2", @"C")];
    changes = [Planner pullChangesForSnapshot:s];
    JLTidalSyncChange *d = forUUID(changes, @"u1");
    CHECK(d.changeType == JLTidalSyncChangeTypeDelete, "gone -> delete");
    CHECK_STREQ(d.playlistGUID, G1, "the deleted one is its own");
    CHECK_EQ(countOfOthers(changes), (NSUInteger)2, "no other delete");
}

static void testGoneFromTidal(void) {
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    NSDictionary *guids = @{@"u1": G1};
    JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, @[localPlaylist(G1, @"TIDAL » Chill", @[@"1", @"2"])], names, guids);
    JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeDelete, "not renamed -> delete");
    CHECK_STREQ(c.playlistGUID, G1, "by GUID");
    CHECK_EQ(c.tracksRemoved, (NSInteger)2, "with its item count");

    s = guidSnapshot(@[], @{}, @{}, @[localPlaylist(G1, @"TIDAL » Mine", @[@"1"])], names, guids);
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    c = forUUID(changes, @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeUnlink, "renamed by the user -> kept");
    CHECK_STREQ(c.playlistName, @"TIDAL » Mine", "named in the preview");
    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:changes];
    CHECK(report.totalUnlinked == 1 && report.totalDeleted == 0, "counted apart from deletes");
    CHECK_STREQ([report summary], @"1 no longer synced, 1 unchanged", "summary");

    // The GUID is gone; a playlist that has the name isn't the entry's.
    s = guidSnapshot(@[], @{}, @{}, @[localPlaylist(G2, @"TIDAL » Chill", @[@"1"])], names, guids);
    CHECK_EQ(countOfOthers([Planner pullChangesForSnapshot:s]), (NSUInteger)0, "unresolved entry -> no delete");
}

static void testLocalPlaylistDeleted(void) {
    NSArray *noPlaylist = @[];
    NSArray *namesake = @[localPlaylist(G2, @"TIDAL » Chill", @[@"9"])];
    for (NSArray *local in @[noPlaylist, namesake]) {
        JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]},
                                              local, @{@"u1": @"TIDAL » Chill"}, @{@"u1": G1});
        NSArray *changes = [Planner pullChangesForSnapshot:s];
        CHECK(forUUID(changes, @"u1").changeType == JLTidalSyncChangeTypeCreate, "missing GUID -> create");
        CHECK(forUUID(changes, @"u1").playlistGUID == nil, "create names no local playlist");
        CHECK_EQ(countOfOthers(changes), (NSUInteger)1, "a playlist with the name is left alone");
    }
}

static void testAdoptGUIDs(void) {
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    CHECK_EQ(adoptedMap(@[localPlaylist(G2, @"TIDAL » Other", @[])], names, @{}).count, (NSUInteger)0, "no match");
    CHECK_STREQ(adoptedMap(@[localPlaylist(G1, @"TIDAL » Chill", @[])], names, @{})[@"u1"], G1, "one match");
    CHECK_EQ(adoptedMap(@[localPlaylist(G1, @"TIDAL » Chill", @[]), localPlaylist(G2, @"TIDAL » Chill", @[])],
                        names, @{}).count, (NSUInteger)0, "two matches");
    CHECK_EQ(adoptedMap(@[localPlaylist(nil, @"TIDAL » Chill", @[])], names, @{}).count, (NSUInteger)0, "host without GUIDs");
    CHECK_STREQ(adoptedMap(@[localPlaylist(G2, @"TIDAL » Chill", @[])], names, @{@"u1": G1})[@"u1"], G1, "a GUID is kept");
    CHECK_EQ(adoptedMap(@[localPlaylist(G1, @"TIDAL » Chill", @[])],
                        @{@"u1": @"TIDAL » Chill", @"u2": @"TIDAL » Chill"}, @{}).count, (NSUInteger)0,
             "two entries with one name");
    CHECK(adoptedMap(@[localPlaylist(G2, @"TIDAL » Chill", @[])],
                     @{@"u1": @"TIDAL » Chill", @"u2": @"TIDAL » Old"}, @{@"u2": G2})[@"u1"] == nil,
          "the playlist belongs to another entry");

    // Not adopted, gone from TIDAL: no match and two matches never delete.
    NSArray *none = @[localPlaylist(G2, @"TIDAL » Other", @[])];
    NSArray *two = @[localPlaylist(G1, @"TIDAL » Chill", @[]), localPlaylist(G2, @"TIDAL » Chill", @[])];
    for (NSArray *local in @[none, two]) {
        JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, local, names, @{});
        CHECK_EQ(countOfOthers([Planner pullChangesForSnapshot:s]), (NSUInteger)0, "ambiguous entry -> no delete");
    }
    JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, @[localPlaylist(G1, @"TIDAL » Chill", @[])], names, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeDelete, "one match -> delete");

    // Still on TIDAL: none is created, two are left alone.
    s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]}, none, names, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeCreate, "no match -> create");
    s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]}, two, names, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeSkip, "two matches -> skip");

    // A map with GUIDs on a host without them goes by name.
    s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]}, @[], names, @{@"u1": G1});
    s.localPlaylists = @[localPlaylist(nil, @"TIDAL » Chill", @[@"1"])];
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeUnchanged,
          "host without GUIDs -> by name");
}

static JLTidalSyncMap *mapWith(NSDictionary<NSString *, NSString *> *names, NSDictionary<NSString *, NSString *> *guids) {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    for (NSString *uuid in names) [map setName:names[uuid] playlistGUID:guids[uuid] forUUID:uuid];
    return map;
}

static void testLinkAtPreview(void) {
    NSString *name = @"TIDAL » Chill";
    NSArray *one = @[localPlaylist(G1, name, @[])];
    NSArray *two = @[localPlaylist(G1, name, @[]), localPlaylist(G2, name, @[])];

    JLTidalSyncMap *map = mapWith(@{}, @{});
    CHECK([Planner linkLocalPlaylists:one wantedNames:@{@"u1": name} inMap:map], "no entry, one match: linked");
    CHECK([map.uuidToGUID isEqual:@{@"u1": G1}] && [map.uuidToName isEqual:@{@"u1": name}], "with GUID and name");
    CHECK(![Planner linkLocalPlaylists:one wantedNames:@{@"u1": name} inMap:map], "nothing more to save");

    map = mapWith(@{}, @{});
    CHECK(![Planner linkLocalPlaylists:two wantedNames:@{@"u1": name} inMap:map], "two local matches");
    CHECK(![Planner linkLocalPlaylists:one wantedNames:(@{@"u1": name, @"u2": name}) inMap:map], "two on TIDAL");
    CHECK(![Planner linkLocalPlaylists:one wantedNames:@{} inMap:map], "not on TIDAL");
    CHECK_EQ(map.uuidToName.count, (NSUInteger)0, "no entry made");
    map = mapWith(@{@"u2": name}, @{@"u2": G1});
    CHECK(![Planner linkLocalPlaylists:one wantedNames:@{@"u1": name} inMap:map], "belongs to another entry");
    map = mapWith(@{@"u2": name, @"u3": name}, @{});
    CHECK(![Planner linkLocalPlaylists:one wantedNames:@{@"u1": name} inMap:map], "other entries claim the name");
    map = mapWith(@{}, @{});
    CHECK(![Planner linkLocalPlaylists:@[localPlaylist(G1, [Planner favoriteTracksName], @[])]
                           wantedNames:@{@"u1": [Planner favoriteTracksName]} inMap:map], "a favorites name");

    // Moved, then a crash before the save: the name is the one sync gave.
    map = mapWith(@{@"u1": @"TIDAL » Old"}, @{@"u1": G1});
    CHECK([Planner linkLocalPlaylists:one wantedNames:@{@"u1": name} inMap:map], "the target name is recorded");
    CHECK([map.uuidToName isEqual:@{@"u1": name}] && [map.uuidToGUID isEqual:@{@"u1": G1}], "as the given one");
    map = mapWith(@{@"u1": @"TIDAL » Old"}, @{@"u1": G1});
    CHECK(![Planner linkLocalPlaylists:one wantedNames:@{@"u1": @"TIDAL » Else"} inMap:map], "a user's name is not");
}

static void testPullUnclearNames(void) {
    NSString *name = @"TIDAL » C";
    NSArray *both = @[remote(@"u1", @"C"), remote(@"u2", @"C")];
    NSDictionary *targets = @{@"u1": name, @"u2": name};
    NSDictionary *remoteIDs = @{@"u1": @[@"1"], @"u2": @[@"2"]};
    NSArray *one = @[localPlaylist(G1, name, @[@"1"])];

    // Two TIDAL playlists and one local playlist, with and without entries.
    for (NSDictionary *names in @[@{}, @{@"u1": name}, targets]) {
        JLTidalPullSnapshot *s = guidSnapshot(both, targets, remoteIDs, one, names, @{});
        NSArray *changes = [Planner pullChangesForSnapshot:s];
        NSUInteger users = 0;
        for (JLTidalSyncChange *c in changes) if ([c.playlistGUID isEqualToString:G1]) users++;
        CHECK(users <= 1, "one local playlist serves at most one");
        CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeUpdate).count, (NSUInteger)0, "nothing is overwritten");
        CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeDelete).count, (NSUInteger)0, "or deleted");
    }
    JLTidalPullSnapshot *s = guidSnapshot(both, targets, remoteIDs, one, targets, @{});
    CHECK_EQ(ofType([Planner pullChangesForSnapshot:s], JLTidalSyncChangeTypeSkip).count, (NSUInteger)2, "both skipped");

    // Two entries with the name, one of them retitled: whose it is stays open.
    s = guidSnapshot(@[remote(@"u1", @"D"), remote(@"u2", @"C")], @{@"u1": @"TIDAL » D", @"u2": name}, remoteIDs,
                     one, targets, @{});
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK(forUUID(changes, @"u2").changeType == JLTidalSyncChangeTypeSkip, "shared entry name -> skip");
    CHECK(forUUID(changes, @"u1").changeType == JLTidalSyncChangeTypeCreate, "the retitled one is created");

    // Two local playlists have the old name: neither is moved.
    s = guidSnapshot(@[remote(@"u1", @"D")], @{@"u1": @"TIDAL » D"}, @{@"u1": @[@"1"]},
                     @[localPlaylist(G1, name, @[]), localPlaylist(G2, name, @[])], @{@"u1": name}, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeSkip, "old name twice -> skip");

    // Favorite tracks under a name that two playlists have.
    s = guidSnapshot(@[], @{}, @{}, @[localPlaylist(G1, [Planner favoriteTracksName], @[@"1"])], @{}, @{});
    CHECK([Planner pullChangesForSnapshot:s].firstObject.changeType == JLTidalSyncChangeTypeSkip, "favorites -> skip");

    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:[Planner pullChangesForSnapshot:s]];
    CHECK_EQ(report.totalSkipped, (NSInteger)1, "skips are counted");
    CHECK_STREQ([report summary], @"1 skipped", "and in the summary");
}

static void testOtherRows(void) {
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    JLTidalLocalPlaylist *local = localPlaylist(G1, @"TIDAL » Chill", @[@"1", @"9"]);
    local.otherRowCount = 3;
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"},
                                          @{@"u1": @[@"1", @"2"]}, @[local], names, @{@"u1": G1});
    JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeUpdate && c.tracksAdded == 1, "update");
    CHECK_EQ(c.tracksRemoved, (NSInteger)4, "a TIDAL track and three other rows go");
    s.nameByUUID = @{@"u1": @"TIDAL » F » Chill"};
    c = forUUID([Planner pullChangesForSnapshot:s], @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeRename && c.tracksRemoved == 4, "a move with new tracks too");

    local.trackIDs = ids(@[@"1", @"2"]);
    c = forUUID([Planner pullChangesForSnapshot:s], @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeRename && c.tracksAdded == 0 && c.tracksRemoved == 0,
          "a pure rename keeps them");
    s.nameByUUID = names;
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeUnchanged,
          "other rows alone change nothing");
}

static JLTidalTrack *trackWithISRC(NSString *trackID, NSString *isrc) {
    return [[JLTidalTrack alloc] initWithDictionary:@{@"id": trackID, @"title": trackID, @"isrc": isrc}];
}

static void testEmptyOnTidal(void) {
    NSString *name = @"TIDAL » Chill";
    // Mapped, moved, and an unlinked leftover that is linked by its name.
    for (NSString *target in @[name, @"TIDAL » F » Chill"]) {
        for (NSDictionary *names in @[@{@"u1": name}, @{}]) {
            JLTidalLocalPlaylist *local = localPlaylist(G1, name, @[@"1", @"2"]);
            JLTidalSyncMap *map = mapWith(names, @{});
            [Planner linkLocalPlaylists:@[local] wantedNames:@{@"u1": target} inMap:map];
            JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": target}, @{@"u1": @[]},
                                                  @[local], map.uuidToName, map.uuidToGUID);
            for (JLTidalSyncChange *c in [Planner pullChangesForSnapshot:s]) {
                CHECK(c.changeType != JLTidalSyncChangeTypeUpdate && c.changeType != JLTidalSyncChangeTypeDelete &&
                      c.changeType != JLTidalSyncChangeTypeRename, "nothing is cleared, moved or deleted");
            }
            if (map.uuidToGUID.count == 0) continue;
            CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").skipReason == JLTidalSyncSkipReasonEmptyOnTidal,
                  "skipped, and the preview says why");
        }
    }
    // Rows that are no TIDAL track count as well; an empty one stays unchanged.
    JLTidalLocalPlaylist *files = [[JLTidalLocalPlaylist alloc] initWithIndex:0 playlistGUID:G1 name:name itemCount:2];
    files.trackIDs = [NSSet set];
    files.otherRowCount = 2;
    NSDictionary *names = @{@"u1": name};
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], names, @{@"u1": @[]}, @[files], names, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeSkip, "own files stay");
    s = guidSnapshot(@[remote(@"u1", @"Chill")], names, @{@"u1": @[]}, @[localPlaylist(G1, name, @[])], names, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeUnchanged, "both empty");
    // Favorite tracks too.
    s.localPlaylists = @[localPlaylist(GF, [Planner favoriteTracksName], @[@"1"])];
    CHECK(forUUID([Planner pullChangesForSnapshot:s], [Planner favoriteTracksKey]).skipReason ==
          JLTidalSyncSkipReasonEmptyOnTidal, "favorites stay");
}

static void testFilesByISRC(void) {
    CHECK_STREQ([Planner normalizedISRC:@" us-abc-12-34567 "], @"USABC1234567", "normalized");
    CHECK([Planner normalizedISRC:@" - "] == nil && [Planner normalizedISRC:nil] == nil, "nothing left");
    NSArray *remoteTracks = @[trackWithISRC(@"1", @"USABC1234567"), trackWithISRC(@"2", @"us-abc-12-34567"), track(@"3")];
    CHECK([[Planner trackIDsByISRCForTracks:remoteTracks] isEqual:@{@"USABC1234567": @"1"}], "the first track with it");

    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    JLTidalLocalPlaylist *local = localPlaylist(G1, @"TIDAL » Chill", @[@"3"]);
    local.otherRowCount = 1;
    local.otherRowISRCs = @[@"USABC1234567"];
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], names, @{}, @[local], names, @{});
    s.tracksByUUID = @{@"u1": @[trackWithISRC(@"1", @"US-ABC-12-34567"), track(@"3")]};
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeUnchanged,
          "an own file with the ISRC is the track");

    local.otherRowCount = 3;
    local.otherRowISRCs = @[@"USABC1234567", @"GBXYZ0000001"];
    s.tracksByUUID = @{@"u1": @[trackWithISRC(@"1", @"USABC1234567"), track(@"3"), track(@"4")]};
    JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], @"u1");
    CHECK(c.changeType == JLTidalSyncChangeTypeUpdate && c.tracksAdded == 1, "only the new track is added");
    CHECK_EQ(c.tracksRemoved, (NSInteger)2, "the rows with neither are removed");
}

static void testCreateOfSameTracks(void) {
    // Renamed before it had a GUID: the entry still has the old name.
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    JLTidalLocalPlaylist *renamed = localPlaylist(G1, @"Mine", @[@"2", @"1"]);
    NSArray *local = @[renamed, localPlaylist(G2, @"Short", @[@"1"])];
    for (NSDictionary *entries in @[names, @{}]) {
        JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill")], names, @{@"u1": @[@"1", @"2"]}, local, entries, @{});
        NSArray<JLTidalLocalPlaylist *> *toDiff = [Planner localPlaylistsToDiffForSnapshot:s];
        CHECK(toDiff.count == 1 && toDiff.firstObject == renamed, "read when it can have the tracks");
        CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").skipReason == JLTidalSyncSkipReasonSameTracks, "no copy");
        renamed.trackIDs = nil;
        CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeCreate, "unread -> create");
        renamed.trackIDs = ids(@[@"1", @"2"]);
    }
    // One that belongs to another entry doesn't count.
    JLTidalPullSnapshot *s = guidSnapshot(@[remote(@"u1", @"Chill"), remote(@"u2", @"Mine")],
                                          @{@"u1": @"TIDAL » Chill", @"u2": @"TIDAL » Mine"},
                                          @{@"u1": @[@"1", @"2"], @"u2": @[@"1", @"2"]}, local,
                                          @{@"u2": @"TIDAL » Mine"}, @{@"u2": G1});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeCreate, "synced with another");

    // Push: the same the other way round.
    NSArray<JLTidalPlaylist *> *onTidal = @[remote(@"u1", @"Chill"), remote(@"u2", @"Linked"), remote(@"u3", @"Other")];
    NSArray *here = @[localPlaylist(G1, @"TIDAL » Mine", @[@"1", @"2"]), localPlaylist(G2, @"TIDAL » Linked", @[])];
    NSDictionary *entries = @{@"u1": @"TIDAL » Chill", @"u2": @"TIDAL » Linked"};
    NSArray<JLTidalPlaylist *> *unlinked = [Planner unlinkedPlaylistsOf:onTidal localPlaylists:here uuidToName:entries
                                                             nameToUUID:inverted(entries) uuidToGUID:@{@"u2": G2}];
    CHECK(unlinked.count == 2 && unlinked[0] == onTidal[0] && unlinked[1] == onTidal[2], "those that lead nowhere here");
    NSArray *same = tracks(@[@"2", @"1"]);
    NSArray *other = tracks(@[@"1"]);
    for (NSArray *remoteTracks in @[same, other, @[]]) {
        NSArray *changes = [Planner pushChangesForLocalPlaylists:here uuidToName:entries nameToUUID:inverted(entries)
                                                      uuidToGUID:@{@"u2": G2} keptGUIDs:[NSSet set]
                                                  tidalPlaylists:onTidal unlinkedTracks:@[remoteTracks]];
        JLTidalSyncChange *c = named(changes, @"TIDAL » Mine");
        if (remoteTracks == same) CHECK(c.skipReason == JLTidalSyncSkipReasonSameTracks, "same tracks on TIDAL -> skip");
        else CHECK(c.changeType == JLTidalSyncChangeTypeCreate, "other tracks -> create");
    }
}

static void testExplained(void) {
    NSString *name = @"TIDAL » Chill";
    NSDictionary *names = @{@"u1": name};
    NSArray *remotes = @[remote(@"u1", @"Chill")];
    NSDictionary *remoteIDs = @{@"u1": @[@"1"]};
    JLTidalPullSnapshot *s = guidSnapshot(remotes, names, remoteIDs, @[localPlaylist(G1, name, @[@"1"])], names, @{});
    CHECK([Planner isEveryPlaylistOfSnapshot:s explainedByChanges:[Planner pullChangesForSnapshot:s]], "linked");
    s = guidSnapshot(remotes, names, remoteIDs, @[], @{}, @{});
    CHECK(![Planner isEveryPlaylistOfSnapshot:s explainedByChanges:[Planner pullChangesForSnapshot:s]], "to be created");
    s.failedUUIDs = [NSSet setWithObject:@"u1"];
    CHECK(![Planner isEveryPlaylistOfSnapshot:s explainedByChanges:[Planner pullChangesForSnapshot:s]], "not read");
    s = guidSnapshot(remotes, names, remoteIDs, @[localPlaylist(G1, @"Mine", @[@"1"])], @{}, @{});
    CHECK([Planner isEveryPlaylistOfSnapshot:s explainedByChanges:[Planner pullChangesForSnapshot:s]], "skipped with a reason");
}

static void testKeptPlaylist(void) {
    NSString *name = @"TIDAL » Mine";
    JLTidalSyncMap *map = mapWith(@{@"u1": @"TIDAL » Chill"}, @{@"u1": G1});
    [map unlinkUUID:@"u1"];
    CHECK(map.uuidToName.count == 0 && [map.keptGUIDs isEqual:[NSSet setWithObject:G1]], "the entry goes, the GUID is kept");
    NSData *data = [map archivedDataWithError:nil];
    NSSet *oldClasses = [NSSet setWithObjects:[NSDictionary class], [NSMutableDictionary class], [NSString class], nil];
    CHECK([NSKeyedUnarchiver unarchivedObjectOfClasses:oldClasses fromData:data error:nil] != nil, "an older build reads the file");
    map = [JLTidalSyncMap mapWithArchivedData:data error:nil];
    CHECK([map.keptGUIDs isEqual:[NSSet setWithObject:G1]], "round-trips");

    NSArray *local = @[localPlaylist(G1, name, @[@"1"]), localPlaylist(G2, @"TIDAL » New", @[@"2"])];
    NSArray *changes = [Planner pushChangesForLocalPlaylists:local uuidToName:map.uuidToName nameToUUID:map.nameToUUID
                                                  uuidToGUID:map.uuidToGUID keptGUIDs:map.keptGUIDs
                                              tidalPlaylists:@[] unlinkedTracks:@[]];
    CHECK(named(changes, name).skipReason == JLTidalSyncSkipReasonNoLongerSynced, "not created on TIDAL again");
    CHECK(named(changes, @"TIDAL » New").changeType == JLTidalSyncChangeTypeCreate, "another one is");

    [map setName:name playlistGUID:G1 forUUID:@"u2"];
    CHECK_EQ(map.keptGUIDs.count, (NSUInteger)0, "synced again");
}

static void testUnreadAndSkippedMessages(void) {
    JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, @[], @{}, @{});
    CHECK_EQ([Planner unreadCountForSnapshot:s], (NSInteger)0, "all read");
    s.failedUUIDs = [NSSet setWithObject:@"u1"];
    s.favoriteTracksFailed = YES;
    s.favoriteAlbumsFailed = YES;
    CHECK_EQ([Planner unreadCountForSnapshot:s], (NSInteger)3, "playlist, tracks, albums");

    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:@[]];
    CHECK_STREQ([report messageForNoChanges:@"Up to date"], @"Up to date", "nothing to add");
    report = [[JLTidalSyncReport alloc] initWithChanges:@[] unreadCount:3];
    CHECK_STREQ([report summary], @"No changes, 3 could not be read from TIDAL", "summary");
    NSString *message = [report messageForNoChanges:@"Up to date"];
    CHECK(![message containsString:@"Up to date"] && [message containsString:@"3 playlist"], "not called up to date");
    JLTidalSyncChange *skip = [[JLTidalSyncChange alloc] initSkipWithReason:JLTidalSyncSkipReasonEmptyOnTidal
                                                                       name:@"TIDAL » A" tidalUUID:@"u1"];
    report = [[JLTidalSyncReport alloc] initWithChanges:@[skip, skip]];
    message = [report messageForNoChanges:@"Up to date"];
    CHECK([message containsString:skip.skipDescription] && [message containsString:@"1 more"], "a skip and its reason");
}

static void testEmptyAlbumIsFilled(void) {
    JLTidalAlbum *lp = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @7, @"title": @"LP", @"numberOfTracks": @3}];
    NSString *key = @"__favalbum_7__";
    NSString *name = @"TIDAL » Favorite Albums » LP";
    for (NSString *guid in @[G1, @""]) {
        NSString *own = guid.length > 0 ? guid : nil;
        JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, @[], @{key: name}, own ? @{key: own} : @{});
        s.favoriteAlbums = @[lp];
        s.localPlaylists = @[localPlaylist(own, name, @[])];
        JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], key);
        CHECK(c.changeType == JLTidalSyncChangeTypeUpdate && c.tracksAdded == 3, "empty -> fetched again");
        s.localPlaylists = @[localPlaylist(own, name, @[@"1"])];
        CHECK(forUUID([Planner pullChangesForSnapshot:s], key).changeType == JLTidalSyncChangeTypeUnchanged, "with rows -> unchanged");
    }
}

static void testFavoriteTracksBySet(void) {
    JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, @[], @{}, @{});
    JLTidalLocalPlaylist *local = localPlaylist(GF, [Planner favoriteTracksName], @[@"1", @"2"]);
    s.localPlaylists = @[local];
    s.favoriteTracks = tracks(@[@"2", @"3"]);
    CHECK([[Planner localPlaylistsToDiffForSnapshot:s] containsObject:local], "its tracks are read");
    JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], [Planner favoriteTracksKey]);
    CHECK(c.changeType == JLTidalSyncChangeTypeUpdate, "same count, other tracks -> update");
    CHECK(c.tracksAdded == 1 && c.tracksRemoved == 1, "with the real counts");
    s.favoriteTracks = tracks(@[@"2", @"1"]);
    CHECK(forUUID([Planner pullChangesForSnapshot:s], [Planner favoriteTracksKey]).changeType ==
          JLTidalSyncChangeTypeUnchanged, "same set -> unchanged");
    s.localPlaylists = @[localPlaylist(G1, @"Other", @[])];
    c = forUUID([Planner pullChangesForSnapshot:s], [Planner favoriteTracksKey]);
    CHECK(c.changeType == JLTidalSyncChangeTypeCreate && c.tracksAdded == 2, "absent -> create");
}

static void testMayReplace(void) {
    NSArray *requested = @[@"1", @"2", @"3"];
    CHECK([Planner mayReplaceTrackIDs:ids(@[@"1", @"9"]) withDelivered:requested requested:requested], "all arrived");
    NSArray *withoutNew = @[@"1", @"2"];
    CHECK([Planner mayReplaceTrackIDs:ids(@[@"1", @"9"]) withDelivered:withoutNew requested:requested], "a new one is missing");
    NSArray *withoutHeld = @[@"2", @"3"];
    CHECK(![Planner mayReplaceTrackIDs:ids(@[@"1", @"9"]) withDelivered:withoutHeld requested:requested], "one it has is missing");
    CHECK(![Planner mayReplaceTrackIDs:ids(@[]) withDelivered:@[] requested:requested], "nothing arrived");
}

static void testFavoritesByGUID(void) {
    JLTidalAlbum *lp = [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @7, @"title": @"LP", @"numberOfTracks": @3}];
    NSString *favorites = [Planner favoriteTracksKey];
    NSString *album = @"__favalbum_7__";
    NSDictionary *names = @{favorites: @"TIDAL » Favorite Tracks", album: @"TIDAL » Favorite Albums » LP"};
    NSDictionary *guids = @{favorites: G1, album: G2};

    JLTidalPullSnapshot *s = guidSnapshot(@[], @{}, @{}, @[], names, guids);
    s.localPlaylists = @[localPlaylist(G1, @"Loved", @[@"1"]), localPlaylist(G2, @"My LP", @[@"1"])];
    s.favoriteTracks = tracks(@[@"1", @"2"]);
    s.favoriteAlbums = @[lp];
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(changes.count, (NSUInteger)2, "renamed favorites: nothing created or deleted");
    CHECK(forUUID(changes, favorites).changeType == JLTidalSyncChangeTypeUpdate, "renamed favorite tracks update");
    CHECK_STREQ(forUUID(changes, favorites).playlistName, @"Loved", "under the user's name");
    CHECK_STREQ(forUUID(changes, favorites).playlistGUID, G1, "by GUID");
    CHECK(forUUID(changes, album).changeType == JLTidalSyncChangeTypeUnchanged, "renamed album unchanged");

    // Unfavorited: the renamed one stays, the other is deleted.
    s.favoriteAlbums = @[];
    CHECK(forUUID([Planner pullChangesForSnapshot:s], album).changeType == JLTidalSyncChangeTypeUnlink, "renamed album kept");
    s.favoriteAlbumsFailed = YES;
    CHECK(forUUID([Planner pullChangesForSnapshot:s], album) == nil, "failed album list plans nothing");
    s.favoriteAlbumsFailed = NO;
    s.localPlaylists = @[localPlaylist(G1, @"Loved", @[@"1"]), localPlaylist(G2, @"TIDAL » Favorite Albums » LP", @[])];
    CHECK(forUUID([Planner pullChangesForSnapshot:s], album).changeType == JLTidalSyncChangeTypeDelete, "other album deleted");

    // Retitled on TIDAL: the name sync gave follows.
    s.favoriteAlbums = @[[[JLTidalAlbum alloc] initWithDictionary:@{@"id": @7, @"title": @"LP (Deluxe)"}]];
    JLTidalSyncChange *c = forUUID([Planner pullChangesForSnapshot:s], album);
    CHECK(c.changeType == JLTidalSyncChangeTypeRename, "retitled album moves");
    CHECK(c.tracksAdded == 0 && c.tracksRemoved == 0, "without touching its tracks");

    // Deleted locally: created again, as by name.
    s.localPlaylists = @[localPlaylist(G3, @"Other", @[])];
    changes = [Planner pullChangesForSnapshot:s];
    CHECK(forUUID(changes, favorites).changeType == JLTidalSyncChangeTypeCreate, "missing favorite tracks -> create");
    CHECK(forUUID(changes, album).changeType == JLTidalSyncChangeTypeCreate, "missing album -> create");
}

static NSArray<JLTidalSyncChange *> *push(NSArray<JLTidalLocalPlaylist *> *local, NSDictionary *names,
                                          NSDictionary *guids, NSArray<NSString *> *known) {
    NSMutableArray<JLTidalPlaylist *> *playlists = [NSMutableArray array];
    for (NSString *uuid in known) [playlists addObject:remote(uuid, @"On TIDAL")];
    return [Planner pushChangesForLocalPlaylists:local uuidToName:names nameToUUID:inverted(names)
                                      uuidToGUID:adoptedMap(local, names, guids)
                                       keptGUIDs:[NSSet set]
                                  tidalPlaylists:playlists
                                  unlinkedTracks:@[]];
}

static void testPushByGUID(void) {
    NSDictionary *names = @{@"u1": @"TIDAL » Chill"};
    NSDictionary *guids = @{@"u1": G1};
    for (NSString *mine in @[@"TIDAL » Mine", @"Mine", @"TIDAL » Favorite Tracks 2"]) {
        NSArray *changes = push(@[localPlaylist(G1, mine, @[@"1"])], names, guids, @[@"u1"]);
        JLTidalSyncChange *c = changes.firstObject;
        CHECK_EQ(changes.count, (NSUInteger)1, "renamed: one change");
        CHECK(c.changeType == JLTidalSyncChangeTypeUpdate, "renamed -> update, no create");
        CHECK_STREQ(c.tidalUUID, @"u1", "to its own TIDAL playlist");
        CHECK_STREQ(c.playlistGUID, G1, "from its own local playlist");
    }

    // A second playlist with the synced name, before and after a rename.
    for (NSString *own in @[@"TIDAL » Chill", @"TIDAL » Mine"]) {
        NSArray *changes = push(@[localPlaylist(G2, @"TIDAL » Chill", @[@"9"]), localPlaylist(G1, own, @[@"1"])],
                                names, guids, @[@"u1"]);
        CHECK_EQ(changes.count, (NSUInteger)1, "the other playlist neither updates nor creates");
        CHECK_STREQ([changes.firstObject playlistGUID], G1, "the synced one pushes");
    }
    CHECK_EQ(push(@[localPlaylist(G2, @"TIDAL » Chill", @[@"9"])], names, guids, @[@"u1"]).count, (NSUInteger)0,
             "a missing GUID creates no second TIDAL playlist");

    // Not migrated: one match, two matches, a host without GUIDs.
    NSArray *changes = push(@[localPlaylist(G1, @"TIDAL » Chill", @[])], names, @{}, @[@"u1"]);
    CHECK_STREQ([changes.firstObject tidalUUID], @"u1", "one match -> update");
    for (NSString *guid in @[G1, @""]) {
        changes = push(@[localPlaylist(guid.length ? G1 : nil, @"TIDAL » Chill", @[]),
                         localPlaylist(guid.length ? G2 : nil, @"TIDAL » Chill", @[])], names, @{}, @[@"u1"]);
        CHECK_EQ(changes.count, (NSUInteger)2, "two matches are both listed");
        CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeSkip).count, (NSUInteger)2, "as skipped: neither is pushed by guess");
    }
    // Two entries with one name.
    changes = push(@[localPlaylist(G1, @"TIDAL » Chill", @[])],
                   @{@"u1": @"TIDAL » Chill", @"u2": @"TIDAL » Chill"}, @{}, @[@"u1", @"u2"]);
    CHECK(changes.count == 1 && ((JLTidalSyncChange *)changes.firstObject).changeType == JLTidalSyncChangeTypeSkip, "two entries -> skip");

    // TIDAL has the title, but no entry knows that playlist.
    changes = push(@[localPlaylist(G1, @"TIDAL » On TIDAL", @[])], @{}, @{}, @[@"u1"]);
    CHECK(changes.count == 1 && ((JLTidalSyncChange *)changes.firstObject).changeType == JLTidalSyncChangeTypeSkip, "no second one is created");

    // Unknown to the map -> create; gone from TIDAL -> create under a TIDAL name only.
    changes = push(@[localPlaylist(G2, @"TIDAL » New", @[@"1"])], names, guids, @[@"u1"]);
    CHECK(((JLTidalSyncChange *)changes.firstObject).changeType == JLTidalSyncChangeTypeCreate, "new playlist -> create");
    CHECK_STREQ([changes.firstObject playlistGUID], G2, "create carries the local GUID");
    changes = push(@[localPlaylist(G1, @"TIDAL » Mine", @[@"1"])], names, guids, @[]);
    CHECK(((JLTidalSyncChange *)changes.firstObject).changeType == JLTidalSyncChangeTypeCreate, "gone from TIDAL -> create");
    CHECK_EQ(push(@[localPlaylist(G1, @"Mine", @[@"1"])], names, guids, @[]).count, (NSUInteger)0,
             "gone from TIDAL and outside the namespace -> nothing");

    // Favorites never push, whatever they are called.
    CHECK_EQ(push(@[localPlaylist(G1, @"TIDAL » Loved", @[]), localPlaylist(G2, @"TIDAL » My LP", @[])],
                  @{[Planner favoriteTracksKey]: @"TIDAL » Favorite Tracks",
                    @"__favalbum_7__": @"TIDAL » Favorite Albums » LP"},
                  @{[Planner favoriteTracksKey]: G1, @"__favalbum_7__": G2}, @[]).count, (NSUInteger)0,
             "renamed favorites are not pushed");
}

#pragma mark - Sync map

static NSData *archived(id object) {
    return [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:nil];
}

static void testSyncMapFile(void) {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    [map setName:@"TIDAL » A" playlistGUID:G1 forUUID:@"u1"];
    [map setName:@"TIDAL » B" playlistGUID:nil forUUID:@"u2"];
    NSData *data = [map archivedDataWithError:nil];
    JLTidalSyncMap *loaded = [JLTidalSyncMap mapWithArchivedData:data error:nil];
    CHECK([loaded.uuidToName isEqual:map.uuidToName] && [loaded.nameToUUID isEqual:map.nameToUUID], "names round-trip");
    CHECK([loaded.uuidToGUID isEqual:@{@"u1": G1}], "GUIDs round-trip");

    // What an older build reads.
    NSSet *oldClasses = [NSSet setWithObjects:[NSDictionary class], [NSMutableDictionary class], [NSString class], nil];
    NSDictionary *old = [NSKeyedUnarchiver unarchivedObjectOfClasses:oldClasses fromData:data error:nil];
    CHECK([old[@"uuidToName"] isEqual:map.uuidToName], "older build: names by UUID");
    CHECK([old[@"nameToUUID"] isEqual:map.nameToUUID], "older build: UUIDs by name");

    NSDictionary *u2n = @{@"u1": @"TIDAL » A", @"u2": @"TIDAL » B"};
    NSDictionary *n2u = inverted(u2n);
    loaded = [JLTidalSyncMap mapWithArchivedData:archived(@{@"uuidToName": u2n, @"nameToUUID": n2u}) error:nil];
    CHECK([loaded.uuidToName isEqual:u2n] && [loaded.nameToUUID isEqual:n2u], "file without GUIDs loads");
    CHECK_EQ(loaded.uuidToGUID.count, (NSUInteger)0, "and has none");

    NSArray *badGUIDs = @[
        @"text", @[G1], @7, @{@"u1": @7}, @{@"u1": @"not a GUID"}, @{@"u1": @""}, @{@"u1": [NSNull null]},
        @{@"u1": @"00000000-0000-0000-0000-000000000000"}, @{@"unknown": G1}, @{@"u1": G1, @"u2": G1}, @{@3: G1},
    ];
    for (id bad in badGUIDs) {
        loaded = [JLTidalSyncMap mapWithArchivedData:
                  archived(@{@"uuidToName": u2n, @"nameToUUID": n2u, @"uuidToGUID": bad}) error:nil];
        CHECK([loaded.uuidToName isEqual:u2n] && [loaded.nameToUUID isEqual:n2u], "bad GUIDs keep the names");
        CHECK_EQ(loaded.uuidToGUID.count, (NSUInteger)0, "bad GUIDs are left out: %s", [[bad description] UTF8String]);
    }
    loaded = [JLTidalSyncMap mapWithArchivedData:
              archived(@{@"uuidToName": u2n, @"nameToUUID": n2u, @"uuidToGUID": @{@"u1": @"x", @"u2": G2}}) error:nil];
    CHECK([loaded.uuidToGUID isEqual:@{@"u2": G2}], "a bad GUID costs only its own entry");

    CHECK([JLTidalSyncMap mapWithArchivedData:[@"junk" dataUsingEncoding:NSUTF8StringEncoding] error:nil] == nil, "junk");
    CHECK([JLTidalSyncMap mapWithArchivedData:archived(@"text") error:nil] == nil, "not a dictionary");
}

static void testSyncMapChanges(void) {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    [map setName:@"TIDAL » A" playlistGUID:G1 forUUID:@"u1"];
    JLTidalSyncMap *before = [map copy];
    [map setName:@"TIDAL » B" playlistGUID:G1 forUUID:@"u1"];
    CHECK([map.uuidToName isEqual:@{@"u1": @"TIDAL » B"}], "renamed");
    CHECK([map.nameToUUID isEqual:@{@"TIDAL » B": @"u1"}], "the old name is dropped");
    CHECK([before.uuidToName isEqual:@{@"u1": @"TIDAL » A"}], "a copy is independent");

    // Push created the playlist anew on TIDAL: the entry of the one that is
    // gone must not stay behind, or the next Pull would delete the playlist.
    [map setName:@"TIDAL » B" playlistGUID:G1 forUUID:@"u2"];
    CHECK([map.uuidToName isEqual:@{@"u2": @"TIDAL » B"}], "one entry per local playlist");
    CHECK([map.uuidToGUID isEqual:@{@"u2": G1}], "with the GUID");
    CHECK([map.nameToUUID isEqual:@{@"TIDAL » B": @"u2"}], "and the name");

    [map setName:@"TIDAL » C" playlistGUID:nil forUUID:@"u3"];
    CHECK([map adoptPlaylistGUIDs:(@{@"u2": G2, @"u3": G3, @"unknown": G2}) names:@{}], "something was adopted");
    CHECK(![map adoptPlaylistGUIDs:(@{@"u2": G2, @"unknown": G2}) names:@{}], "nothing to adopt");
    CHECK([map.uuidToGUID isEqual:(@{@"u2": G1, @"u3": G3})], "adopting fills in, never replaces");
    [map setName:@"TIDAL » C" playlistGUID:nil forUUID:@"u3"];
    CHECK(map.uuidToGUID[@"u3"] == nil, "a new playlist without a GUID drops the old one's");

    [map removeUUID:@"u2"];
    CHECK([map.uuidToName isEqual:@{@"u3": @"TIDAL » C"}] && map.uuidToGUID.count == 0 &&
          [map.nameToUUID isEqual:@{@"TIDAL » C": @"u3"}], "removed everywhere");
}

static void testSyncMapAccount(void) {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    CHECK([map refusalForUserID:@"A" push:YES] == nil, "no account recorded: any may sync");
    CHECK([map refusalForUserID:nil push:NO] != nil, "signed out");
    [map takeUserID:nil];
    CHECK(map.userID == nil, "no account to take");
    [map takeUserID:@"A"];
    [map takeUserID:@"B"];
    CHECK_STREQ(map.userID, @"A", "the first one stays");
    map = [JLTidalSyncMap mapWithArchivedData:[map archivedDataWithError:nil] error:nil];
    CHECK_STREQ(map.userID, @"A", "round-trips");
    CHECK([map refusalForUserID:@"A" push:NO] == nil && [map refusalForUserID:@"A" push:YES] == nil, "same account");
    for (NSNumber *isPush in @[@NO, @YES]) {
        NSString *refusal = [map refusalForUserID:@"2222" push:isPush.boolValue];
        CHECK(refusal != nil && ![refusal containsString:@"2222"], "another account is refused, without its id");
    }
    CHECK_STREQ(((JLTidalSyncMap *)[map copy]).userID, @"A", "copied");
}

static void testSyncMapLoad(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [dir stringByAppendingPathComponent:@"map.plist"];
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1000000000];

    NSString *message = nil;
    JLTidalSyncMap *map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
    CHECK(message == nil && !map.needsPull && map.uuidToName.count == 0, "no file: a first sync");
    [map setName:@"TIDAL » A" playlistGUID:G1 forUUID:@"u1"];
    CHECK([map writeToFile:path error:nil], "written");
    map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
    CHECK(message == nil && !map.needsPull && [map.uuidToGUID isEqual:@{@"u1": G1}], "read back");

    NSArray<NSData *> *unreadable = @[[@"junk" dataUsingEncoding:NSUTF8StringEncoding], [NSData data], archived(@{@"x": @"y"})];
    for (NSData *data in unreadable) {
        [data writeToFile:path atomically:YES];
        message = nil;
        map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
        CHECK(message != nil && map.needsPull && map.uuidToName.count == 0, "unreadable: empty, and says so");
        NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:nil];
        CHECK(files.count == 1 && [files.firstObject hasPrefix:@"map.plist.unreadable-"], "moved aside");
        NSString *aside = [dir stringByAppendingPathComponent:files.firstObject];
        CHECK([[NSData dataWithContentsOfFile:aside] isEqualToData:data], "with its content");
        [fm removeItemAtPath:aside error:nil];

        CHECK([map refusalForUserID:@"A" push:YES] != nil && [map refusalForUserID:@"A" push:NO] == nil,
              "push waits for a pull");
        [map writeToFile:path error:nil];
        map = [JLTidalSyncMap mapFromFile:path date:date message:nil];
        CHECK(map.needsPull, "also after a restart");
        map.needsPull = NO;
        CHECK([map refusalForUserID:@"A" push:YES] == nil, "until it was linked");
    }

    // The name it would be moved to is taken: the file stays, unwritten.
    NSData *junk = unreadable.firstObject;
    [junk writeToFile:path atomically:YES];
    [JLTidalSyncMap mapFromFile:path date:date message:nil];
    [junk writeToFile:path atomically:YES];
    map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
    map.needsPull = NO;
    CHECK(![map writeToFile:path error:nil], "not written over");
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:junk], "still there");
    CHECK([map refusalForUserID:@"A" push:YES] != nil, "and no push");
    [fm removeItemAtPath:dir error:nil];
}

static void testReportSummary(void) {
    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:@[
        [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeCreate name:@"a" tracksAdded:1 tracksRemoved:0 tidalUUID:nil],
        [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUpdate name:@"b" tracksAdded:1 tracksRemoved:1 tidalUUID:nil],
        [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeDelete name:@"c" tracksAdded:0 tracksRemoved:5 tidalUUID:nil],
        [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUnchanged name:@"d" tracksAdded:0 tracksRemoved:0 tidalUUID:nil],
    ]];
    CHECK_EQ(report.totalCreated, (NSInteger)1, "created count");
    CHECK_EQ(report.totalUpdated, (NSInteger)1, "updated count");
    CHECK_EQ(report.totalDeleted, (NSInteger)1, "deleted count");
    CHECK_EQ(report.totalUnchanged, (NSInteger)1, "unchanged count");
    CHECK_STREQ([report summary], @"1 new, 1 updated, 1 removed, 1 unchanged", "summary string");

    JLTidalSyncReport *empty = [[JLTidalSyncReport alloc] initWithChanges:@[]];
    CHECK_STREQ([empty summary], @"No changes", "empty summary");

    JLTidalSyncChange *move = [[JLTidalSyncChange alloc] initRenameFromName:@"TIDAL » X"
                                                                     toName:@"TIDAL » F » X"
                                                                tracksAdded:0
                                                              tracksRemoved:0
                                                                  tidalUUID:@"u1"];
    CHECK_EQ(move.changeType, JLTidalSyncChangeTypeRename, "rename type");
    CHECK_STREQ(move.previousName, @"TIDAL » X", "rename keeps the old name");
    CHECK([[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeCreate name:@"a" tracksAdded:0
                                    tracksRemoved:0 tidalUUID:nil].previousName == nil,
          "other changes have no old name");

    JLTidalSyncReport *withMoves = [[JLTidalSyncReport alloc] initWithChanges:@[
        [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeCreate name:@"a" tracksAdded:1 tracksRemoved:0 tidalUUID:nil],
        move,
        [[JLTidalSyncChange alloc] initRenameFromName:@"TIDAL » Y" toName:@"TIDAL » F » Y" tracksAdded:2 tracksRemoved:0 tidalUUID:@"u2"],
        [[JLTidalSyncChange alloc] initWithType:JLTidalSyncChangeTypeUnchanged name:@"d" tracksAdded:0 tracksRemoved:0 tidalUUID:nil],
    ]];
    CHECK_EQ(withMoves.totalRenamed, (NSInteger)2, "renamed count");
    CHECK_EQ(withMoves.totalUpdated, (NSInteger)0, "a move with new tracks is not also an update");
    CHECK_STREQ([withMoves summary], @"1 new, 2 moved, 1 unchanged", "summary counts moves");

    JLTidalSyncReport *movesOnly = [[JLTidalSyncReport alloc] initWithChanges:@[move]];
    CHECK_STREQ([movesOnly summary], @"1 moved", "moves-only summary");
    CHECK_EQ(movesOnly.totalCreated + movesOnly.totalUpdated + movesOnly.totalDeleted, (NSInteger)0,
             "a moves-only report has nothing else, so the browser must count moves");
}

int main(void) {
    @autoreleasepool {
        testNaming();
        testFolderPaths();
        testPullChanges();
        testFavoritesChanges();
        testPushPlanning();
        testTrackIDDiff();
        testMoveCandidate();
        testMovePlanned();
        testMoveIdenticalTracks();
        testMoveFromMappedName();
        testMoveCollisions();
        testDeleteDetection();
        testFailedFetchProtectsCandidates();
        testFavoritesInPlan();
        testPullOfRenamed();
        testPullMoveByGUID();
        testPullSameNames();
        testGoneFromTidal();
        testLocalPlaylistDeleted();
        testAdoptGUIDs();
        testLinkAtPreview();
        testPullUnclearNames();
        testOtherRows();
        testMayReplace();
        testEmptyOnTidal();
        testFilesByISRC();
        testCreateOfSameTracks();
        testExplained();
        testKeptPlaylist();
        testUnreadAndSkippedMessages();
        testEmptyAlbumIsFilled();
        testFavoriteTracksBySet();
        testFavoritesByGUID();
        testPushByGUID();
        testSyncMapFile();
        testSyncMapChanges();
        testSyncMapAccount();
        testSyncMapLoad();
        testReportSummary();
    }
    return testHarnessFinish("SyncPlanner");
}
