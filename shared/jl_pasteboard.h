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
//  Nothing here logs, so no location is ever logged.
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
//  - No mutable inline variable, no static member and no Objective-C class.
//  - A change that alters behaviour bumps kPasteboardVersion; one that changes a layout or a signature also bumps the
//    inline namespace (v1 -> v2). A change to what a key means takes a new type string instead.
//
//  Threads: none of its own. The writers can run anywhere; the readers run where the drop is handled, on main.
//

#pragma once

#if !defined(__OBJC__) || !defined(__cplusplus)
#error "jl_pasteboard.h is Objective-C++"
#endif

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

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
inline constexpr NSUInteger kMaxEntities = 1000000;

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

inline bool hasSchemePrefix(NSString *location, NSString *prefix) {
    return location.length > prefix.length && [location hasPrefix:prefix];
}

}  // namespace detail

// A foobar2000 location of a scheme a drop takes: file, mac-volume, tidal, soundcloud, mixcloud, http and https, in
// lower case as foobar2000 writes them, with something after the "://".
inline bool isAllowedLocation(NSString *location) {
    if (![location isKindOfClass:[NSString class]]) return false;
    // A local array of literals, so a drop of many locations makes no array per location.
    NSString *const prefixes[] = {@"file://",    @"mac-volume://", @"tidal://", @"soundcloud://",
                                  @"mixcloud://", @"http://",       @"https://"};
    for (NSString *prefix : prefixes) {
        if (detail::hasSchemePrefix(location, prefix)) return true;
    }
    return false;
}

// A location on this Mac: file or mac-volume.
inline bool isLocalLocation(NSString *location) {
    if (![location isKindOfClass:[NSString class]]) return false;
    return detail::hasSchemePrefix(location, @"file://") || detail::hasSchemePrefix(location, @"mac-volume://");
}

// ---------------------------------------------------------------------------------------------------------------------
// Writing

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
        entry[@"v"] = @(kPasteboardVersion);
        entry[@"drag"] = dragId ?: @"";
        entry[@"ord"] = @(entity.ordinal);
        entry[@"src"] = entity.source ?: @"";
        entry[@"kind"] = entity.kind ?: @"";
        if (entity.identifier) entry[@"id"] = entity.identifier;
        if (entity.location) entry[@"loc"] = entity.location;
        if (entity.location || entity.subsong != 0) entry[@"sub"] = @(entity.subsong);
        if (entity.contents) entry[@"locs"] = [NSArray arrayWithArray:entity.contents];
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

// Only strings and numbers, in arrays and dictionaries with string keys, at most depth containers deep, no array
// longer than cap.
inline bool onlyPlistClasses(id value, int depth, NSUInteger cap) {
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) return true;
    if (depth <= 0) return false;
    if ([value isKindOfClass:[NSArray class]]) {
        if ([(NSArray *)value count] > cap) return false;
        for (id element in (NSArray *)value) {
            if (!onlyPlistClasses(element, depth - 1, cap)) return false;
        }
        return true;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        for (id key in (NSDictionary *)value) {
            if (![key isKindOfClass:[NSString class]]) return false;
            if (!onlyPlistClasses(((NSDictionary *)value)[key], depth - 1, cap)) return false;
        }
        return true;
    }
    return false;
}

// A whole number from min to max, or nothing.
inline std::optional<long long> wholeNumber(id value, long long min, long long max) {
    if (![value isKindOfClass:[NSNumber class]]) return std::nullopt;
    const long long whole = [(NSNumber *)value longLongValue];
    if ((double)whole != [(NSNumber *)value doubleValue] || whole < min || whole > max) return std::nullopt;
    return whole;
}

// A subsong: absent is 0.
inline std::optional<uint32_t> subsongOf(NSDictionary *entry) {
    id sub = entry[@"sub"];
    if (sub == nil) return 0u;
    const std::optional<long long> whole = wholeNumber(sub, 0, UINT32_MAX);
    if (!whole) return std::nullopt;
    return (uint32_t)*whole;
}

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

