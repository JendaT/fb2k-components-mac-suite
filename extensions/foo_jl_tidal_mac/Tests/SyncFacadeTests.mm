//
//  SyncFacadeTests.mm
//  foo_jl_tidal_mac
//
//  The sync map's file, and the Objective-C models around the planner of
//  tidal/SyncPlanner.h, which core/tidal/tests cover.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalSyncPlanner.h"
#import "../src/Core/TidalSyncMap.h"
#include "TestHarness.h"

typedef JLTidalSyncPlanner Planner;

static NSString * const G1 = @"11111111-1111-1111-1111-111111111111";
static NSString * const G2 = @"22222222-2222-2222-2222-222222222222";

static NSArray<JLTidalTrack *> *tracks(NSArray<NSString *> *ids) {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *i in ids) [result addObject:[[JLTidalTrack alloc] initWithDictionary:@{@"id": i, @"title": i}]];
    return result;
}

static JLTidalPlaylist *remote(NSString *uuid, NSString *title) {
    return [[JLTidalPlaylist alloc] initWithDictionary:@{@"uuid": uuid, @"title": title}];
}

static JLTidalLocalPlaylist *local(NSUInteger index, NSString *guid, NSString *name, NSArray<NSString *> *ids) {
    JLTidalLocalPlaylist *playlist = [[JLTidalLocalPlaylist alloc] initWithIndex:index playlistGUID:guid name:name
                                                                       itemCount:(NSInteger)ids.count];
    [playlist setTrackIDs:[NSSet setWithArray:ids] otherRowCount:0 otherRowISRCs:@[]];
    return playlist;
}

static NSData *archived(id object) {
    return [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:nil];
}

static void testFileContents(void) {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    [map setName:@"TIDAL » A" playlistGUID:G1 forUUID:@"u1"];
    [map setName:@"TIDAL » B" playlistGUID:nil forUUID:@"u2"];
    NSDictionary *u2n = @{@"u1": @"TIDAL » A", @"u2": @"TIDAL » B"};
    NSDictionary *n2u = @{@"TIDAL » A": @"u1", @"TIDAL » B": @"u2"};

    // What an older build reads: it refuses a file with any other class.
    NSSet *oldClasses = [NSSet setWithObjects:[NSDictionary class], [NSMutableDictionary class], [NSString class], nil];
    NSDictionary *old = [NSKeyedUnarchiver unarchivedObjectOfClasses:oldClasses fromData:[map archivedDataWithError:nil] error:nil];
    CHECK([old isEqual:(@{@"uuidToName": u2n, @"nameToUUID": n2u, @"uuidToGUID": @{@"u1": G1}})], "older build reads it");

    map.needsPull = YES;
    [map takeUserID:nil];
    [map takeUserID:@"77"];
    [map unlinkUUID:@"u1"];
    NSData *data = [map archivedDataWithError:nil];
    old = [NSKeyedUnarchiver unarchivedObjectOfClasses:oldClasses fromData:data error:nil];
    CHECK([old isEqual:(@{@"uuidToName": @{@"u2": @"TIDAL » B"}, @"nameToUUID": @{@"TIDAL » B": @"u2"}, @"uuidToGUID": @{},
                          @"keptGUIDs": @{G1: @"yes"}, @"needsPull": @"yes", @"userID": @"77"})], "all keys");
    JLTidalSyncMap *loaded = [JLTidalSyncMap mapWithArchivedData:data error:nil];
    CHECK(jl::writeJson(loaded.core.stored()) == jl::writeJson(map.core.stored()), "read back");

    // Values of other classes cost their own entry, not the file.
    NSArray *badGUIDs = @[@7, @[G1], [NSNull null], [NSDate date], [NSData data], [NSUUID UUID], @{@"u1": @7}, @{@3: G1}, @{@"u1": [NSNull null]}];
    for (id bad in badGUIDs) {
        loaded = [JLTidalSyncMap mapWithArchivedData:archived(@{@"uuidToName": u2n, @"nameToUUID": n2u, @"uuidToGUID": bad}) error:nil];
        CHECK(loaded.core.entries().uuidToName.size() == 2 && loaded.core.entries().nameToUuid.size() == 2, "names stay");
        CHECK_EQ(loaded.uuidToGUID.count, (NSUInteger)0, "left out: %s", [[bad description] UTF8String]);
    }
    CHECK([JLTidalSyncMap mapWithArchivedData:[@"junk" dataUsingEncoding:NSUTF8StringEncoding] error:nil] == nil, "junk");
    CHECK([JLTidalSyncMap mapWithArchivedData:archived(@"text") error:nil] == nil, "not a dictionary");

    JLTidalSyncMap *copy = [map copy];
    [map removeUUID:@"u2"];
    CHECK(copy.core.entries().uuidToName.size() == 1 && map.core.entries().uuidToName.empty(), "a copy is independent");
}

