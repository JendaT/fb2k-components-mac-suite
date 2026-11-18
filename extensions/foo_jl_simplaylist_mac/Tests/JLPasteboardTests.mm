//
//  JLPasteboardTests.mm
//  foo_simplaylist_mac
//
//  shared/jl_pasteboard.h, the drag contract (p7-design W9, 3.10, D219), on pasteboards of the suite's own, each with a
//  unique name: one array on item 0 (SimPlaylist's N+1 item layout); an array per item; the N+1 dedupe and the first of
//  a repeated ordinal; two drag ids, the first kept; a container through a data provider, expanded in place; an entity
//  with no location taking its item's public.url (a file URL unescaped, a promised URL read only at the drop); allLocal;
//  the legacy TIDAL shape, its cap and a wrong root (DragPayloadTests.mm's cases, which W10 retired with DragPayload.h),
//  from item 0 only;
//  class, shape and scheme rejects; a hover that reads no data; the cap at a small size; no entities at all; the
//  writer's keys and a round trip. No SDK; run by Scripts/build.sh.
//
// TEST_FRAMEWORKS: AppKit

#import <Cocoa/Cocoa.h>
#include "../../../shared/jl_pasteboard.h"
#import "TestHarness.h"

#include <vector>

using namespace jl_pb;

// A data provider that counts its calls and gives, for each type, what it was told to.
@interface JLPasteboardTestProvider : NSObject <NSPasteboardItemDataProvider>
@property (nonatomic) int calls;
@property (nonatomic, strong) id entities;   // a property list for kEntities
@property (nonatomic, copy) NSString *url;   // a string for public.url
@end

@implementation JLPasteboardTestProvider
- (void)pasteboard:(NSPasteboard *)pasteboard item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    self.calls++;
    if ([type isEqualToString:kEntities] && self.entities) {
        [item setPropertyList:self.entities forType:type];
    } else if ([type isEqualToString:NSPasteboardTypeURL] && self.url) {
        [item setString:self.url forType:type];
    }
}
@end

