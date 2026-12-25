#import <AppKit/AppKit.h>
#include "common/DragEntities.h"
#include "common/tests/Check.h"
#include "../../jl_pasteboard.h"

// The Json form of a drag's entities against the property lists on a pasteboard: what one writes and what one reads.
using namespace jl;

static std::string utf8(NSString *s) { return s.UTF8String ?: ""; }

static Json toJson(id value) {
    if ([value isKindOfClass:NSString.class]) return Json::string(utf8(value));
    if ([value isKindOfClass:NSArray.class]) {
        Json list = Json::array();
        for (id one in value) list.push(toJson(one));
        return list;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        Json object = Json::object();
        for (NSString *key in value) object.set(utf8(key), toJson(value[key]));
        return object;
    }
    if ([value isKindOfClass:NSNumber.class]) {
        if (CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return Json::boolean([value boolValue]);
        if (CFNumberIsFloatType((__bridge CFNumberRef)value)) return Json::number([value doubleValue]);
        return Json::integer([value longLongValue]);
    }
    return Json();                                     // dates and data, which a drag refuses as it does null
}

TEST(writing) {
    std::vector<jl_pb::Entity> mac(3);
    mac[0] = {@"s", @"track", @"7", @"tidal://track/7", 0, 0, nil};
    mac[1] = {nil, @"album", nil, nil, 0, 1, @[@{@"loc" : @"file:///\u00e9", @"sub" : @2}]};
    mac[2] = {@"s", nil, nil, nil, 3, NSIntegerMax, nil};
    const std::vector<drag::Entity> core = {{"s", "track", "7", "tidal://track/7", 0, 0, std::nullopt},
                                            {"", "album", std::nullopt, std::nullopt, 0, 1, std::vector<drag::Content>{{"file:///\xC3\xA9", 2}}},
                                            {"s", "", std::nullopt, std::nullopt, 3, NSIntegerMax, std::nullopt}};
    CHECK(toJson(jl_pb::entitiesPlist(@"D", mac)) == drag::entitiesJson(jl_pb::kPasteboardVersion, "D", core));
    CHECK(toJson(jl_pb::entitiesPlist(nil, {})) == Json::array());
}

namespace {
std::uint32_t seed = 5;
std::uint32_t below(std::uint32_t n) { return (seed = seed * 1664525u + 1013904223u, (seed >> 12) % n); }

id anything() {
    switch (below(12)) {
        case 0: return @"";
        case 1: return @(-1);
        case 2: return @1.5;
        case 3: return @3.0;
        case 4: return @YES;
        case 5: return @[];
        case 6: return @{};
        case 7: return @[@[@[@1]]];
        case 8: return @(INT64_MAX);
        case 9: return NSDate.distantPast;
        case 10: return @(1e30);
        default: return @"file:///x";
    }
}
NSString *location() {
    NSArray *all = @[@"file:///a", @"file:///b c", @"mac-volume://v/x", @"tidal://1", @"https://x/y", @"ftp://no", @"file://", @"File:///a", @""];
    return all[below((std::uint32_t)all.count)];
}
id entityOf(int ordinals) {
    if (below(30) == 0) return anything();
    NSMutableDictionary *e = [@{@"v" : @1, @"drag" : below(12) ? @"D" : @"E", @"ord" : @(below(ordinals)), @"src" : @"s", @"kind" : @"track"} mutableCopy];
    if (below(4)) e[@"loc"] = location();
    if (below(2)) e[@"sub"] = @(below(5));
    if (below(5) == 0) {
        NSMutableArray *locs = [NSMutableArray array];
        for (std::uint32_t i = below(4); i > 0; i--) [locs addObject:below(6) ? @{@"loc" : location(), @"sub" : @(below(3))} : anything()];
        e[@"locs"] = locs;
    }
    if (below(6) == 0) e[@[@"v", @"drag", @"ord", @"src", @"kind", @"id", @"loc", @"sub", @"locs", @"more"][below(10)]] = anything();
    if (below(25) == 0) [e removeObjectForKey:@[@"v", @"drag", @"ord", @"src", @"kind"][below(5)]];
    return e;
}
}

TEST(readingRandomDrags) {
    NSArray *urls = @[@"file:///u%20v/", @"https://host/z", @"file:x", @"file:///%FF", @"nothing", @"file://h/p?q#f"];
    std::size_t taken = 0, refused = 0;
    for (int round = 0; round < 4000; round++) @autoreleasepool {
        NSPasteboard *board = NSPasteboard.pasteboardWithUniqueName;
        NSMutableArray *items = [NSMutableArray array];
        std::vector<drag::DragItem> core;
        for (std::uint32_t i = 1 + below(3); i > 0; i--) {
            NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
            drag::DragItem one;
            if (below(8)) {
                id value = anything();
                if (below(10)) {
                    value = [NSMutableArray array];
                    for (std::uint32_t n = below(6); n > 0; n--) [value addObject:entityOf(8)];
                }
                [item setData:[NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]
                      forType:jl_pb::kEntities];
                one.entities = toJson(value);
            }
            if (below(3)) {
                NSString *url = urls[below((std::uint32_t)urls.count)];
                [item setString:url forType:NSPasteboardTypeURL];
                one.url = [text = utf8(url)] { return text; };
            }
            [item setString:@"x" forType:NSPasteboardTypeString];
            [items addObject:item];
            core.push_back(std::move(one));
        }
        [board clearContents];
        [board writeObjects:items];
        const std::size_t cap = below(5) ? 100 : 4;
        const std::optional<jl_pb::OrderedDrop> a = jl_pb::detail::readEntities(board, cap);
        const std::optional<drag::OrderedDrop> b = drag::readEntities(core, cap);
        CHECK_EQ(a.has_value(), b.has_value());
        if (a && b) {
            std::vector<std::string> locations;
            std::vector<std::uint32_t> subsongs;
            for (NSString *s in a->locations) locations.push_back(utf8(s));
            for (NSNumber *n in a->subsongs) subsongs.push_back(n.unsignedIntValue);
            CHECK(locations == b->locations && subsongs == b->subsongs);
            CHECK_EQ(a->allLocal, b->allLocal);
            CHECK_EQ(a->rejected, b->rejected);
            taken += locations.size();
            refused += b->rejected;
        }
        [board releaseGlobally];
    }
    CHECK(taken > 1000 && refused > 1000);
}

TEST(typesOnThePasteboard) {
    // Components of different versions, and TIDAL's old ones, know each other by these.
    CHECK_EQ(utf8(jl_pb::kEntities), "com.foobar2000.jl.entities");
    CHECK_EQ(utf8(jl_pb::kLegacyTidalRows), "com.foobar2000.tidal.browser.rows");
    NSData *list = [NSPropertyListSerialization dataWithPropertyList:@[] format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    const auto legacy = [&](bool first, bool second) {
        NSPasteboard *board = NSPasteboard.pasteboardWithUniqueName;
        NSMutableArray *items = [NSMutableArray array];
        for (bool rows : {first, second}) {
            NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
            [item setData:list forType:@"com.foobar2000.jl.entities"];
            if (rows) [item setData:list forType:@"com.foobar2000.tidal.browser.rows"];
            [items addObject:item];
        }
        [board clearContents];
        [board writeObjects:items];
        const std::optional<jl_pb::OrderedDrop> drop = jl_pb::detail::readEntities(board, 10);
        [board releaseGlobally];
        CHECK(drop.has_value());
        return drop && drop->legacyTidal;
    };
    CHECK(legacy(true, false));
    CHECK(!legacy(false, true));                       // only the first item counts
    CHECK(!legacy(false, false));
}