static void testFile(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [dir stringByAppendingPathComponent:@"map.plist"];
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1000000000];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *asideName = [@"map.plist.unreadable-" stringByAppendingString:[formatter stringFromDate:date]];

    NSString *message = nil;
    JLTidalSyncMap *map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
    CHECK(message == nil && !map.needsPull && map.uuidToGUID.count == 0, "no file: a first sync");
    [map setName:@"TIDAL » A" playlistGUID:G1 forUUID:@"u1"];
    CHECK([map writeToFile:path error:nil], "written");
    map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
    CHECK(message == nil && !map.needsPull && [map.uuidToGUID isEqual:@{@"u1": G1}], "read back");

    NSArray<NSData *> *unreadable = @[[@"junk" dataUsingEncoding:NSUTF8StringEncoding], [NSData data], archived(@{@"x": @"y"})];
    for (NSData *data in unreadable) {
        [data writeToFile:path atomically:YES];
        message = nil;
        map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
        CHECK([message hasPrefix:@"map.plist can't be read ("] &&
              [message hasSuffix:[@"); kept as " stringByAppendingString:asideName]], "says so: %s", message.UTF8String);
        CHECK(map.needsPull && map.uuidToGUID.count == 0, "empty");
        CHECK([[fm contentsOfDirectoryAtPath:dir error:nil] isEqual:@[asideName]], "moved aside");
        NSString *aside = [dir stringByAppendingPathComponent:asideName];
        CHECK([[NSData dataWithContentsOfFile:aside] isEqualToData:data], "with its content");
        [fm removeItemAtPath:aside error:nil];

        CHECK([map refusalForUserID:@"A" push:YES] != nil && [map refusalForUserID:@"A" push:NO] == nil, "push waits for a pull");
        [map writeToFile:path error:nil];
        map = [JLTidalSyncMap mapFromFile:path date:date message:nil];
        CHECK(map.needsPull, "also after a restart");
    }
    CHECK([message containsString:@"(not a sync map)"], "an archive of something else");

    // The name it would be moved to is taken: the file stays, unwritten.
    NSData *junk = unreadable.firstObject;
    [junk writeToFile:path atomically:YES];
    [JLTidalSyncMap mapFromFile:path date:date message:nil];
    [junk writeToFile:path atomically:YES];
    map = [JLTidalSyncMap mapFromFile:path date:date message:&message];
    CHECK([message hasSuffix:@"); it is left as it is and nothing is saved"], "says so");
    map.needsPull = NO;
    NSError *error = nil;
    CHECK(![map writeToFile:path error:&error] && error != nil, "not written over");
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:junk], "still there");
    CHECK([map refusalForUserID:@"A" push:YES] != nil, "and no push");
    [fm removeItemAtPath:dir error:nil];
}