namespace {

#define CHECK_STR(actual, expected, what) CHECK([(actual) isEqualToString:(expected)], what)

// Every pasteboard a test made, released at the end.
NSMutableArray<NSPasteboard *> *g_boards;

NSPasteboard *boardWith(NSArray<NSPasteboardItem *> *items) {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [g_boards addObject:board];
    [board clearContents];
    if (items.count > 0) [board writeObjects:items];
    return board;
}

// An item with this value under kEntities (nil for none), and a public.url when given.
NSPasteboardItem *itemWith(id entities, NSString *url) {
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    if (entities) [item setPropertyList:entities forType:kEntities];
    if (url) [item setString:url forType:NSPasteboardTypeURL];
    return item;
}

Entity track(NSUInteger ordinal, NSString *location, uint32_t subsong = 0) {
    Entity entity;
    entity.source = @"{source}";
    entity.kind = @"track";
    entity.location = location;
    entity.subsong = subsong;
    entity.ordinal = ordinal;
    return entity;
}

// A raw entity dictionary, for shapes the writer doesn't make.
NSMutableDictionary *raw(NSString *drag, long long ordinal, NSString *location) {
    NSMutableDictionary *entity = [@{@"v": @1, @"drag": drag, @"ord": @(ordinal), @"src": @"{source}", @"kind": @"track"}
        mutableCopy];
    if (location) entity[@"loc"] = location;
    return entity;
}

NSData *archived(id root) {
    return [NSKeyedArchiver archivedDataWithRootObject:root requiringSecureCoding:YES error:nil];
}

NSArray<NSString *> *stringsOfCount(NSUInteger count) {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [out addObject:@"tidal://track/1"];
    return out;
}

NSString *const kFileA = @"file:///tmp/drop/a.flac";
NSString *const kFileB = @"file:///tmp/drop/b.cue";
NSString *const kVolumeC = @"mac-volume://VOLUME/drop/c.flac";
NSString *const kTidal7 = @"tidal://track/7";
NSString *const kTidal8 = @"tidal://track/8";
NSString *const kTidal9 = @"tidal://track/9";

void testOneArrayOnItem0() {
    g_context = "one array on item 0";
    // SimPlaylist's layout: item 0 carries the whole list beside its file URL, then every file's own item.
    NSArray *plist = entitiesPlist(newDragId(), {track(0, kFileA), track(1, kFileB, 2), track(2, kVolumeC)});
    NSPasteboard *board = boardWith(@[itemWith(plist, kFileA), itemWith(nil, kFileA), itemWith(nil, kFileB),
                                      itemWith(nil, @"file:///tmp/drop/c.flac")]);
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (!drop) return;
    checkArray(drop->locations, (@[kFileA, kFileB, kVolumeC]), "locations in the drag's order");
    checkArray(drop->subsongs, (@[@0, @2, @0]), "each with its subsong");
    CHECK(drop->allLocal, "all local");
    CHECK(!drop->legacyTidal, "no legacy TIDAL type");
    CHECK_EQ(drop->rejected, 0, "nothing left out");
}

void testPerItemArrays() {
    g_context = "an array per item";
    NSString *drag = newDragId();
    // Items in another order than the ordinals: the read sorts by ordinal.
    NSPasteboard *board = boardWith(@[itemWith(entitiesPlist(drag, {track(2, kTidal9)}), kTidal9),
                                      itemWith(entitiesPlist(drag, {track(0, kTidal7)}), kTidal7),
                                      itemWith(entitiesPlist(drag, {track(1, kFileA, 1)}), kFileA)]);
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (!drop) return;
    checkArray(drop->locations, (@[kTidal7, kFileA, kTidal9]), "sorted by ordinal");
    checkArray(drop->subsongs, (@[@0, @1, @0]), "subsongs follow");
    CHECK(!drop->allLocal, "a remote one: not all local");
    CHECK_EQ(drop->rejected, 0, "nothing left out");
}

void testDedupe() {
    g_context = "N+1 dedupe";
    NSString *drag = newDragId();
    NSArray *first = entitiesPlist(drag, {track(0, kTidal7)});
    // Item 0 repeats item 1's entity, as an N+1 writer with one entity per item would.
    NSPasteboard *board = boardWith(@[itemWith(first, kTidal7), itemWith(first, kTidal7),
                                      itemWith(entitiesPlist(drag, {track(1, kTidal8)}), kTidal8),
                                      itemWith(entitiesPlist(drag, {track(2, kTidal9)}), kTidal9)]);
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal7, kTidal8, kTidal9]), "each ordinal once");
        CHECK_EQ(drop->rejected, 0, "a repeat isn't a reject");
    }

    g_context = "a repeated ordinal";
    board = boardWith(@[itemWith(@[raw(drag, 0, kTidal7), raw(drag, 1, kTidal8), raw(drag, 0, kTidal9)], nil),
                        itemWith(@[raw(drag, 1, kFileA)], nil)]);
    drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (drop) checkArray(drop->locations, (@[kTidal7, kTidal8]), "the first met of each ordinal kept");
}

void testTwoDragIds() {
    g_context = "two drag ids";
    NSPasteboard *board = boardWith(@[itemWith(entitiesPlist(@"drag-a", {track(0, kTidal7), track(1, kTidal8)}), nil),
                                      itemWith(entitiesPlist(@"drag-b", {track(0, kFileA), track(1, kFileB),
                                                                         track(2, kVolumeC)}),
                                               nil)]);
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal7, kTidal8]), "the first drag id kept");
        CHECK_EQ(drop->rejected, 3, "the other drag's three left out");
    }

    g_context = "two drag ids, the first entry malformed";
    NSMutableDictionary *noDrag = raw(@"drag-a", 0, kTidal7);
    [noDrag removeObjectForKey:@"drag"];
    board = boardWith(@[itemWith(@[noDrag, raw(@"drag-b", 1, kTidal8), raw(@"drag-a", 2, kTidal9)], nil)]);
    drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal8]), "the first drag id of a well-formed entity");
        CHECK_EQ(drop->rejected, 2, "the malformed one and the other drag's");
    }
}

