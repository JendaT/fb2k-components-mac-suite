//
//  SimPlaylistDropPayloadTests.mm
//  foo_simplaylist_mac
//
//  What a drop on a playlist view brings (SimPlaylistDropPayload), read from pasteboards of the suite's own, each with a
//  unique name, and the source view's parts passed in, so no view and no keyboard: each kind; the priority order with
//  several types on one pasteboard; each fall-through, and the drops taken with nothing to do; the console lines, word
//  for word, a web URL's with its scheme only; TIDAL's order; the payload's hostile shapes. And the payload a drag
//  carries: encoded, archived, read back and checked, its type string as the queue manager and plorg hard-code it, and
//  the keys those readers read. A bound panel's drag off the active playlist (D220, W5): indices an empty array, the other
//  keys kept, validated and read as its paths. The JL entity list (W10, D219): after the capture and before everything
//  else, local entities as Locations with their subsongs, remote or mixed ones as OrderedURLs, in the list's order; what
//  doesn't read falls through; TIDAL's legacy rows, as TIDAL writes them, as before. Compiled standalone (no SDK); gating
//  phase of Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistDropPayload.mm
// TEST_FRAMEWORKS: AppKit

#import <Cocoa/Cocoa.h>
#import "../src/UI/SimPlaylistDropPayload.h"
#include "../../../shared/jl_pasteboard.h"
#import "TestHarness.h"

#include <initializer_list>
#include <vector>

namespace {

// Every pasteboard a test made, released at the end.
NSMutableArray<NSPasteboard *> *g_boards;

// A pasteboard with these types declared, in this order, each with its contents: NSData as data, NSString as a string,
// NSNull for a type declared with nothing on it.
NSPasteboard *boardWith(NSArray<NSPasteboardType> *types, NSArray *contents) {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [g_boards addObject:board];
    [board declareTypes:types owner:nil];
    for (NSUInteger i = 0; i < types.count; i++) {
        id content = contents[i];
        if ([content isKindOfClass:[NSData class]]) {
            [board setData:content forType:types[i]];
        } else if ([content isKindOfClass:[NSString class]]) {
            [board setString:content forType:types[i]];
        }
    }
    return board;
}

// A pasteboard of these items, in order, each a dictionary of its types and contents as boardWith takes them.
NSPasteboard *boardOfItems(NSArray<NSDictionary<NSPasteboardType, id> *> *contents) {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [g_boards addObject:board];
    [board clearContents];
    NSMutableArray<NSPasteboardItem *> *items = [NSMutableArray array];
    for (NSDictionary<NSPasteboardType, id> *byType in contents) {
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        for (NSPasteboardType type in byType) {
            id content = byType[type];
            if ([content isKindOfClass:[NSData class]]) {
                [item setData:content forType:type];
            } else if ([content isKindOfClass:[NSString class]]) {
                [item setString:content forType:type];
            }
        }
        [items addObject:item];
    }
    [board writeObjects:items];
    return board;
}

// The value of the JL entity list for these [location, subsong] pairs, in order, as SimPlaylist's drag source writes it.
NSData *entityData(NSArray<NSArray *> *pairs, NSString *kind = @"track") {
    std::vector<jl_pb::Entity> entities;
    for (NSUInteger at = 0; at < pairs.count; at++) {
        jl_pb::Entity entity;
        entity.source = @"writer";
        entity.kind = kind;
        entity.location = pairs[at][0];
        entity.subsong = [pairs[at][1] unsignedIntValue];
        entity.ordinal = at;
        entities.push_back(entity);
    }
    return [NSPropertyListSerialization dataWithPropertyList:jl_pb::entitiesPlist(@"drag", entities)
                                                      format:NSPropertyListBinaryFormat_v1_0
                                                     options:0
                                                       error:nil];
}

SimPlaylistDropPayload *read(NSPasteboard *board) {
    return [SimPlaylistDropPayload payloadFromPasteboard:board localCapture:nil localDragData:nil optionHeld:NO];
}

NSData *archived(id root) {
    return [NSKeyedArchiver archivedDataWithRootObject:root requiringSecureCoding:YES error:nil];
}

NSData *tidalData(NSArray *urls) {
    return archived(@{@"type": @"tracks", @"urls": urls});
}

NSData *plist(id root) {
    return [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}

NSData *internalData(NSInteger sourcePlaylist, NSArray<NSString *> *paths) {
    NSDictionary *payload = [SimPlaylistDropPayload dragDataWithSourcePlaylist:sourcePlaylist
                                                                     sourceRef:@"{ref}"
                                                                       indices:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)]
                                                                         paths:paths];
    return [SimPlaylistDropPayload internalDataForDragData:payload error:nil];
}

NSArray<NSString *> *strings(NSArray<NSURL *> *urls) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSURL *url in urls) [out addObject:url.absoluteString];
    return out;
}

// The unarchive a reader of the payload does, with the classes the drop allows.
id unarchived(NSData *data) {
    return [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class],
                                                                              [NSString class], nil]
                                               fromData:data
                                                  error:nil];
}

NSArray *numbersOfCount(NSUInteger count) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [out addObject:@1];
    return out;
}

NSArray *stringsOfCount(NSUInteger count) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [out addObject:@"/tmp/drop/a.flac"];
    return out;
}

NSString *const kFileA = @"file:///tmp/drop/a.flac";
NSString *const kWebA = @"https://example.com/a.flac?sig=secret";
NSString *const kUnreadableURL = @"http://exa mple.com/";  // URLWithString: gives nil