static void testPlanner(void) {
    JLTidalSyncMap *map = [[JLTidalSyncMap alloc] init];
    [map setName:@"TIDAL » Old" playlistGUID:nil forUUID:@"u1"];
    NSArray<JLTidalLocalPlaylist *> *locals = @[local(0, G2, @"Mine", @[@"9"]), local(1, G1, @"TIDAL » Old", @[@"1", @"8"])];
    CHECK([Planner linkLocalPlaylists:locals wantedNames:@{} inMap:map], "linked");
    CHECK([map.uuidToGUID isEqual:@{@"u1": G1}], "by name");

    jl::tidal::FolderTree tree;
    tree.folders = {{.id = "f", .name = "Moods", .playlistUuids = {"u1"}}};
    CHECK([[Planner playlistFolderPathsForTree:[[JLTidalFolderTree alloc] initWithCore:tree]] isEqual:@{@"u1": @"Moods"}], "path");
    CHECK([[Planner playlistFolderPathsForTree:nil] isEqual:@{}], "no tree");

    JLTidalPullSnapshot *s = [[JLTidalPullSnapshot alloc] init];
    s.playlists = @[remote(@"u1", @"New"), remote(@"u2", @"Unread")];
    s.nameByUUID = @{@"u1": @"TIDAL » Moods » New", @"u2": @"TIDAL » Unread"};
    s.tracksByUUID = @{@"u1": tracks(@[@"1", @"2"])};
    s.failedUUIDs = [NSSet setWithObject:@"u2"];
    s.favoriteTracks = tracks(@[@"5"]);
    s.favoriteAlbumsFailed = YES;
    s.localPlaylists = locals;
    s.syncMap = map;
    CHECK_EQ([Planner localPlaylistsToDiffForSnapshot:s].firstObject, locals[1], "the same object");
    CHECK_EQ([Planner wantedNamesForSnapshot:s].count, (NSUInteger)3, "wanted names");
    NSArray<JLTidalSyncChange *> *changes = [Planner pullChangesForSnapshot:s];
    CHECK_EQ(changes.count, (NSUInteger)2, "a move and the favorites");
    JLTidalSyncChange *move = changes.firstObject;
    CHECK_EQ(move.changeType, JLTidalSyncChangeTypeRename, "move");
    CHECK_STREQ(move.previousName, @"TIDAL » Old", "from");
    CHECK_STREQ(move.playlistName, @"TIDAL » Moods » New", "to");
    CHECK_STREQ(move.playlistGUID, G1, "GUID");
    CHECK_STREQ(move.tidalUUID, @"u1", "UUID");
    CHECK(move.tracksAdded == 1 && move.tracksRemoved == 1, "tracks");
    CHECK([Planner isEveryPlaylistOfSnapshot:s explainedByChanges:changes] == NO, "one was not read");
    CHECK_EQ([Planner unreadCountForSnapshot:s], 2, "unread");

    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:changes unreadCount:2];
    CHECK(report.totalRenamed == 1 && report.totalCreated == 1 && report.unreadCount == 2, "totals");
    CHECK_EQ(report.changes.firstObject, move, "the same changes");
    CHECK_STREQ([report summary], @"1 new, 1 moved, 2 could not be read from TIDAL", "summary");
    CHECK_STREQ([report messageForNoChanges:@"Same"],
                @"No changes in what could be read. 2 playlist(s) or favorites could not be read from TIDAL", "message");

    NSArray<JLTidalPlaylist *> *onTidal = @[remote(@"u1", @"New"), remote(@"u3", @"Else")];
    CHECK_EQ([Planner unlinkedPlaylistsOf:onTidal localPlaylists:locals syncMap:map].firstObject, onTidal[1], "the same object");
    locals = @[local(0, G2, @"TIDAL » Mine", @[@"9"]), locals[1]];
    changes = [Planner pushChangesForLocalPlaylists:locals
                                            syncMap:map tidalPlaylists:onTidal unlinkedTracks:@[tracks(@[@"9"])]];
    CHECK_EQ(changes.count, (NSUInteger)2, "both push");
    CHECK_STREQ(changes.firstObject.skipDescription, @"another playlist already has the same tracks", "reason");
    CHECK_EQ(changes.lastObject.changeType, JLTidalSyncChangeTypeUpdate, "mapped");

    CHECK(([Planner mayReplaceTrackIDs:[NSSet setWithObject:@"1"] withDelivered:@[@"1"] requested:@[@"1", @"2"]]), "may");
    CHECK(([[Planner trackIDsToAddFromLocalIDs:@[@"2", @"1"] tidalTracks:tracks(@[@"1"])] isEqual:@[@"2"]]), "to add");
}

int main() {
    @autoreleasepool {
        testFileContents();
        testFile();
        testPlanner();
        return testHarnessFinish("SyncFacade");
    }
}