void testContainer() {
    g_context = "a container through a data provider";
    NSString *drag = newDragId();
    Entity album;
    album.source = @"{source}";
    album.kind = @"album";
    album.identifier = @"album-1";
    album.location = @"tidal://album/1";  // not used: the contents are
    album.ordinal = 1;
    album.contents = @[@{@"loc": kTidal7}, @{@"loc": kFileB, @"sub": @3}, @{@"loc": kTidal8, @"sub": @0}];
    JLPasteboardTestProvider *provider = [[JLPasteboardTestProvider alloc] init];
    provider.entities = entitiesPlist(drag, {album});
    NSPasteboardItem *promised = [[NSPasteboardItem alloc] init];
    [promised setDataProvider:provider forTypes:@[kEntities]];
    NSPasteboard *board = boardWith(@[itemWith(entitiesPlist(drag, {track(0, kFileA)}), nil), promised,
                                      itemWith(entitiesPlist(drag, {track(2, kTidal9)}), nil)]);
    CHECK(hoverHasOrderedTypes(board.types), "ordered by its types");
    CHECK_EQ(provider.calls, 0, "the hover ran no provider");
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK_EQ(provider.calls, 1, "the drop ran it once");
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kFileA, kTidal7, kFileB, kTidal8, kTidal9]), "expanded in its place");
        checkArray(drop->subsongs, (@[@0, @0, @3, @0, @0]), "with the contents' subsongs");
        CHECK_EQ(drop->rejected, 0, "nothing left out");
    }

    g_context = "a container's bad entries";
    NSArray *contents = @[@{@"loc": kTidal7}, @{@"sub": @1}, @{@"loc": @"ftp://host/a.flac"}, @"tidal://track/2",
                          @{@"loc": kTidal8, @"sub": @-1}, @{@"loc": kTidal9}];
    NSMutableDictionary *container = raw(drag, 0, nil);
    container[@"locs"] = contents;
    drop = readEntities(boardWith(@[itemWith(@[container], nil)]));
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal7, kTidal9]), "the good ones, in order");
        CHECK_EQ(drop->rejected, 4, "no location, a scheme, not a dictionary, a negative subsong");
    }

    g_context = "an empty container";
    container[@"locs"] = @[];
    container[@"loc"] = kTidal7;
    drop = readEntities(boardWith(@[itemWith(@[container], kTidal8)]));
    CHECK(drop.has_value(), "read");
    if (drop) {
        CHECK_EQ(drop->locations.count, 0, "nothing, not its loc nor its item's URL");
        CHECK_EQ(drop->rejected, 0, "and nothing left out");
        CHECK(!drop->allLocal, "nothing isn't all local");
    }
}

void testLocationFallback() {
    g_context = "no location: the item's public.url";
    NSString *drag = newDragId();
    Entity remote = track(0, nil);
    Entity file = track(1, nil, 3);
    Entity none = track(2, nil);
    JLPasteboardTestProvider *provider = [[JLPasteboardTestProvider alloc] init];
    provider.url = kTidal8;
    NSPasteboardItem *promisedURL = itemWith(entitiesPlist(drag, {track(3, nil)}), nil);
    [promisedURL setDataProvider:provider forTypes:@[NSPasteboardTypeURL]];
    NSPasteboard *board = boardWith(@[itemWith(entitiesPlist(drag, {remote}), kTidal7),
                                      itemWith(entitiesPlist(drag, {file}), @"file:///tmp/drop/a%20b%23.flac"),
                                      itemWith(entitiesPlist(drag, {none}), nil), promisedURL]);
    CHECK_EQ(provider.calls, 0, "a promised URL isn't asked for before the drop");
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal7, @"file:///tmp/drop/a b#.flac", kTidal8]),
                   "the URL as it is; a file URL in foobar2000's form; a promised one asked for");
        checkArray(drop->subsongs, (@[@0, @3, @0]), "the entity's subsong kept");
        CHECK_EQ(drop->rejected, 1, "an item with no URL: left out");
    }
    CHECK_EQ(provider.calls, 1, "asked once");

    g_context = "a location wins over the URL";
    drop = readEntities(boardWith(@[itemWith(entitiesPlist(drag, {track(0, kTidal9)}), kTidal7)]));
    CHECK(drop.has_value(), "read");
    if (drop) checkArray(drop->locations, (@[kTidal9]), "its loc, not the item's URL");
}