void testTypeStrings() {
    g_context = "type strings";
    CHECK([SimPlaylistPasteboardType isEqualToString:@"com.foobar2000.simplaylist.rows"],
          "the internal type, as the queue manager and plorg hard-code it");
    CHECK([TidalBrowserPasteboardType isEqualToString:@"com.foobar2000.tidal.browser.rows"], "TIDAL's");
    CHECK([Fb2kLocationPasteboardType isEqualToString:@"com.foobar2000.location"], "one location");
    CHECK([Fb2kLocationsPasteboardType isEqualToString:@"com.foobar2000.locations"], "locations");
}

void testEncoder() {
    g_context = "encoder";
    NSMutableIndexSet *indices = [NSMutableIndexSet indexSet];
    for (NSUInteger i : {1, 3, 4, 10}) [indices addIndex:i];
    NSArray<NSString *> *paths = @[@"/tmp/drop/a.flac", @"/tmp/drop/b.flac"];
    NSDictionary *payload = [SimPlaylistDropPayload dragDataWithSourcePlaylist:3 sourceRef:@"{ref}" indices:indices paths:paths];
    checkArray([payload.allKeys sortedArrayUsingSelector:@selector(compare:)], @[@"indices", @"paths", @"sourcePlaylist", @"sourceRef"],
               "the four keys");
    CHECK([payload[@"sourcePlaylist"] isEqual:@3], "the source's number");
    CHECK([payload[@"sourceRef"] isEqual:@"{ref}"], "its identity");
    checkArray(payload[@"indices"], @[@1, @3, @4, @10], "the indices as given, in order");
    checkArray(payload[@"paths"], paths, "the paths");

    g_context = "encoder, the readers' contract";
    // The queue manager reads indices and sourcePlaylist, plorg indices only.
    id read = payload[@"indices"];
    CHECK([read isKindOfClass:[NSArray class]] && [(NSArray *)read count] > 0, "indices is a non-empty array");
    BOOL numbers = YES;
    for (id v in (NSArray *)read) numbers = numbers && [v isKindOfClass:[NSNumber class]];
    CHECK(numbers, "of numbers");
    CHECK([payload[@"sourcePlaylist"] isKindOfClass:[NSNumber class]], "sourcePlaylist is a number");

    g_context = "encoder, what's left out";
    NSDictionary *bare = [SimPlaylistDropPayload dragDataWithSourcePlaylist:-1 sourceRef:nil indices:indices paths:nil];
    checkArray([bare.allKeys sortedArrayUsingSelector:@selector(compare:)], @[@"indices", @"sourcePlaylist"],
               "no sourceRef with none, no paths with none");
    CHECK([bare[@"sourcePlaylist"] isEqual:@(-1)], "a panel showing nothing: -1, still a number");
    NSDictionary *empty = [SimPlaylistDropPayload dragDataWithSourcePlaylist:0 sourceRef:@"{ref}" indices:indices paths:@[]];
    CHECK(empty[@"paths"] == nil, "no paths key for an empty list");
}

