//
//  jl_pasteboard.h
//  JL components, shared
//
//  The drag contract between JL components (SimPlaylist p7-design 3.10, D219, master design section 8): a drag carries
//  its tracks and containers as an ordered entity list, so a drop in another component keeps the drag's order and each
//  track's exact subsong, and can expand a container (an album, a playlist) where it sits. Foundation and AppKit only,
//  Objective-C++ with ARC (every JL component builds with it): no foobar2000 SDK, so a view that takes drops can use it.
//  SimPlaylist is the first consumer (W10); TIDAL and Cloud Streamer adopt it in their own branches (D192).
//
//  The type (kEntities). Each pasteboard item may carry an array of entity dictionaries under it, and a writer may put
//  the whole list on one item (SimPlaylist puts it on item 0, eagerly). One entity:
//    v     number   the writer's kPasteboardVersion, 1 or more. A later version may add keys; it never changes these.
//    drag  string   the drag's id (newDragId), the same on every entity of one drag
//    ord   number   the entity's place in the drag, from 0
//    src   string   the writing component (SimPlaylist: its component GUID as text)
//    kind  string   "track", "album", "playlist" and so on; a reader may show it, the read doesn't depend on it
//    id    string   optional: the source's own id for it
//    loc   string   optional: a foobar2000 location (file://, mac-volume://, tidal://, ...)
//    sub   number   optional, 0 when absent: the location's subsong
//    locs  array    optional, a container's contents in order: {loc: string, sub: number (optional, 0)}
//
//  How readEntities reads (drop only: it reads data, and may run a source's data provider for kEntities or public.url):
//    1. Every item's array, in item order.
//    2. The first drag id met is kept; entities of another drag are dropped.
//    3. Duplicate ordinals are dropped (the first met kept), and the rest sorted by ordinal. A writer that puts one
//       entity on each item may repeat item 1's on item 0 (SimPlaylist's N+1 item layout).
//    4. A container's locs are expanded in its place, and its own loc is then not used. An entity with neither takes
//       its item's public.url (a file URL there becomes foobar2000's file:// form, the path unescaped).
//  Limits: plist classes only (dictionary, array, string, number); kMaxEntities entities, and locations once expanded;
//  locations of the schemes isAllowedLocation names. What doesn't pass is counted in OrderedDrop::rejected and left out.
//  Nothing here logs, so no location is ever logged. The rules are core/common/DragEntities.h, over property lists here.
//
//  The legacy TIDAL type (kLegacyTidalRows): the TIDAL browser's archived {urls: [string]}, read from item 0 only, until
//  TIDAL ships entities. Moved from SimPlaylist's src/Core/DragPayload.h with its checks unchanged.
//
//  Header hygiene (D218), because every component that adopts the contract compiles its own copy into its own bundle:
//  - The body sits in "#pragma GCC visibility push(hidden)" and in namespace jl_pb::v1 (inline). A component's bundle
//    exports no jl_pb symbol (gate: nm -gU -C on the binary), so the dynamic loader can't coalesce two components'
//    inline functions into one, which would mix versions. SimPlaylist's run_tests.sh suite shared_versions
//    (Scripts/check_shared_versions.sh) loads two builds of this header with different versions into one process and
//    checks each keeps its own (p7-design K16).
//    The core's part is in the namespace jl, which is hidden too: shared/mac/tests/SharedVersionsTests.cpp does the same
//    for it.
//  - No mutable inline variable, no static member and no Objective-C class.
//  - A change that alters behaviour, here or in core/common/DragEntities.h, bumps kPasteboardVersion; one that changes
//    a layout or a signature also bumps the inline namespace (v1 -> v2). A change to what a key means takes a new type
//    string instead.
//
//  Threads: none of its own. The writers can run anywhere; the readers run where the drop is handled, on main.
//

#pragma once

#if !defined(__OBJC__) || !defined(__cplusplus)
#error "jl_pasteboard.h is Objective-C++"
#endif

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string_view>
#include <vector>

#include "common/DragEntities.h"

#pragma GCC visibility push(hidden)