void testAllLocal() {
    g_context = "allLocal";
    NSString *drag = newDragId();
    std::optional<OrderedDrop> drop =
        readEntities(boardWith(@[itemWith(entitiesPlist(drag, {track(0, kFileA), track(1, kVolumeC)}), nil)]));
    CHECK(drop && drop->allLocal, "file and mac-volume: local");
    drop = readEntities(boardWith(@[itemWith(entitiesPlist(drag, {track(0, kFileA), track(1, @"https://example.com/a")}),
                                             nil)]));
    CHECK(drop && !drop->allLocal, "one web URL: not");
    drop = readEntities(boardWith(@[itemWith(entitiesPlist(drag, {track(0, @"ftp://host/a")}), nil)]));
    CHECK(drop && !drop->allLocal && drop->locations.count == 0, "nothing read: not");
}

void testLegacyTidal() {
    g_context = "legacy TIDAL: the shape";
    NSArray<NSString *> *urls = @[kTidal7, kTidal8];
    auto boardWithRows = [](NSData *data) {
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        [item setData:data forType:kLegacyTidalRows];
        [item setString:kTidal7 forType:NSPasteboardTypeURL];
        return boardWith(@[item]);
    };
    checkArray(readLegacyTidal(boardWithRows(archived(@{@"urls": urls}))), urls, "urls alone");
    // What the TIDAL browser actually sends.
    checkArray(readLegacyTidal(boardWithRows(archived(@{@"type": @"tracks", @"urls": urls}))), urls, "extra key passes");
    NSArray<NSString *> *empty = readLegacyTidal(boardWithRows(archived(@{@"urls": @[]})));
    CHECK(empty != nil && empty.count == 0, "an empty array is a valid shape");

    g_context = "legacy TIDAL: a wrong root";
    CHECK(readLegacyTidal(boardWithRows(archived(@[kTidal7]))) == nil, "array root");
    CHECK(readLegacyTidal(boardWithRows(archived(kTidal7))) == nil, "string root");
    CHECK(readLegacyTidal(boardWithRows(archived(@{@"urls": @[@1]}))) == nil, "a number: not an allowed class");
    CHECK(readLegacyTidal(boardWithRows([@"not an archive" dataUsingEncoding:NSUTF8StringEncoding])) == nil,
          "not an archive");
    CHECK(detail::validatedLegacyTidalURLs(nil) == nil, "nil root");

    g_context = "legacy TIDAL: wrong urls and elements";
    CHECK(readLegacyTidal(boardWithRows(archived(@{@"type": @"tracks"}))) == nil, "urls missing");
    CHECK(readLegacyTidal(boardWithRows(archived(@{@"urls": kTidal7}))) == nil, "string urls");
    CHECK(readLegacyTidal(boardWithRows(archived(@{@"urls": @{@"a": @"b"}}))) == nil, "dictionary urls");
    CHECK(detail::validatedLegacyTidalURLs(@{@"urls": @[kTidal7, @42]}) == nil, "number element");
    CHECK(readLegacyTidal(boardWithRows(archived(@{@"urls": @[@[kTidal7]]}))) == nil, "nested array element");

    g_context = "legacy TIDAL: the cap";
    CHECK_EQ(detail::validatedLegacyTidalURLs(@{@"urls": stringsOfCount(kMaxEntities)}).count, kMaxEntities,
             "at the cap passes");
    CHECK(detail::validatedLegacyTidalURLs(@{@"urls": stringsOfCount(kMaxEntities + 1)}) == nil,
          "over the cap is rejected");
    CHECK_EQ(kMaxEntities, 1000000, "the cap DragPayload.h had");

    g_context = "legacy TIDAL: item 0 only";
    NSPasteboardItem *second = [[NSPasteboardItem alloc] init];
    [second setData:archived(@{@"urls": urls}) forType:kLegacyTidalRows];
    NSPasteboard *board = boardWith(@[itemWith(nil, kTidal7), second]);
    CHECK([board.types containsObject:kLegacyTidalRows], "the board has the type, on item 1");
    CHECK(readLegacyTidal(board) == nil, "not read from item 1");
    CHECK(readLegacyTidal(boardWith(@[itemWith(nil, kTidal7)])) == nil, "no type: nil");

    g_context = "legacy TIDAL beside entities";
    NSPasteboardItem *both = itemWith(entitiesPlist(newDragId(), {track(0, kTidal9)}), kTidal9);
    [both setData:archived(@{@"urls": @[kTidal9]}) forType:kLegacyTidalRows];
    std::optional<OrderedDrop> drop = readEntities(boardWith(@[both]));
    CHECK(drop && drop->legacyTidal, "item 0 declares both: flagged");
    if (drop) checkArray(drop->locations, (@[kTidal9]), "the entities read");
}