// One entity as gathered, before the dedupe and the sort.
struct Gathered {
    unsigned long long ordinal = 0;
    size_t item = 0;           // its pasteboard item
    NSString *location = nil;  // its loc, nil without one
    uint32_t subsong = 0;
    NSArray *contents = nil;   // its locs, nil without them
};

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
    NSUInteger refusedValues = 0;  // items whose value isn't an array
    NSUInteger met = 0;            // entities met
    NSUInteger rejected = 0;       // entities and container entries left out
    auto refuseAll = [&]() {
        drop.rejected = refusedValues + met;
        return drop;
    };

    // 1 and 2: every item's array, the first drag id met.
    std::vector<Gathered> gathered;
    NSString *dragId = nil;
    for (size_t index = 0; index < items.count; index++) {
        NSPasteboardItem *item = items[index];
        if (![item.types containsObject:kEntities]) continue;
        NSData *data = [item dataForType:kEntities];
        id root = data ? [NSPropertyListSerialization propertyListWithData:data
                                                                   options:NSPropertyListImmutable
                                                                    format:nil
                                                                     error:nil]
                       : nil;
        if (![root isKindOfClass:[NSArray class]]) {
            refusedValues++;
            continue;
        }
        NSArray *entries = root;
        met += entries.count;
        if (met > cap) return refuseAll();
        for (id entry in entries) {
            // The classes first: an entity is a dictionary, its locs an array of dictionaries.
            if (![entry isKindOfClass:[NSDictionary class]] || !onlyPlistClasses(entry, 3, cap)) {
                rejected++;
                continue;
            }
            NSDictionary *fields = entry;
            const std::optional<long long> version = wholeNumber(fields[@"v"], 1, INT32_MAX);
            const std::optional<long long> ordinal = wholeNumber(fields[@"ord"], 0, INT64_MAX);
            const std::optional<uint32_t> subsong = subsongOf(fields);
            id drag = fields[@"drag"];
            id identifier = fields[@"id"];
            id location = fields[@"loc"];
            id contents = fields[@"locs"];
            const bool shaped = version && ordinal && subsong && [drag isKindOfClass:[NSString class]] &&
                                [fields[@"src"] isKindOfClass:[NSString class]] &&
                                [fields[@"kind"] isKindOfClass:[NSString class]] &&
                                (identifier == nil || [identifier isKindOfClass:[NSString class]]) &&
                                (location == nil || [location isKindOfClass:[NSString class]]) &&
                                (contents == nil || [contents isKindOfClass:[NSArray class]]);
            if (!shaped) {
                rejected++;
                continue;
            }
            if (dragId == nil) dragId = drag;
            if (![dragId isEqualToString:drag]) {
                rejected++;
                continue;
            }
            Gathered one;
            one.ordinal = (unsigned long long)*ordinal;
            one.item = index;
            one.location = location;
            one.subsong = *subsong;
            one.contents = contents;
            gathered.push_back(one);
        }
    }

    // 3: the first of each ordinal, in ordinal order.
    std::stable_sort(gathered.begin(), gathered.end(),
                     [](const Gathered &a, const Gathered &b) { return a.ordinal < b.ordinal; });
    gathered.erase(std::unique(gathered.begin(), gathered.end(),
                               [](const Gathered &a, const Gathered &b) { return a.ordinal == b.ordinal; }),
                   gathered.end());

    // 4: containers expanded in place; an entity with no location takes its item's public.url, read once per item.
    NSMutableArray<NSString *> *locations = [NSMutableArray arrayWithCapacity:gathered.size()];
    NSMutableArray<NSNumber *> *subsongs = [NSMutableArray arrayWithCapacity:gathered.size()];
    std::vector<NSString *> itemURLs(items.count, nil);
    std::vector<bool> itemURLRead(items.count, false);
    bool allLocal = true;
    auto take = [&](NSString *location, uint32_t subsong) {
        if (!isAllowedLocation(location)) {
            rejected++;
            return;
        }
        allLocal = allLocal && isLocalLocation(location);
        [locations addObject:location];
        [subsongs addObject:@(subsong)];
    };
    for (const Gathered &one : gathered) {
        if (one.contents != nil) {
            if (locations.count + one.contents.count > cap) return refuseAll();
            for (id content in one.contents) {
                if (![content isKindOfClass:[NSDictionary class]]) {
                    rejected++;
                    continue;
                }
                id location = ((NSDictionary *)content)[@"loc"];
                const std::optional<uint32_t> subsong = subsongOf(content);
                if (![location isKindOfClass:[NSString class]] || !subsong) {
                    rejected++;
                    continue;
                }
                take(location, *subsong);
            }
            continue;
        }
        if (locations.count + 1 > cap) return refuseAll();
        NSString *location = one.location;
        if (location == nil) {
            if (!itemURLRead[one.item]) {
                itemURLs[one.item] = itemURLLocation(items[one.item]);
                itemURLRead[one.item] = true;
            }
            location = itemURLs[one.item];
        }
        if (location == nil) {
            rejected++;
            continue;
        }
        take(location, one.subsong);
    }

    drop.locations = locations;
    drop.subsongs = subsongs;
    drop.allLocal = locations.count > 0 && allLocal;
    drop.rejected = refusedValues + rejected;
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