namespace jl_pb {
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Types, version and limits

inline NSPasteboardType const kEntities = @"com.foobar2000.jl.entities";
inline NSPasteboardType const kLegacyTidalRows = @"com.foobar2000.tidal.browser.rows";  // read only

// Written as each entity's v.
inline constexpr int kPasteboardVersion = 1;

// Entities read, and locations once containers are expanded; also the legacy TIDAL list's length.
inline constexpr NSUInteger kMaxEntities = jl::drag::kMaxEntities;

// One dragged thing, for entitiesPlist. A track has a location (and its subsong); a container has its contents, each
// {@"loc": NSString, @"sub": NSNumber}, in order, or neither, to be resolved by the reader from its item's public.url.
struct Entity {
    NSString *source = nil;
    NSString *kind = nil;
    NSString *identifier = nil;
    NSString *location = nil;
    uint32_t subsong = 0;
    NSUInteger ordinal = 0;
    NSArray<NSDictionary *> *contents = nil;
};

// What readEntities gives: locations with their subsongs, index-aligned, in the drag's order. allLocal: there is at
// least one location and every one is local (isLocalLocation), so a reader can add them as they are, path and subsong;
// otherwise it imports them as URLs, in this order. legacyTidal: item 0 also declares kLegacyTidalRows (a TIDAL build
// that writes both); read from the types alone. rejected: entities and container entries left out (another drag, wrong
// shape or class, a scheme not allowed, no location), plus one for each item whose value isn't an array of them; over
// the cap, every entity met.
struct OrderedDrop {
    NSArray<NSString *> *locations = nil;
    NSArray<NSNumber *> *subsongs = nil;
    bool allLocal = false;
    bool legacyTidal = false;
    NSUInteger rejected = 0;
};

// ---------------------------------------------------------------------------------------------------------------------
// Locations

namespace detail {

using jl::drag::Key;

inline NSString *nsKey(Key key) {
    switch (key) {
        case Key::Version: return @"v";
        case Key::Drag: return @"drag";
        case Key::Ordinal: return @"ord";
        case Key::Source: return @"src";
        case Key::Kind: return @"kind";
        case Key::Identifier: return @"id";
        case Key::Location: return @"loc";
        case Key::Subsong: return @"sub";
        case Key::Contents: return @"locs";
    }
    return @"";
}

// Property lists as jl::drag reads them.
struct PlistTree {
    using Value = id;
    using Text = NSString *;
    static bool isText(id v) { return [v isKindOfClass:[NSString class]]; }
    static bool isNumber(id v) { return [v isKindOfClass:[NSNumber class]]; }
    static bool isArray(id v) { return [v isKindOfClass:[NSArray class]]; }
    static bool isObject(id v) { return [v isKindOfClass:[NSDictionary class]]; }
    static int64_t wholeOf(id v) { return [(NSNumber *)v longLongValue]; }
    static double realOf(id v) { return [(NSNumber *)v doubleValue]; }
    static size_t count(id v) { return [(NSArray *)v count]; }
    static id at(id v, size_t i) { return [(NSArray *)v objectAtIndex:i]; }
    static id field(id v, Key key) { return [(NSDictionary *)v objectForKey:nsKey(key)]; }
    template <class Test> static bool everyField(id v, Test &&test) {
        for (id key in (NSDictionary *)v) {
            if (!isText(key) || !test([(NSDictionary *)v objectForKey:key])) return false;
        }
        return true;
    }
    static NSString *textOf(id v) { return v; }
    static bool sameText(NSString *a, NSString *b) { return [a isEqualToString:b]; }
    // By characters, so a drop of many locations makes no string per prefix.
    static bool startsWith(NSString *text, std::string_view prefix) {
        for (size_t i = 0; i < prefix.size(); i++) {
            if ([text characterAtIndex:i] != (unichar)prefix[i]) return false;
        }
        return true;
    }
    static bool isLonger(NSString *text, size_t length) { return text.length > length; }
};

}  // namespace detail

// A foobar2000 location of a scheme a drop takes: file, mac-volume, tidal, soundcloud, mixcloud, http and https, in
// lower case as foobar2000 writes them, with something after the "://".
inline bool isAllowedLocation(NSString *location) {
    if (![location isKindOfClass:[NSString class]]) return false;
    return jl::drag::isAllowedLocation<detail::PlistTree>(location);
}

// A location on this Mac: file or mac-volume.
inline bool isLocalLocation(NSString *location) {
    if (![location isKindOfClass:[NSString class]]) return false;
    return jl::drag::isLocalLocation<detail::PlistTree>(location);
}

// ---------------------------------------------------------------------------------------------------------------------
// Writing

namespace detail {

struct PlistPut {
    NSMutableDictionary *entry;
    void operator()(Key key, NSNumber *v) const { entry[nsKey(key)] = v; }
    void operator()(Key key, uint32_t v) const { entry[nsKey(key)] = @(v); }
    void operator()(Key key, NSUInteger v) const { entry[nsKey(key)] = @(v); }
    void operator()(Key key, NSString *v) const { entry[nsKey(key)] = v ?: @""; }
    void operator()(Key key, NSArray *v) const { entry[nsKey(key)] = [NSArray arrayWithArray:v]; }
};

}  // namespace detail

// A new drag's id: a random UUID's text.
inline NSString *newDragId() {
    return [NSUUID UUID].UUIDString;
}

// The value of kEntities for these entities, in the order given, as [{v, drag, ord, src, kind, id?, loc?, sub?,
// locs?}]: id when there is one; loc and sub when there is a location (sub also without one when it isn't 0); locs when
// there are contents, copied as given. A nil source, kind or drag id is written as an empty string.
inline NSArray *entitiesPlist(NSString *dragId, const std::vector<Entity> &entities) {
    NSMutableArray *plist = [NSMutableArray arrayWithCapacity:entities.size()];
    for (const Entity &entity : entities) {
        NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithCapacity:9];
        jl::drag::writeEntity(@(kPasteboardVersion), dragId, entity, detail::PlistPut{entry});
        [plist addObject:entry];
    }
    return plist;
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading

// Whether a hovering drag brings an ordered list (entities, or the legacy TIDAL rows), from its types alone. It reads
// no data, so no source's data provider runs while the drag moves.
inline bool hoverHasOrderedTypes(NSArray<NSPasteboardType> *types) {
    return [types containsObject:kEntities] || [types containsObject:kLegacyTidalRows];
}

namespace detail {

// An item's public.url as a location: as it is, except a file URL, which becomes "file://" and its path unescaped, the
// form foobar2000 keeps a local path in. nil with none.
inline NSString *itemURLLocation(NSPasteboardItem *item) {
    NSString *text = [item stringForType:NSPasteboardTypeURL];
    if (text.length == 0) return nil;
    if ([text hasPrefix:@"file:"]) {
        NSURL *url = [NSURL URLWithString:text];
        NSString *path = url.isFileURL ? url.path : nil;
        return path.length > 0 ? [@"file://" stringByAppendingString:path] : nil;
    }
    return text;
}

// readEntities with the cap as a parameter, so the tests can reach it with a small list. Over the cap (one item's
// array, the entities met, or the locations once expanded) the whole drag is refused: no location, and every entity
// met counted as rejected.
inline std::optional<OrderedDrop> readEntities(NSPasteboard *pasteboard, NSUInteger cap) {
    NSArray<NSPasteboardItem *> *items = pasteboard.pasteboardItems;
    bool declared = false;
    for (NSPasteboardItem *item in items) {
        if ([item.types containsObject:kEntities]) declared = true;
    }
    if (!declared) return std::nullopt;

    OrderedDrop drop;
    drop.locations = @[];
    drop.subsongs = @[];
    drop.legacyTidal = [items.firstObject.types containsObject:kLegacyTidalRows];

    jl::drag::EntityReader<PlistTree> reader(items.count, cap);
    for (NSUInteger index = 0; index < items.count; index++) {
        NSPasteboardItem *item = items[index];
        if (![item.types containsObject:kEntities]) continue;
        NSData *data = [item dataForType:kEntities];
        id root = data ? [NSPropertyListSerialization propertyListWithData:data
                                                                   options:NSPropertyListImmutable
                                                                    format:nil
                                                                     error:nil]
                       : nil;
        if (!reader.add(index, root)) break;
    }
    const auto read = reader.finish([&](size_t index) -> std::optional<NSString *> {
        NSString *location = itemURLLocation(items[index]);
        if (location == nil) return std::nullopt;
        return location;
    });

    if (!read.locations.empty()) {
        NSMutableArray<NSNumber *> *subsongs = [NSMutableArray arrayWithCapacity:read.subsongs.size()];
        for (uint32_t subsong : read.subsongs) [subsongs addObject:@(subsong)];
        drop.locations = [NSArray arrayWithObjects:read.locations.data() count:read.locations.size()];
        drop.subsongs = subsongs;
    }
    drop.allLocal = read.allLocal;
    drop.rejected = read.rejected;
    return drop;
}

// The checks SimPlaylist's DragPayload.h made, unchanged. The unarchiver's class allowlist restricts which classes may
// appear, not where: a crafted pasteboard can still deliver an array root, a string under "urls" or a non-string
// entry, and the typed sends in a drop handler would then throw. Returns the URL strings only for a dictionary root
// holding an array of strings, otherwise nil. Keys other than "urls" are ignored, because the producer also sends
// "type". The size cap bounds the handler's work.
inline NSArray<NSString *> *validatedLegacyTidalURLs(id unarchived) {
    if (![unarchived isKindOfClass:[NSDictionary class]]) return nil;
    id urls = ((NSDictionary *)unarchived)[@"urls"];
    if (![urls isKindOfClass:[NSArray class]]) return nil;
    if ([(NSArray *)urls count] > kMaxEntities) return nil;
    for (id url in (NSArray *)urls) {
        if (![url isKindOfClass:[NSString class]]) return nil;
    }
    return urls;
}

}  // namespace detail

// The drag's entities, read as the file's header says. nullopt when no item declares kEntities; otherwise what was
// read, which may be no location at all (then a reader goes on to its next type), with the count left out.
inline std::optional<OrderedDrop> readEntities(NSPasteboard *pasteboard) {
    return detail::readEntities(pasteboard, kMaxEntities);
}

// The legacy TIDAL rows' URL strings, from item 0 only, in the order TIDAL gave them. nil when item 0 doesn't declare
// the type or its value doesn't unarchive to {urls: [string]} within the cap; an empty array is a valid shape.
inline NSArray<NSString *> *readLegacyTidal(NSPasteboard *pasteboard) {
    NSPasteboardItem *first = pasteboard.pasteboardItems.firstObject;
    if (![first.types containsObject:kLegacyTidalRows]) return nil;
    NSData *data = [first dataForType:kLegacyTidalRows];
    if (data == nil) return nil;
    id unarchived = [NSKeyedUnarchiver
        unarchivedObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], nil]
                         fromData:data
                            error:nil];
    return detail::validatedLegacyTidalURLs(unarchived);
}

}  // namespace v1
}  // namespace jl_pb

#pragma GCC visibility pop