void testClassRejects() {
    g_context = "class rejects";
    NSString *drag = @"drag";
    NSMutableDictionary *withData = raw(drag, 1, kTidal8);
    withData[@"extra"] = [NSData dataWithBytes:"x" length:1];
    NSMutableDictionary *withDate = raw(drag, 2, kTidal8);
    withDate[@"extra"] = [NSDate dateWithTimeIntervalSince1970:0];
    NSMutableDictionary *dataInLocs = raw(drag, 3, nil);
    dataInLocs[@"locs"] = @[@{@"loc": kTidal8, @"art": [NSData data]}];
    NSMutableDictionary *tooDeep = raw(drag, 4, kTidal8);
    tooDeep[@"extra"] = @{@"a": @[@{@"b": @1}]};
    NSMutableDictionary *nestedOk = raw(drag, 5, kTidal9);
    nestedOk[@"extra"] = @{@"a": @[@1]};
    NSArray *entries = @[raw(drag, 0, kTidal7), withData, withDate, dataInLocs, tooDeep, nestedOk, @"tidal://track/1",
                         @[raw(drag, 6, kTidal7)]];
    std::optional<OrderedDrop> drop = readEntities(boardWith(@[itemWith(entries, nil)]));
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal7, kTidal9]), "the plain one and the one nested within the depth");
        CHECK_EQ(drop->rejected, 6, "data, a date, data in locs, too deep, a string, an array");
    }

    g_context = "an item's value refused whole";
    NSPasteboardItem *dictionaryRoot = itemWith(@{@"entities": @[raw(drag, 0, kTidal7)]}, nil);
    NSPasteboardItem *garbage = [[NSPasteboardItem alloc] init];
    const unsigned char bytes[] = {0xFF, 0x00, 0x01, 0xFE};
    [garbage setData:[NSData dataWithBytes:bytes length:sizeof(bytes)] forType:kEntities];
    drop = readEntities(boardWith(@[dictionaryRoot, garbage, itemWith(@[raw(drag, 1, kTidal8)], nil)]));
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal8]), "the third item's entity read");
        CHECK_EQ(drop->rejected, 2, "a dictionary root and bytes that aren't a property list, one each");
    }

    g_context = "shape rejects";
    std::vector<NSMutableDictionary *> bad;
    auto without = [&](NSString *key) {
        NSMutableDictionary *entity = raw(drag, 10, kTidal7);
        [entity removeObjectForKey:key];
        bad.push_back(entity);
    };
    auto with = [&](NSString *key, id value) {
        NSMutableDictionary *entity = raw(drag, 10, kTidal7);
        entity[key] = value;
        bad.push_back(entity);
    };
    without(@"v");
    without(@"ord");
    without(@"src");
    without(@"kind");
    with(@"v", @0);
    with(@"v", @"1");
    with(@"ord", @-1);
    with(@"ord", @1.5);
    with(@"ord", @"0");
    with(@"src", @7);
    with(@"kind", @[]);
    with(@"id", @9);
    with(@"loc", @9);
    with(@"sub", @-1);
    with(@"sub", @(4294967296LL));
    with(@"sub", @0.5);
    with(@"locs", @{@"loc": kTidal7});
    with(@"drag", @1);
    NSMutableArray *badEntries = [NSMutableArray array];
    for (NSMutableDictionary *entity : bad) [badEntries addObject:entity];
    NSMutableDictionary *later = raw(drag, 0, kTidal8);
    later[@"v"] = @2;
    later[@"future"] = @"a key a later version adds";
    NSMutableDictionary *maxSub = raw(drag, 1, kTidal9);
    maxSub[@"sub"] = @(4294967295LL);
    [badEntries addObject:later];
    [badEntries addObject:maxSub];
    drop = readEntities(boardWith(@[itemWith(badEntries, nil)]));
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal8, kTidal9]), "a later version's entity and the largest subsong read");
        checkArray(drop->subsongs, (@[@0, @4294967295LL]), "their subsongs");
        CHECK_EQ(drop->rejected, bad.size(), "every malformed one left out");
    }
}

