//
//  SyncPlannerTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for playlist-sync planning: naming round-trip, folder-path
//  building, pull/push change decisions, and track-ID diffing.
//

#import <Foundation/Foundation.h>
#import "../src/Core/SyncPlanner.h"
#import "../src/Core/SyncMap.h"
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
    JLTidalSyncChange *c = [Planner favoritesPullChangeForName:@"TIDAL » Favorite Tracks"
                                                          uuid:@"__favorites__"
                                                    tidalCount:50 existingCount:-1];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeCreate, "absent favorites -> create");
    CHECK_EQ(c.tracksAdded, (NSInteger)50, "create count");

    c = [Planner favoritesPullChangeForName:@"n" uuid:@"u" tidalCount:50 existingCount:40];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeUpdate, "count mismatch -> update");
    CHECK_EQ(c.tracksAdded, (NSInteger)50, "update reports tidal count");
    CHECK_EQ(c.tracksRemoved, (NSInteger)40, "update reports existing count");

    c = [Planner favoritesPullChangeForName:@"n" uuid:@"u" tidalCount:50 existingCount:50];
    CHECK_EQ(c.changeType, JLTidalSyncChangeTypeUnchanged, "same count -> unchanged");

    JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:@{
        @"id": @7, @"title": @"LP", @"numberOfTracks": @11}];
    c = [Planner favoriteAlbumPullChangeForAlbum:album exists:NO];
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
                @"TIDAL » Chill", "no mapping -> flat legacy name");
    CHECK_STREQ([Planner moveCandidateForTargetName:@"TIDAL » Moods » Chill" title:@"Chill"
                                         mappedName:@"TIDAL » Moods » Chill"],
                @"TIDAL » Chill", "mapping equal to the target -> flat legacy name");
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

    // Without any mapping the flat legacy name is the candidate.
    s.uuidToName = @{};
    s.nameToUUID = @{};
    changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)1, "legacy name moves");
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

    // Without the mapping a root rename cannot be recognised: Create + Delete.
    s.uuidToName = @{};
    s.nameToUUID = @{};
    NSArray *changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeRename).count, (NSUInteger)0, "no candidate, no move");
    CHECK(named(changes, @"TIDAL » New").changeType == JLTidalSyncChangeTypeCreate, "create as before");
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
    CHECK_EQ(ofType(changes, JLTidalSyncChangeTypeCreate).count, (NSUInteger)2, "both created as before");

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
                                                            nameToUUID:inverted(uuidToName) uuidToGUID:guids]];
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

    // Still on TIDAL: none is created, two update the first by name.
    s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]}, none, names, @{});
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeCreate, "no match -> create");
    s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]}, two, names, @{});
    CHECK_STREQ(forUUID([Planner pullChangesForSnapshot:s], @"u1").playlistGUID, G1, "two matches -> the first, as before");

    // A map with GUIDs on a host without them goes by name.
    s = guidSnapshot(@[remote(@"u1", @"Chill")], @{@"u1": @"TIDAL » Chill"}, @{@"u1": @[@"1"]}, @[], names, @{@"u1": G1});
    s.localPlaylists = @[localPlaylist(nil, @"TIDAL » Chill", @[@"1"])];
    CHECK(forUUID([Planner pullChangesForSnapshot:s], @"u1").changeType == JLTidalSyncChangeTypeUnchanged,
          "host without GUIDs -> by name");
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
    return [Planner pushChangesForLocalPlaylists:local uuidToName:names nameToUUID:inverted(names)
                                      uuidToGUID:adoptedMap(local, names, guids)
                                 knownTidalUUIDs:[NSSet setWithArray:known]];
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
        CHECK_EQ(changes.count, (NSUInteger)1, "two matches -> one update");
        CHECK_STREQ([changes.firstObject tidalUUID], @"u1", "of the mapped playlist");
    }

    // Unknown to the map -> create; gone from TIDAL -> create under a TIDAL name only.
    changes = push(@[localPlaylist(G2, @"TIDAL » New", @[@"1"])], names, guids, @[@"u1"]);
    CHECK([changes.firstObject changeType] == JLTidalSyncChangeTypeCreate, "new playlist -> create");
    CHECK_STREQ([changes.firstObject playlistGUID], G2, "create carries the local GUID");
    changes = push(@[localPlaylist(G1, @"TIDAL » Mine", @[@"1"])], names, guids, @[]);
    CHECK([changes.firstObject changeType] == JLTidalSyncChangeTypeCreate, "gone from TIDAL -> create");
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
    [map adoptPlaylistGUIDs:@{@"u2": G2, @"u3": G3, @"unknown": G2}];
    CHECK([map.uuidToGUID isEqual:(@{@"u2": G1, @"u3": G3})], "adopting fills in, never replaces");
    [map setName:@"TIDAL » C" playlistGUID:nil forUUID:@"u3"];
    CHECK(map.uuidToGUID[@"u3"] == nil, "a new playlist without a GUID drops the old one's");

    [map removeUUID:@"u2"];
    CHECK([map.uuidToName isEqual:@{@"u3": @"TIDAL » C"}] && map.uuidToGUID.count == 0 &&
          [map.nameToUUID isEqual:@{@"TIDAL » C": @"u3"}], "removed everywhere");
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
        testFavoritesByGUID();
        testPushByGUID();
        testSyncMapFile();
        testSyncMapChanges();
        testReportSummary();
    }
    return testHarnessFinish("SyncPlanner");
}