void testRoundTrip() {
    g_context = "round trip";
    NSArray<NSString *> *paths = @[@"/tmp/drop/a.flac", @"/tmp/drop/b.flac"];
    NSDictionary *payload = [SimPlaylistDropPayload dragDataWithSourcePlaylist:2
                                                                     sourceRef:@"{ref}"
                                                                       indices:[NSIndexSet indexSetWithIndex:7]
                                                                         paths:paths];
    NSError *error = nil;
    NSData *data = [SimPlaylistDropPayload internalDataForDragData:payload error:&error];
    CHECK(data != nil && error == nil, "archives");
    id back = unarchived(data);
    CHECK([back isEqual:payload], "reads back as the payload");
    CHECK([[SimPlaylistDropPayload validatedInternalData:back] isEqual:payload], "and passes the check");

    SimPlaylistDropPayload *drop = read(boardWith(@[SimPlaylistPasteboardType], @[data]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindPaths, "on a pasteboard, with no capture: its paths");
    checkArray(drop.paths, paths, "the paths");
    checkArray(drop.notes, @[], "nothing printed");
    checkArray(drop.debugNotes, @[@"[SimPlaylist] DROP without snapshot: paths=2"], "but with debug rendering");

    g_context = "round trip, a panel showing nothing";
    // Today's behaviour, kept: a payload whose source is -1 doesn't pass the check, so another process's panel ignores it.
    drop = read(boardWith(@[SimPlaylistPasteboardType], @[internalData(-1, paths)]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "not taken");
    checkArray(drop.notes, @[@"[SimPlaylist] Ignoring drag data with unexpected shape"], "and said so");

    g_context = "round trip, no paths";
    drop = read(boardWith(@[SimPlaylistPasteboardType], @[internalData(0, nil)]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "taken, with nothing to do");
    checkArray(drop.notes, @[], "nothing printed");
    checkArray(drop.debugNotes, @[@"[SimPlaylist] DROP without snapshot: paths=0"], "but with debug rendering");
}

// D220: a drag from a bound panel whose playlist isn't the active one archives indices as an empty array, the key kept and
// every other key as it is, so plorg, which reads indices against the active playlist, takes nothing. The writer's side,
// then what a reader in another process gets from it.
void testBoundPanelOffActive() {
    g_context = "a bound panel off the active playlist: the writer (D220)";
    NSMutableIndexSet *indices = [NSMutableIndexSet indexSet];
    for (NSUInteger i : {0, 1, 4}) [indices addIndex:i];
    NSArray<NSString *> *paths = @[@"/tmp/drop/a.flac", @"/tmp/drop/b.flac", @"/tmp/drop/c.flac"];
    NSDictionary *payload = [SimPlaylistDropPayload dragDataWithSourcePlaylist:5
                                                                     sourceRef:@"{ref}"
                                                                       indices:indices
                                                                         paths:paths
                                                               archivesIndices:NO];
    checkArray([payload.allKeys sortedArrayUsingSelector:@selector(compare:)], @[@"indices", @"paths", @"sourcePlaylist", @"sourceRef"],
               "the four keys, indices kept");
    checkArray(payload[@"indices"], @[], "indices an empty array");
    CHECK([payload[@"indices"] isKindOfClass:[NSArray class]], "an array, not a missing key");
    CHECK([payload[@"sourcePlaylist"] isEqual:@5], "the source's number as it is");
    CHECK([payload[@"sourceRef"] isEqual:@"{ref}"], "its identity as it is");
    checkArray(payload[@"paths"], paths, "the paths as they are");
    NSDictionary *active = [SimPlaylistDropPayload dragDataWithSourcePlaylist:5 sourceRef:@"{ref}" indices:indices paths:paths
                                                              archivesIndices:YES];
    CHECK([active isEqual:[SimPlaylistDropPayload dragDataWithSourcePlaylist:5 sourceRef:@"{ref}" indices:indices paths:paths]],
          "YES is the four-argument form");
    checkArray(active[@"indices"], @[@0, @1, @4], "with the indices as given");
    NSData *activeData = [SimPlaylistDropPayload internalDataForDragData:active error:nil];
    NSData *todayData = [SimPlaylistDropPayload
        internalDataForDragData:[SimPlaylistDropPayload dragDataWithSourcePlaylist:5 sourceRef:@"{ref}" indices:indices paths:paths]
                          error:nil];
    CHECK(activeData && [activeData isEqual:todayData], "archived byte for byte the same");

    g_context = "a bound panel off the active playlist: the reader (D220)";
    NSError *error = nil;
    NSData *data = [SimPlaylistDropPayload internalDataForDragData:payload error:&error];
    CHECK(data != nil && error == nil, "archives");
    id back = unarchived(data);
    CHECK([back isEqual:payload], "reads back as the payload");
    CHECK([[SimPlaylistDropPayload validatedInternalData:back] isEqual:payload],
          "sourcePlaylist with an empty indices passes the check");
    SimPlaylistDropPayload *drop = read(boardWith(@[SimPlaylistPasteboardType], @[data]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindPaths, "on a pasteboard, with no capture: its paths");
    checkArray(drop.paths, paths, "all of them");
    checkArray(drop.notes, @[], "nothing printed");

    g_context = "a bound panel off the active playlist: the readers' contract (D220)";
    // plorg returns NO for an empty indices array; the queue manager reads sourcePlaylist with indices, and finds none.
    id read = back[@"indices"];
    CHECK([read isKindOfClass:[NSArray class]] && [(NSArray *)read count] == 0, "indices is an empty array");
    CHECK([back[@"sourcePlaylist"] isKindOfClass:[NSNumber class]], "sourcePlaylist is still a number");

    g_context = "a bound panel off the active playlist, nothing given";
    NSDictionary *none = [SimPlaylistDropPayload dragDataWithSourcePlaylist:-1 sourceRef:nil indices:[NSIndexSet indexSet]
                                                                      paths:nil archivesIndices:NO];
    checkArray([none.allKeys sortedArrayUsingSelector:@selector(compare:)], @[@"indices", @"sourcePlaylist"],
               "no sourceRef, no paths, as the four-argument form leaves them out");
    checkArray(none[@"indices"], @[], "indices empty");
}

void testCapture() {
    g_context = "capture";
    NSObject *capture = [[NSObject alloc] init];
    // Everything else a drop reads, which a capture goes before.
    NSPasteboard *board = boardWith(@[SimPlaylistPasteboardType, jl_pb::kEntities, TidalBrowserPasteboardType,
                                      Fb2kLocationsPasteboardType, NSPasteboardTypeFileURL],
                                    @[internalData(0, @[@"/tmp/drop/x.flac"]), entityData(@[@[@"file:///tmp/drop/e.flac", @0]]),
                                      tidalData(@[@"tidal://track/1"]), plist(@[@[@"/tmp/drop/l.flac", @0]]), kFileA]);
    SimPlaylistDropPayload *drop = [SimPlaylistDropPayload payloadFromPasteboard:board
                                                                    localCapture:capture
                                                                   localDragData:@{@"paths": @[@"/tmp/drop/y.flac"]}
                                                                      optionHeld:NO];
    CHECK_EQ(drop.kind, SimPlaylistDropKindCapture, "a capture goes first, the entity list's too: in-process drops as before");
    CHECK(drop.capture == capture, "the same object");
    CHECK(drop.move, "Option up: a move");
    checkArray(drop.notes, @[], "nothing printed");
    checkArray(drop.debugNotes, @[], "even with debug rendering");
    CHECK(drop.paths.count == 0 && drop.urls.count == 0 && drop.subsongs.count == 0, "and nothing else");

    drop = [SimPlaylistDropPayload payloadFromPasteboard:board localCapture:capture localDragData:nil optionHeld:YES];
    CHECK_EQ(drop.kind, SimPlaylistDropKindCapture, "with Option");
    CHECK(!drop.move, "a copy");
}

void testLocalDragData() {
    g_context = "the source view's payload, no capture";
    NSPasteboard *board = boardWith(@[SimPlaylistPasteboardType, TidalBrowserPasteboardType],
                                    @[internalData(0, @[@"/tmp/drop/archived.flac"]), tidalData(@[@"tidal://track/1"])]);
    NSDictionary *local = @{@"sourcePlaylist": @(-1), @"indices": @[@0], @"paths": @[@"/tmp/drop/local.flac"]};
    SimPlaylistDropPayload *drop = [SimPlaylistDropPayload payloadFromPasteboard:board localCapture:nil localDragData:local optionHeld:YES];
    CHECK_EQ(drop.kind, SimPlaylistDropKindPaths, "its paths");
    checkArray(drop.paths, @[@"/tmp/drop/local.flac"], "the view's, not the pasteboard's, and not checked: -1 passes");
    CHECK(!drop.move, "no move without a capture");
    checkArray(drop.debugNotes, @[@"[SimPlaylist] DROP without snapshot: paths=1"], "the debug line");

    drop = [SimPlaylistDropPayload payloadFromPasteboard:board localCapture:nil localDragData:@{@"sourcePlaylist": @0} optionHeld:NO];
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "no paths: taken, with nothing to do, TIDAL not read");
    checkArray(drop.debugNotes, @[@"[SimPlaylist] DROP without snapshot: paths=0"], "the debug line");
}

void testEachKind() {
    g_context = "TIDAL";
    SimPlaylistDropPayload *drop = read(boardWith(@[TidalBrowserPasteboardType],
                                                  @[tidalData(@[@"tidal://track/3", @"tidal://track/1", @"tidal://track/2"])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "ordered URLs");
    checkArray(strings(drop.urls), @[@"tidal://track/3", @"tidal://track/1", @"tidal://track/2"], "in the browser's order");
    checkArray(drop.notes, @[@"[SimPlaylist] Tidal browser drop: 3 tracks"], "the line");

    g_context = "TIDAL, one that doesn't read";
    drop = read(boardWith(@[TidalBrowserPasteboardType], @[tidalData(@[@"tidal://track/9", kUnreadableURL, @"tidal://track/8"])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "the rest");
    checkArray(strings(drop.urls), @[@"tidal://track/9", @"tidal://track/8"], "in order");
    checkArray(drop.notes, @[@"[SimPlaylist] Tidal browser drop: 3 tracks"], "the line counts what came, as before");

    g_context = "locations";
    drop = read(boardWith(@[Fb2kLocationsPasteboardType],
                          @[plist(@[@[@"/tmp/drop/a.flac", @0], @[@"/tmp/drop/b.cue", @2]])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "locations");
    checkArray(drop.paths, @[@"/tmp/drop/a.flac", @"/tmp/drop/b.cue"], "the paths");
    checkArray(drop.subsongs, @[@0, @2], "and subsongs");
    checkArray(drop.notes, @[@"[SimPlaylist] fb2k locations drop: 2 tracks"], "the line");

    g_context = "one location";
    drop = read(boardWith(@[Fb2kLocationPasteboardType], @[plist(@[@"/tmp/drop/c.flac", @1])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "a location");
    checkArray(drop.paths, @[@"/tmp/drop/c.flac"], "its path");
    checkArray(drop.subsongs, @[@1], "and subsong");
    checkArray(drop.notes, @[@"[SimPlaylist] fb2k locations drop: 1 tracks"], "the line");

    g_context = "locations, entries that aren't";
    drop = read(boardWith(@[Fb2kLocationsPasteboardType],
                          @[plist(@[@[@"", @0], @[@"/tmp/drop/a.flac"], @[@"/tmp/drop/b.flac", @"1"], @"x", @[@"/tmp/drop/d.flac", @4]])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "the one that is");
    checkArray(drop.paths, @[@"/tmp/drop/d.flac"], "alone");
    checkArray(drop.subsongs, @[@4], "with its subsong");

    g_context = "file URLs";
    drop = read(boardWith(@[NSPasteboardTypeFileURL], @[kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "URLs");
    checkArray(strings(drop.urls), @[kFileA], "the file");
    checkArray(drop.notes, @[], "nothing printed");

    g_context = "web URL";
    drop = read(boardWith(@[NSPasteboardTypeURL], @[kWebA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "URLs");
    checkArray(strings(drop.urls), @[kWebA], "the URL");
    checkArray(drop.notes, @[@"[SimPlaylist] received URL drop, scheme: https"], "the line, with the scheme only");

    g_context = "string";
    drop = read(boardWith(@[NSPasteboardTypeString], @[@"tidal://track/1\n  tidal://track/2 \n\nhttps://example.com/b?sig=secret\n"]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "URLs");
    checkArray(strings(drop.urls), @[@"tidal://track/1", @"tidal://track/2", @"https://example.com/b?sig=secret"],
               "one per line, trimmed, in order");
    checkArray(drop.notes, @[@"[SimPlaylist] received string URL drop, scheme: tidal"], "one line, the first's scheme only");

    g_context = "string, the first line doesn't read";
    drop = read(boardWith(@[NSPasteboardTypeString], @[[kUnreadableURL stringByAppendingString:@"\nmixcloud://show/1"]]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "URLs");
    checkArray(strings(drop.urls), @[@"mixcloud://show/1"], "the one that does");
    checkArray(drop.notes, @[@"[SimPlaylist] received string URL drop, scheme: mixcloud"], "its scheme");

    // As a text, in an entity list that isn't all local, and as TIDAL's rows.
    g_context = "hosts in other scripts";
    for (NSString *address in @[@"http://\u0645\u0648\u0642\u0639.example/a.mp3", @"http://\u0e40\u0e27\u0e47\u0e1a.example/a.mp3",
                                @"http://\u05d0\u05ea\u05e8.example/a.mp3", @"http://\u0938\u093e\u0907\u091f.example/a.mp3",
                                @"https://\U0001F3B5.example/a b.mp3",
                                @"http://shm\u309b.example/a.mp3"]) {  // its text, with a space in the host, doesn't read again
        NSString *encoded = [NSURL URLWithString:address].absoluteString;
        CHECK([encoded containsString:@"://xn--"], "the system reads it");
        drop = read(boardWith(@[NSPasteboardTypeString], @[address]));
        CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "a text");
        checkArray(strings(drop.urls), @[encoded ?: @""], "its URL");
        CHECK_EQ(drop.notes.count, 1, "and its line");
        drop = read(boardWith(@[jl_pb::kEntities], @[entityData(@[@[address, @0], @[@"file:///tmp/drop/a b.flac", @0]])]));
        CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "an entity list");
        checkArray(strings(drop.urls), @[encoded ?: @"", @"file:///tmp/drop/a%20b.flac"], "both URLs");
        drop = read(boardWith(@[TidalBrowserPasteboardType], @[tidalData(@[address])]));
        checkArray(strings(drop.urls), @[encoded ?: @""], "TIDAL's rows");
    }
}

void testPriority() {
    g_context = "priority";
    NSData *payload = internalData(0, @[@"/tmp/drop/p.flac"]);
    NSData *tidal = tidalData(@[@"tidal://track/1"]);
    NSData *locations = plist(@[@[@"/tmp/drop/l.flac", @0]]);
    NSData *location = plist(@[@"/tmp/drop/one.flac", @3]);

    NSData *entities = entityData(@[@[@"file:///tmp/drop/e.flac", @1]]);

    SimPlaylistDropPayload *drop = read(boardWith(@[NSPasteboardTypeString, NSPasteboardTypeURL, NSPasteboardTypeFileURL,
                                                    Fb2kLocationsPasteboardType, TidalBrowserPasteboardType, SimPlaylistPasteboardType,
                                                    jl_pb::kEntities],
                                                  @[@"https://example.com/s", kWebA, kFileA, locations, tidal, payload, entities]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "the entity list before everything but a capture, whatever the declared order");
    checkArray(drop.paths, @[@"file:///tmp/drop/e.flac"], "its location");
    checkArray(drop.subsongs, @[@1], "and subsong");
    drop = [SimPlaylistDropPayload payloadFromPasteboard:boardWith(@[jl_pb::kEntities], @[entities])
                                            localCapture:nil
                                           localDragData:@{@"paths": @[@"/tmp/drop/local.flac"]}
                                              optionHeld:NO];
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "and before the source view's payload (D219)");

    drop = read(boardWith(@[NSPasteboardTypeString, NSPasteboardTypeURL, NSPasteboardTypeFileURL,
                            Fb2kLocationsPasteboardType, TidalBrowserPasteboardType, SimPlaylistPasteboardType],
                          @[@"https://example.com/s", kWebA, kFileA, locations, tidal, payload]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindPaths, "then the payload, whatever the declared order");
    checkArray(drop.paths, @[@"/tmp/drop/p.flac"], "its paths");

    drop = read(boardWith(@[NSPasteboardTypeString, NSPasteboardTypeURL, NSPasteboardTypeFileURL, Fb2kLocationsPasteboardType,
                            TidalBrowserPasteboardType],
                          @[@"https://example.com/s", kWebA, kFileA, locations, tidal]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "TIDAL next");

    drop = read(boardWith(@[NSPasteboardTypeString, NSPasteboardTypeURL, NSPasteboardTypeFileURL, Fb2kLocationsPasteboardType],
                          @[@"https://example.com/s", kWebA, kFileA, locations]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "then locations");
    checkArray(drop.paths, @[@"/tmp/drop/l.flac"], "which go before the file URL");

    drop = read(boardWith(@[Fb2kLocationPasteboardType, Fb2kLocationsPasteboardType], @[location, locations]));
    checkArray(drop.paths, @[@"/tmp/drop/l.flac"], "the list of locations before the one");

    drop = read(boardWith(@[NSPasteboardTypeString, NSPasteboardTypeURL, NSPasteboardTypeFileURL],
                          @[@"https://example.com/s", kWebA, kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "then file URLs");
    checkArray(strings(drop.urls), @[kFileA], "the file's");
    checkArray(drop.notes, @[], "nothing printed");

    drop = read(boardWith(@[NSPasteboardTypeString, NSPasteboardTypeURL], @[@"https://example.com/s", kWebA]));
    checkArray(strings(drop.urls), @[kWebA], "then the web URL, before the string");
    checkArray(drop.notes, @[@"[SimPlaylist] received URL drop, scheme: https"], "its line");
}

void testFallThrough() {
    g_context = "fall-through: the payload doesn't unarchive";
    NSData *junk = [@"junk" dataUsingEncoding:NSUTF8StringEncoding];
    SimPlaylistDropPayload *drop = read(boardWith(@[SimPlaylistPasteboardType, NSPasteboardTypeFileURL], @[junk, kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
    CHECK_EQ(drop.notes.count, 1, "one line");
    CHECK([drop.notes.firstObject hasPrefix:@"[SimPlaylist] Drag data unarchive failed: "] &&
              drop.notes.firstObject.length > [@"[SimPlaylist] Drag data unarchive failed: " length],
          "with the error's description");
    checkArray(drop.debugNotes, @[], "and no debug line");

    g_context = "fall-through: the payload's shape is wrong";
    drop = read(boardWith(@[SimPlaylistPasteboardType, TidalBrowserPasteboardType],
                          @[archived(@[@"/tmp/drop/a.flac"]), tidalData(@[@"tidal://track/1"])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "on to TIDAL");
    checkArray(drop.notes, (@[@"[SimPlaylist] Ignoring drag data with unexpected shape", @"[SimPlaylist] Tidal browser drop: 1 tracks"]),
               "both lines, in order");

    g_context = "fall-through: the internal type with nothing on it";
    drop = read(boardWith(@[SimPlaylistPasteboardType, NSPasteboardTypeFileURL], @[[NSNull null], kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
    checkArray(drop.notes, @[], "nothing printed");
    CHECK(read(boardWith(@[SimPlaylistPasteboardType], @[[NSNull null]])) == nil, "alone: not taken, nothing to say");

    g_context = "fall-through: TIDAL doesn't unarchive";
    drop = read(boardWith(@[TidalBrowserPasteboardType, Fb2kLocationPasteboardType], @[junk, plist(@[@"/tmp/drop/a.flac", @0])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "on to the locations");
    checkArray(drop.notes, @[@"[SimPlaylist] fb2k locations drop: 1 tracks"], "with their line only");
    CHECK(read(boardWith(@[TidalBrowserPasteboardType], @[junk])) == nil, "alone: not taken, nothing to say");

    g_context = "fall-through: TIDAL's hostile shapes";
    for (id root : {(id)@[@"tidal://track/1"], (id)@{@"urls": @"tidal://track/1"}, (id)@{@"urls": @[@"tidal://track/1", @1]},
                    (id)@{@"urls": @[]}}) {
        drop = read(boardWith(@[TidalBrowserPasteboardType, NSPasteboardTypeFileURL], @[archived(root), kFileA]));
        CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
        checkArray(drop.notes, @[], "nothing printed");
    }

    g_context = "fall-through: no TIDAL URL reads";
    drop = read(boardWith(@[TidalBrowserPasteboardType, NSPasteboardTypeFileURL], @[tidalData(@[kUnreadableURL]), kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
    checkArray(drop.notes, @[@"[SimPlaylist] Tidal browser drop: 1 tracks"], "after TIDAL's line, as before");
    drop = read(boardWith(@[TidalBrowserPasteboardType], @[tidalData(@[kUnreadableURL])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "alone: not taken");
    checkArray(drop.notes, @[@"[SimPlaylist] Tidal browser drop: 1 tracks"], "with the line");

    g_context = "fall-through: locations of the wrong shape";
    for (NSData *bad : {plist(@{@"a": @1}), plist(@[@[@"", @0]]), junk}) {
        drop = read(boardWith(@[Fb2kLocationsPasteboardType, NSPasteboardTypeFileURL], @[bad, kFileA]));
        CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
        checkArray(drop.notes, @[@"[SimPlaylist] Ignoring fb2k locations drop with unexpected shape"], "the line");
    }
    drop = read(boardWith(@[Fb2kLocationPasteboardType], @[plist(@[@"/tmp/drop/a.flac"])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "alone: not taken");
    checkArray(drop.notes, @[@"[SimPlaylist] Ignoring fb2k locations drop with unexpected shape"], "with the line");
}

// W10 (D219): the JL entity list. All local: the locations as they are, with their subsongs. Otherwise imported as URLs in
// the list's order. Each read prints its count, never a location.
void testEntities() {
    g_context = "entities, all local";
    SimPlaylistDropPayload *drop = read(boardWith(@[jl_pb::kEntities],
                                                  @[entityData(@[@[@"mac-volume://ab/b.cue", @2], @[@"file:///tmp/drop/a b.flac", @0],
                                                                 @[@"mac-volume://ab/b.cue", @1]])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "Locations");
    checkArray(drop.paths, @[@"mac-volume://ab/b.cue", @"file:///tmp/drop/a b.flac", @"mac-volume://ab/b.cue"],
               "the locations as written, in the list's order");
    checkArray(drop.subsongs, @[@2, @0, @1], "with their exact subsongs");
    checkArray(drop.notes, @[@"[SimPlaylist] Entity list drop: 3 tracks"], "the line, with no location");
    CHECK(drop.urls.count == 0 && drop.capture == nil, "and nothing else");

    g_context = "entities, remote";
    drop = read(boardWith(@[jl_pb::kEntities], @[entityData(@[@[@"tidal://track/3", @0], @[@"tidal://track/1", @0],
                                                              @[@"https://example.com/a.flac?sig=secret", @0]])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "ordered URLs");
    checkArray(strings(drop.urls), @[@"tidal://track/3", @"tidal://track/1", @"https://example.com/a.flac?sig=secret"],
               "in the list's order");
    checkArray(drop.notes, @[@"[SimPlaylist] Entity list drop: 3 tracks"], "the line, with no URL");

    g_context = "entities, mixed";
    drop = read(boardWith(@[jl_pb::kEntities], @[entityData(@[@[@"mixcloud://someone/some-mix/", @0]], @"mix")]));
    CHECK(drop.kind == SimPlaylistDropKindOrderedURLs, "a mix (S47): as a remote track");
    checkArray(strings(drop.urls), @[@"mixcloud://someone/some-mix/"], "its location");

    drop = read(boardWith(@[jl_pb::kEntities], @[entityData(@[@[@"file:///tmp/drop/a.flac", @0], @[@"tidal://track/1", @0]])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "not all local: ordered URLs");
    checkArray(strings(drop.urls), @[@"file:///tmp/drop/a.flac", @"tidal://track/1"], "in order");

    g_context = "entities, some left out";
    drop = read(boardWith(@[jl_pb::kEntities], @[entityData(@[@[@"ftp://example.com/x.flac", @0], @[@"file:///tmp/drop/a.flac", @4]])]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindLocations, "the rest");
    checkArray(drop.paths, @[@"file:///tmp/drop/a.flac"], "the one a drop takes");
    checkArray(drop.subsongs, @[@4], "with its subsong");
    checkArray(drop.notes, @[@"[SimPlaylist] Entity list drop: 1 tracks, 1 left out"], "and the line says what was left out");

    g_context = "entities, on several items";
    // One entity per item, item 1's repeated on item 0, as a writer of SimPlaylist's N+1 layout might: one track each.
    NSData *first = entityData(@[@[@"tidal://track/7", @0]]);
    std::vector<jl_pb::Entity> second(1);
    second[0].source = @"writer";
    second[0].kind = @"track";
    second[0].location = @"tidal://track/8";
    second[0].ordinal = 1;
    NSData *secondData = [NSPropertyListSerialization dataWithPropertyList:jl_pb::entitiesPlist(@"drag", second)
                                                                    format:NSPropertyListBinaryFormat_v1_0
                                                                   options:0
                                                                     error:nil];
    drop = read(boardOfItems(@[@{jl_pb::kEntities: first}, @{jl_pb::kEntities: first}, @{jl_pb::kEntities: secondData}]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "ordered URLs");
    checkArray(strings(drop.urls), @[@"tidal://track/7", @"tidal://track/8"], "each once, in order");
}

void testEntitiesFallThrough() {
    g_context = "fall-through: no entity reads";
    NSData *none = entityData(@[@[@"ftp://example.com/x.flac", @0]]);
    SimPlaylistDropPayload *drop = read(boardWith(@[jl_pb::kEntities, NSPasteboardTypeFileURL], @[none, kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
    checkArray(drop.notes, @[@"[SimPlaylist] Ignoring entity list drop with unexpected shape"], "with the line");
    drop = read(boardWith(@[jl_pb::kEntities], @[none]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "alone: not taken");
    checkArray(drop.notes, @[@"[SimPlaylist] Ignoring entity list drop with unexpected shape"], "with the line");

    g_context = "fall-through: entities of the wrong shape";
    NSData *junk = [@"junk" dataUsingEncoding:NSUTF8StringEncoding];
    for (NSData *bad : {plist(@{@"a": @1}), plist(@[@"tidal://track/1"]), junk}) {
        drop = read(boardWith(@[jl_pb::kEntities, TidalBrowserPasteboardType], @[bad, tidalData(@[@"tidal://track/2"])]));
        CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "on to TIDAL's rows");
        checkArray(strings(drop.urls), @[@"tidal://track/2"], "TIDAL's");
        checkArray(drop.notes, (@[@"[SimPlaylist] Ignoring entity list drop with unexpected shape",
                                  @"[SimPlaylist] Tidal browser drop: 1 tracks"]),
                   "both lines, in order");
    }

    g_context = "fall-through: an empty list";
    drop = read(boardWith(@[jl_pb::kEntities, NSPasteboardTypeFileURL], @[plist(@[]), kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
    checkArray(drop.notes, @[], "nothing printed");
    CHECK(read(boardWith(@[jl_pb::kEntities], @[plist(@[])])) == nil, "alone: not taken, nothing to say");
    // The reader counts a declared type with no value as one left out (jl_pasteboard.h), so this one says so.
    drop = read(boardWith(@[jl_pb::kEntities], @[[NSNull null]]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "the type with nothing on it: not taken");
    checkArray(drop.notes, @[@"[SimPlaylist] Ignoring entity list drop with unexpected shape"], "with the line");

    g_context = "fall-through: entity URLs that don't read";
    drop = read(boardWith(@[jl_pb::kEntities, NSPasteboardTypeFileURL], @[entityData(@[@[kUnreadableURL, @0]]), kFileA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "on to the file URL");
    checkArray(drop.notes, @[@"[SimPlaylist] Entity list drop: 1 tracks"], "after the entity list's line, as TIDAL's does");
}

// TIDAL's legacy rows as the TIDAL browser writes them today (main's TidalBrowserController.mm, pasteboardWriterForRow:):
// an item per row, each with its own row's URL, the archive of every row's, and every row's URL as text. The same URLs, in
// its order, as before W10, from item 0.
void testTidalAsTidalWritesIt() {
    g_context = "TIDAL as it writes its rows";
    NSArray<NSString *> *urls = @[@"tidal://track/30", @"tidal://track/10", @"tidal://track/20"];
    NSData *archive = tidalData(urls);
    NSString *text = [urls componentsJoinedByString:@"\n"];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *url in urls) {
        [items addObject:@{NSPasteboardTypeURL: url, TidalBrowserPasteboardType: archive, NSPasteboardTypeString: text}];
    }
    SimPlaylistDropPayload *drop = read(boardOfItems(items));
    CHECK_EQ(drop.kind, SimPlaylistDropKindOrderedURLs, "ordered URLs");
    checkArray(strings(drop.urls), urls, "the same URLs, in the browser's order");
    checkArray(drop.notes, @[@"[SimPlaylist] Tidal browser drop: 3 tracks"], "the line as before");

    g_context = "TIDAL's rows, item 0 only";
    drop = read(boardOfItems(@[@{NSPasteboardTypeURL: @"tidal://track/30"},
                               @{NSPasteboardTypeURL: @"tidal://track/10", TidalBrowserPasteboardType: archive}]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindURLs, "rows on item 1 only aren't read (no TIDAL build writes that): its URLs");
    checkArray(drop.notes, @[@"[SimPlaylist] received URL drop, scheme: tidal"], "with their line");
}

void testTakenWithNothing() {
    g_context = "taken, with nothing to do";
    SimPlaylistDropPayload *drop = read(boardWith(@[NSPasteboardTypeFileURL, NSPasteboardTypeURL], @[[NSNull null], kWebA]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "a file-URL type with no URL, the web URL not read");
    checkArray(drop.notes, @[], "nothing printed");

    drop = read(boardWith(@[NSPasteboardTypeURL, NSPasteboardTypeString], @[[NSNull null], @"https://example.com/s"]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "a URL type with no URL, the string not read");
    checkArray(drop.notes, @[], "nothing printed");

    drop = read(boardWith(@[NSPasteboardTypeString], @[@"a line of text"]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "a string that isn't a URL");
    checkArray(drop.notes, @[], "nothing printed");

    drop = read(boardWith(@[NSPasteboardTypeString], @[@"ftp://example.com/a.flac"]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "nor one of another scheme");

    drop = read(boardWith(@[NSPasteboardTypeString], @[kUnreadableURL]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindNothing, "a supported URL string none of whose lines reads");
    checkArray(drop.notes, @[], "nothing printed");
    CHECK(drop.urls.count == 0 && drop.paths.count == 0 && drop.capture == nil, "and nothing to act on");
}

void testNotTaken() {
    g_context = "not taken";
    CHECK(read(boardWith(@[], @[])) == nil, "an empty pasteboard");
    CHECK(read(boardWith(@[@"com.example.other"], @[@"x"])) == nil, "a type no drop reads");
}

void testValidation() {
    g_context = "validation";
    NSDictionary *valid = @{@"sourcePlaylist": @0, @"sourceRef": @"{ref}", @"indices": @[@0, @5], @"paths": @[@"/tmp/drop/a.flac"]};
    CHECK([SimPlaylistDropPayload validatedInternalData:valid] == valid, "the full shape, as it is");
    CHECK([SimPlaylistDropPayload validatedInternalData:@{}] != nil, "every key optional");
    CHECK([SimPlaylistDropPayload validatedInternalData:@{@"paths": @[@"/tmp/drop/a.flac"]}] != nil, "paths alone");

    g_context = "validation, the hostile set";
    const struct {
        id root;
        const char *what;
    } hostile[] = {
        {nil, "nothing"},
        {@[@{@"paths": @[]}], "an array root"},
        {@"paths", "a string root"},
        {@{@"sourcePlaylist": @(-1)}, "sourcePlaylist negative"},
        {@{@"sourcePlaylist": @"0"}, "sourcePlaylist a string"},
        {@{@"sourcePlaylist": @0, @"sourceRef": @7}, "sourceRef a number"},
        {@{@"indices": @[@0]}, "indices without sourcePlaylist"},
        {@{@"sourcePlaylist": @0, @"indices": @"0"}, "indices a string"},
        {@{@"sourcePlaylist": @0, @"indices": @[@0, @"1"]}, "an index a string"},
        {@{@"sourcePlaylist": @0, @"indices": @[@(-1)]}, "an index negative"},
        {@{@"sourcePlaylist": @0, @"indices": @[@(NSNotFound)]}, "an index NSNotFound"},
        {@{@"paths": @"/tmp/drop/a.flac"}, "paths a string"},
        {@{@"paths": @[@"/tmp/drop/a.flac", @1]}, "a path a number"},
        {@{@"sourcePlaylist": @0, @"indices": numbersOfCount(1000001)}, "a million and one indices"},
        {@{@"paths": stringsOfCount(1000001)}, "a million and one paths"},
    };
    for (const auto &entry : hostile) {
        CHECK([SimPlaylistDropPayload validatedInternalData:entry.root] == nil, entry.what);
    }
    NSDictionary *atCap = @{@"sourcePlaylist": @0, @"indices": numbersOfCount(1000000)};
    CHECK([SimPlaylistDropPayload validatedInternalData:atCap] != nil, "a million indices pass");

    g_context = "validation, through a drop";
    SimPlaylistDropPayload *drop = read(boardWith(@[SimPlaylistPasteboardType], @[archived(@{@"paths": @"/tmp/drop/a.flac"})]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "a string for paths: not taken");
    checkArray(drop.notes, @[@"[SimPlaylist] Ignoring drag data with unexpected shape"], "and said so");
    drop = read(boardWith(@[SimPlaylistPasteboardType], @[archived(@{@"paths": @[@"/tmp/drop/a.flac"], @"id": [NSUUID UUID]})]));
    CHECK_EQ(drop.kind, SimPlaylistDropKindRefused, "a class the unarchive doesn't allow: not taken");
    CHECK_EQ(drop.notes.count, 1, "one line");
    CHECK([drop.notes.firstObject hasPrefix:@"[SimPlaylist] Drag data unarchive failed: "], "the unarchive's");
}

void testSupportedURLString() {
    g_context = "supported URL strings";
    for (NSString *yes : {@"http://example.com/a", @"https://example.com/a", @"tidal://track/1", @"soundcloud://sounds/1",
                          @"mixcloud://show/1"}) {
        CHECK([SimPlaylistDropPayload isSupportedURLString:yes], yes.UTF8String);
    }
    for (NSString *no : {@"HTTP://example.com/a", @" http://example.com/a", @"ftp://example.com/a", @"file:///tmp/drop/a.flac",
                         @"/tmp/drop/a.flac", @""}) {
        CHECK(![SimPlaylistDropPayload isSupportedURLString:no], no.UTF8String);
    }
    CHECK(![SimPlaylistDropPayload isSupportedURLString:nil], "nil");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        g_boards = [NSMutableArray array];
        testTypeStrings();
        testEncoder();
        testRoundTrip();
        testBoundPanelOffActive();
        testCapture();
        testLocalDragData();
        testEachKind();
        testPriority();
        testFallThrough();
        testEntities();
        testEntitiesFallThrough();
        testTidalAsTidalWritesIt();
        testTakenWithNothing();
        testNotTaken();
        testValidation();
        testSupportedURLString();
        for (NSPasteboard *board in g_boards) [board releaseGlobally];
    }
    TEST_MAIN_END();
}