void testSchemes() {
    g_context = "scheme rejects";
    NSString *drag = @"drag";
    NSArray *locations = @[@"ftp://host/a.flac", @"javascript:alert(1)", @"smb://host/share/a.flac", @"/tmp/drop/a.flac",
                           @"file://", @"FILE:///tmp/drop/a.flac", @"Tidal://track/1", @""];
    NSMutableArray *entries = [NSMutableArray arrayWithObject:raw(drag, 0, kTidal7)];
    for (NSUInteger i = 0; i < locations.count; i++) [entries addObject:raw(drag, (long long)i + 1, locations[i])];
    std::optional<OrderedDrop> drop = readEntities(boardWith(@[itemWith(entries, @"ftp://host/fallback.flac")]));
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kTidal7]), "only the allowed scheme");
        CHECK_EQ(drop->rejected, locations.count, "every other left out");
    }
    drop = readEntities(boardWith(@[itemWith(@[raw(drag, 0, nil)], @"ftp://host/fallback.flac")]));
    CHECK(drop && drop->locations.count == 0 && drop->rejected == 1, "a fallback URL of another scheme: left out");

    g_context = "isAllowedLocation and isLocalLocation";
    struct Row {
        NSString *location;
        bool allowed;
        bool local;
    };
    const Row rows[] = {
        {kFileA, true, true},
        {kVolumeC, true, true},
        {kTidal7, true, false},
        {@"soundcloud://track/1", true, false},
        {@"mixcloud://show/1", true, false},
        {@"http://example.com/a.mp3", true, false},
        {@"https://example.com/a.mp3", true, false},
        {@"ftp://host/a.flac", false, false},
        {@"file://", false, false},
        {@"mac-volume://", false, false},
        {@"FILE:///tmp/a.flac", false, false},
        {@"/tmp/a.flac", false, false},
        {@"", false, false},
        {nil, false, false},
    };
    for (const Row &row : rows) {
        const std::string label = row.location ? row.location.UTF8String : "nil";
        CHECK(isAllowedLocation(row.location) == row.allowed, ("allowed: " + label).c_str());
        CHECK(isLocalLocation(row.location) == row.local, ("local: " + label).c_str());
    }
    CHECK(!isAllowedLocation((NSString *)(id)@7), "a number isn't a location");
}

void testHover() {
    g_context = "a hover reads no data";
    JLPasteboardTestProvider *provider = [[JLPasteboardTestProvider alloc] init];
    provider.entities = entitiesPlist(@"drag", {track(0, kTidal7)});
    provider.url = kTidal7;
    NSPasteboardItem *promised = [[NSPasteboardItem alloc] init];
    [promised setDataProvider:provider forTypes:@[kEntities, NSPasteboardTypeURL]];
    NSPasteboard *board = boardWith(@[promised]);
    CHECK(hoverHasOrderedTypes(board.types), "entities by type");
    CHECK_EQ(provider.calls, 0, "no provider ran");

    NSPasteboardItem *legacy = [[NSPasteboardItem alloc] init];
    [legacy setDataProvider:provider forTypes:@[kLegacyTidalRows]];
    CHECK(hoverHasOrderedTypes(boardWith(@[legacy]).types), "the legacy TIDAL type by type");
    CHECK_EQ(provider.calls, 0, "no provider ran");

    CHECK(!hoverHasOrderedTypes(boardWith(@[itemWith(nil, kTidal7)]).types), "a URL alone isn't ordered");
    CHECK(!hoverHasOrderedTypes(@[]), "no types");
    CHECK(!hoverHasOrderedTypes(nil), "nil");
}

void testCap() {
    g_context = "the cap, at 3";
    NSString *drag = @"drag";
    NSArray *three = entitiesPlist(drag, {track(0, kTidal7), track(1, kTidal8), track(2, kTidal9)});
    std::optional<OrderedDrop> drop = detail::readEntities(boardWith(@[itemWith(three, nil)]), 3);
    CHECK(drop && drop->locations.count == 3, "at the cap: read");

    NSArray *four = entitiesPlist(drag, {track(0, kTidal7), track(1, kTidal8), track(2, kTidal9), track(3, kFileA)});
    drop = detail::readEntities(boardWith(@[itemWith(four, nil)]), 3);
    CHECK(drop.has_value(), "over it on one item: an answer");
    if (drop) {
        CHECK_EQ(drop->locations.count, 0, "refused whole");
        CHECK_EQ(drop->rejected, 4, "every entity met");
    }

    NSMutableArray *threeAndBad = [three mutableCopy];
    [threeAndBad addObject:@"not an entity"];
    drop = detail::readEntities(boardWith(@[itemWith(threeAndBad, nil)]), 3);
    CHECK(drop && drop->locations.count == 0 && drop->rejected == 4,
          "four met, one of them malformed: refused whole, as the cap counts what is met");

    NSArray *firstTwo = entitiesPlist(drag, {track(0, kTidal7), track(1, kTidal8)});
    NSArray *nextTwo = entitiesPlist(drag, {track(2, kTidal9), track(3, kFileA)});
    drop = detail::readEntities(boardWith(@[itemWith(firstTwo, nil), itemWith(nextTwo, nil)]), 3);
    CHECK(drop && drop->locations.count == 0 && drop->rejected == 4, "over it across items: refused whole");

    Entity album;
    album.kind = @"album";
    album.ordinal = 1;
    album.contents = @[@{@"loc": kTidal7}, @{@"loc": kTidal8}, @{@"loc": kTidal9}];
    drop = detail::readEntities(boardWith(@[itemWith(entitiesPlist(drag, {track(0, kFileA), album}), nil)]), 3);
    CHECK(drop && drop->locations.count == 0 && drop->rejected == 2, "expanded past it: refused whole");
    album.contents = @[@{@"loc": kTidal7}, @{@"loc": kTidal8}];
    drop = detail::readEntities(boardWith(@[itemWith(entitiesPlist(drag, {track(0, kFileA), album}), nil)]), 3);
    CHECK(drop && drop->locations.count == 3, "expanded to it: read");

    NSMutableDictionary *longLocs = raw(drag, 0, nil);
    longLocs[@"locs"] = @[@{@"loc": kTidal7}, @{@"loc": kTidal8}, @{@"loc": kTidal9}, @{@"loc": kFileA}];
    drop = detail::readEntities(boardWith(@[itemWith(@[longLocs, raw(drag, 1, kFileB)], nil)]), 3);
    CHECK(drop && drop->locations.count == 1 && drop->rejected == 1, "a locs array past it: that entity left out");
}

void testNoEntities() {
    g_context = "no entities";
    CHECK(!readEntities(boardWith(@[itemWith(nil, kFileA)])).has_value(), "a URL alone: nullopt");
    CHECK(!readEntities(boardWith(@[])).has_value(), "an empty board: nullopt");
    NSPasteboardItem *legacy = [[NSPasteboardItem alloc] init];
    [legacy setData:archived(@{@"urls": @[kTidal7]}) forType:kLegacyTidalRows];
    CHECK(!readEntities(boardWith(@[legacy])).has_value(), "the legacy TIDAL type alone: nullopt");
}

void testWriter() {
    g_context = "the writer";
    NSString *first = newDragId();
    NSString *second = newDragId();
    CHECK_EQ(first.length, 36, "a UUID's text");
    CHECK(![first isEqualToString:second], "a new one each time");
    CHECK_EQ(kPasteboardVersion, 1, "version 1");

    Entity withId = track(0, kFileB, 2);
    withId.identifier = @"id-1";
    Entity album;
    album.source = @"{source}";
    album.kind = @"album";
    album.ordinal = 1;
    album.contents = @[@{@"loc": kTidal7, @"sub": @0}];
    Entity bare;  // no source, kind, location or subsong
    bare.ordinal = 2;
    Entity subsongOnly;
    subsongOnly.ordinal = 3;
    subsongOnly.subsong = 4;
    NSArray *plist = entitiesPlist(first, {withId, album, bare, subsongOnly});
    CHECK_EQ(plist.count, 4, "one entry each");
    CHECK([NSPropertyListSerialization propertyList:plist isValidForFormat:NSPropertyListBinaryFormat_v1_0],
          "a property list");
    if (plist.count == 4) {
        CHECK([plist[0] isEqual:(@{@"v": @1, @"drag": first, @"ord": @0, @"src": @"{source}", @"kind": @"track",
                                   @"id": @"id-1", @"loc": kFileB, @"sub": @2})],
              "a track: every key");
        CHECK([plist[1] isEqual:(@{@"v": @1, @"drag": first, @"ord": @1, @"src": @"{source}", @"kind": @"album",
                                   @"locs": @[@{@"loc": kTidal7, @"sub": @0}]})],
              "a container: its contents, no loc or sub");
        CHECK([plist[2] isEqual:(@{@"v": @1, @"drag": first, @"ord": @2, @"src": @"", @"kind": @""})],
              "nil source and kind as empty strings, no optional key");
        CHECK([plist[3][@"sub"] isEqual:@4] && plist[3][@"loc"] == nil, "a subsong without a location still written");
    }
    CHECK([entitiesPlist(nil, {bare})[0][@"drag"] isEqualToString:@""], "a nil drag id as an empty string");
    CHECK_EQ(entitiesPlist(first, {}).count, 0, "no entities: an empty list");

    g_context = "the writer, read back";
    NSPasteboard *board = boardWith(@[itemWith(plist, kTidal9)]);
    std::optional<OrderedDrop> drop = readEntities(board);
    CHECK(drop.has_value(), "read");
    if (drop) {
        checkArray(drop->locations, (@[kFileB, kTidal7, kTidal9, kTidal9]), "track, container, two from the item's URL");
        checkArray(drop->subsongs, (@[@2, @0, @0, @4]), "their subsongs");
        CHECK_EQ(drop->rejected, 0, "nothing left out");
    }
}

}  // namespace

int main(void) {
    @autoreleasepool {
        g_boards = [NSMutableArray array];
        testOneArrayOnItem0();
        testPerItemArrays();
        testDedupe();
        testTwoDragIds();
        testContainer();
        testLocationFallback();
        testAllLocal();
        testLegacyTidal();
        testClassRejects();
        testSchemes();
        testHover();
        testCap();
        testNoEntities();
        testWriter();
        for (NSPasteboard *board in g_boards) [board releaseGlobally];
    }
    TEST_MAIN_END();
}
