//
//  GroupCacheCodecTests.mm
//  foo_simplaylist_mac
//
//  The layout file: its exact form, each validation rule, and what bad bytes can do. What comes
//  out of decode goes on into derive and the real PlaylistLayoutModel, because a crash on cache
//  data would come back at every start.
//
// TEST_DEPS: src/Core/PlaylistLayoutModel.mm
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#import "../src/Core/GroupCacheCodec.h"
#include "simplaylist/GroupPadding.h"
#import "../src/Core/PlaylistLayoutModel.h"
#import "simplaylist/SimPlaylistSettings.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"
#include "simplaylist/tests/FakeTrackSource.h"
#include "simplaylist/DetectionCore.h"

#include <random>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

GroupLayout sampleLayout() {
    GroupSpec spec;
    spec.headerPattern = "[%artist% - ][%album%]";
    spec.subgroupPattern = "[Disc %discnumber%]";
    spec.showFirstSubgroup = false;

    GroupLayout layout = makeGroupLayout(40, 40, {0, 12, 23}, {"M\u00e1tti / Album", "\"Quoted\"\n", ""},
                                         {14, 20}, {"Disc 1", "Disc 2"});
    layout.groupDurations = {2412.3, 0, 180.5};
    layout.specKey = spec.key();
    layout.fingerprint = 0xa1b2c3d4e5f60718ULL;
    return layout;
}

NSData *dataOf(NSString *json) { return [json dataUsingEncoding:NSUTF8StringEncoding]; }

// The sample as a mutable document, for rules one field at a time.
NSMutableDictionary *sampleDocument() {
    return [[NSJSONSerialization JSONObjectWithData:encodeGroupCache(sampleLayout())
                                            options:NSJSONReadingMutableContainers
                                              error:nil] mutableCopy];
}

GroupLayoutPtr decodeDocument(NSDictionary *document) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:document options:0 error:nil];
    return decodeGroupCache(data);
}

void checkEqualLayout(const GroupLayout &a, const GroupLayout &b, const char *what) {
    CHECK(equalRaw(a, b), what);
    CHECK(a.groupDurations == b.groupDurations, what);
    CHECK(a.specKey == b.specKey, what);
    CHECK(a.fingerprint == b.fingerprint, what);
}

// Everything the row arithmetic relies on (PlaylistLayoutModel.h), then the row arithmetic.
void checkPreconditionsAndWalk(const GroupLayout &layout, const char *what) {
    CHECK(layout.isFull(), what);
    int64_t previous = -1;
    for (int64_t start : layout.groupStarts) {
        CHECK(start > previous && start < (NSInteger)layout.itemCount, what);
        previous = start;
    }
    CHECK(layout.groupStarts[0] == 0, what);
    previous = -1;
    for (int64_t start : layout.subgroupStarts) {
        CHECK(start > previous && start < (NSInteger)layout.itemCount, what);
        previous = start;
    }
    CHECK_EQ(layout.groupHeaders.size(), layout.groupStarts.size(), what);
    CHECK_EQ(layout.groupDurations.size(), layout.groupStarts.size(), what);
    CHECK_EQ(layout.subgroupHeaders.size(), layout.subgroupStarts.size(), what);

    DisplayPolicy policy;
    policy.albumArtSize = 154;
    policy.rowHeight = 22;
    const DisplayLayout display = deriveDisplayLayout(layout, policy);
    PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
    model.rowHeight = 22;
    model.headerHeight = 28;
    [model setDisplayLayout:display];
    [model rebuildPaddingCache];
    [model rebuildSubgroupRowCache];
    const NSInteger rows = [model rowCount];
    for (NSInteger row = 0; row < rows && row < 200; row++) (void)[model playlistIndexForRow:row];
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "golden";
            NSData *data = encodeGroupCache(sampleLayout());
            CHECK(data != nil, "encodes");
            NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            NSString *golden =
                @"{\"fp\":\"a1b2c3d4e5f60718\",\"gd\":[2412.3,0,180.5],\"gh\":[\"M\u00e1tti / Album\",\"\\\"Quoted\\\"\\n\",\"\"],"
                @"\"gs\":[0,12,23],\"n\":40,\"sh\":[\"Disc 1\",\"Disc 2\"],"
                @"\"spec\":\"[%artist% - ][%album%]\\u0000[Disc %discnumber%]\\u00000\",\"ss\":[14,20],\"v\":2}";
            CHECK([text isEqualToString:golden], "the format, byte for byte");
            if (![text isEqualToString:golden]) printf("got: %s\n", text.UTF8String);

            GroupLayoutPtr fromGolden = decodeGroupCache(dataOf(golden));
            CHECK(fromGolden != nullptr, "decodes");
            if (fromGolden) checkEqualLayout(*fromGolden, sampleLayout(), "the same layout");
        }

        {
            g_context = "round trip";
            GroupLayoutPtr back = decodeGroupCache(encodeGroupCache(sampleLayout()));
            CHECK(back != nullptr, "decodes");
            if (back) {
                checkEqualLayout(*back, sampleLayout(), "all of it");
                CHECK_EQ(back->detectedEnd, 40, "a whole list");
                CHECK(back->specKey.size() == sampleLayout().specKey.size(), "the NUL characters survive");
                checkPreconditionsAndWalk(*back, "a good file");
            }

            // P9-5: a key with a group pattern is longer, with four NULs, and comes back whole.
            GroupLayout keyed = sampleLayout();
            GroupSpec keyedSpec;
            keyedSpec.headerPattern = "[%artist% - ][%album%]";
            keyedSpec.subgroupPattern = "[Disc %discnumber%]";
            keyedSpec.showFirstSubgroup = false;
            keyedSpec.groupPattern = "['['%date%']' ][%album%]";
            keyed.specKey = keyedSpec.key();
            NSData *keyedData = encodeGroupCache(keyed);
            CHECK(keyedData != nil, "a group pattern's key encodes");
            NSString *keyedText = [[NSString alloc] initWithData:keyedData encoding:NSUTF8StringEncoding];
            CHECK([keyedText containsString:@"\"spec\":\"[%artist% - ][%album%]\\u0000[Disc %discnumber%]\\u00000\\u0000g\\u0000['['%date%']' ][%album%]\""],
                  "as the old key, then \\u0000g\\u0000 and the pattern");
            GroupLayoutPtr keyedBack = decodeGroupCache(keyedData);
            CHECK(keyedBack != nullptr, "decodes");
            if (keyedBack) {
                checkEqualLayout(*keyedBack, keyed, "all of it");
                CHECK(keyedBack->specKey == keyedSpec.key(), "the longer key, byte for byte");
                CHECK(keyedBack->specKey != sampleLayout().specKey, "not the key without it");
            }

            GroupLayout noSubgroups = makeGroupLayout(5, 5, {0}, {"Only"}, {}, {});
            noSubgroups.groupDurations = {12.5};
            noSubgroups.specKey = "x";
            noSubgroups.fingerprint = UINT64_MAX;
            GroupLayoutPtr plain = decodeGroupCache(encodeGroupCache(noSubgroups));
            CHECK(plain != nullptr, "no subgroups");
            if (plain) checkEqualLayout(*plain, noSubgroups, "and the largest fingerprint");

            // A file's durations have to compare equal to newly detected ones, or every validation
            // would rewrite the file.
            GroupLayout durations = noSubgroups;
            std::vector<int64_t> starts;
            std::vector<std::string> headers;
            std::vector<double> kept;
            for (int i = 0; i < 4000; i++) {
                starts.push_back(i);
                headers.push_back("h");
                kept.push_back(keptGroupDuration(i * 37.77 + 0.003));
            }
            durations = makeGroupLayout(4000, 4000, starts, headers, {}, {});
            durations.groupDurations = kept;
            durations.specKey = "x";
            GroupLayoutPtr keptBack = decodeGroupCache(encodeGroupCache(durations));
            CHECK(keptBack != nullptr, "many durations");
            if (keptBack) CHECK(keptBack->groupDurations == kept, "the very same doubles");

            GroupLayout small = noSubgroups;
            small.fingerprint = 7;
            NSString *text = [[NSString alloc] initWithData:encodeGroupCache(small) encoding:NSUTF8StringEncoding];
            CHECK([text containsString:@"\"fp\":\"0000000000000007\""], "padded");
        }

        {
            g_context = "the spec";
            SimPlaylistSettings settings;
            settings.headerPattern = "H";
            settings.subgroupPattern = "S";
            const std::string withShown = [&] { GroupSpec spec; spec.headerPattern = "H"; spec.subgroupPattern = "S"; spec.showFirstSubgroup = true; return spec.key(); }();
            CHECK(withShown == std::string("H\0S\0" "1", 5), "literally");

            GroupSpec a, b;
            a.headerPattern = "AB";
            a.subgroupPattern = "C";
            b.headerPattern = "A";
            b.subgroupPattern = "BC";
            CHECK(a.key() != b.key(), "where one pattern ends is part of it");
            b = a;
            b.showFirstSubgroup = !a.showFirstSubgroup;
            CHECK(a.key() != b.key(), "showFirstSubgroup counts");

            SimPlaylistSettings other = settings;
            other.hideSingleSubgroup = !settings.hideSingleSubgroup;
            other.albumArtSize = settings.albumArtSize + 10;
            other.rowHeight = settings.rowHeight + 2;
            other.headerStyle = settings.headerStyle + 1;
            other.inlineSpacing = settings.inlineSpacing == 0 ? 1 : 0;
            other.showGroupDuration = !settings.showGroupDuration;
            CHECK(groupSpec(settings).key() == groupSpec(other).key(), "display settings don't");
        }

        {
            g_context = "the encoder refuses";
            GroupLayout partial = sampleLayout();
            partial.detectedEnd = 30;
            CHECK(encodeGroupCache(partial) == nil, "a partial layout");
            GroupLayout window = sampleLayout();
            window.detectedBegin = 10;
            CHECK(encodeGroupCache(window) == nil, "a window, even one that reaches the end");
            CHECK(encodeGroupCache(flatLayout(5)) == nil, "no groups");
            CHECK(encodeGroupCache(flatLayout(0)) == nil, "nothing");
            GroupLayout noDurations = sampleLayout();
            noDurations.groupDurations = {};
            CHECK(encodeGroupCache(noDurations) == nil, "no durations");
            GroupLayout uneven = sampleLayout();
            uneven.groupHeaders = {"one"};
            CHECK(encodeGroupCache(uneven) == nil, "uneven headers");
            uneven = sampleLayout();
            uneven.subgroupHeaders = {};
            CHECK(encodeGroupCache(uneven) == nil, "uneven subgroups");
            GroupLayout badSpec = sampleLayout();
            badSpec.specKey = "\xff\xfe";
            CHECK(encodeGroupCache(badSpec) == nil, "a pattern that isn't UTF-8");
            const std::string lone = "a\xED\xA0\xBD" "b";
            GroupLayout broken = sampleLayout();
            broken.groupHeaders = {"one", lone, "three"};
            CHECK(encodeGroupCache(broken) == nil, "a header with half an emoji, which UTF-8 can't have");
            broken = sampleLayout();
            broken.subgroupHeaders = {"Disc 1", lone};
            CHECK(encodeGroupCache(broken) == nil, "a subgroup's");
            broken.subgroupHeaders = {"Disc 1", "\xEF\xBF\xBD \U0001F3B5"};
            const GroupLayoutPtr whole = decodeGroupCache(encodeGroupCache(broken));
            CHECK(whole && whole->subgroupHeaders == broken.subgroupHeaders, "a real U+FFFD and a whole emoji can be");
        }

        {
            g_context = "not a document";
            CHECK(decodeGroupCache(nil) == nullptr, "nil");
            CHECK(decodeGroupCache([NSData data]) == nullptr, "empty");
            for (NSString *bad : @[@"[]", @"3", @"null", @"\"x\"", @"{", @"{}", @" "]) {
                CHECK(decodeGroupCache(dataOf(bad)) == nullptr, bad.UTF8String);
            }
            const char bytes[] = {(char)0xff, (char)0xfe, 0, 1};
            CHECK(decodeGroupCache([NSData dataWithBytes:bytes length:sizeof(bytes)]) == nullptr, "not UTF-8");
        }

        // Each row breaks the good document in one field.
        {
            g_context = "each rule";
            CHECK(decodeDocument(sampleDocument()) != nullptr, "the document itself passes");

            struct Rule {
                const char *what;
                NSString *field;
                id value;  // nil removes it
            };
            const Rule rules[] = {
                {"v missing", @"v", nil},
                {"v 1, the old format", @"v", @1},
                {"v 3", @"v", @3},
                {"v a string", @"v", @"2"},
                {"v true", @"v", @YES},
                {"spec missing", @"spec", nil},
                {"spec a number", @"spec", @1},
                {"n missing", @"n", nil},
                {"n zero", @"n", @0},
                {"n negative", @"n", @-40},
                {"n fractional", @"n", @40.5},
                {"n a string", @"n", @"40"},
                {"n true", @"n", @YES},
                {"n huge", @"n", @1e300},
                {"n below a group start", @"n", @23},
                {"n below a subgroup start", @"n", @20},
                {"fp missing", @"fp", nil},
                {"fp a number", @"fp", @1},
                {"fp short", @"fp", @"a1b2"},
                {"fp long", @"fp", @"a1b2c3d4e5f6071800"},
                {"fp not hex", @"fp", @"a1b2c3d4e5f6071g"},
                {"fp in upper case", @"fp", @"A1B2C3D4E5F60718"},
                {"gs missing", @"gs", nil},
                {"gs not an array", @"gs", @{}},
                {"gs empty", @"gs", @[]},
                {"gs not from 0", @"gs", @[@1, @12, @23]},
                {"gs falling", @"gs", @[@0, @23, @12]},
                {"gs repeating", @"gs", @[@0, @12, @12]},
                {"gs negative", @"gs", @[@-1, @12, @23]},
                {"gs fractional", @"gs", @[@0, @1.5, @23]},
                {"gs at n", @"gs", @[@0, @12, @40]},
                {"gs past n", @"gs", @[@0, @12, @41]},
                {"gs a string", @"gs", @[@0, @"12", @23]},
                {"gs a null", @"gs", @[@0, NSNull.null, @23]},
                {"gs true", @"gs", @[@0, @YES, @23]},
                {"gs huge", @"gs", @[@0, @12, @1e300]},
                {"gh missing", @"gh", nil},
                {"gh short", @"gh", @[@"a", @"b"]},
                {"gh long", @"gh", @[@"a", @"b", @"c", @"d"]},
                {"gh a number", @"gh", @[@"a", @1, @"c"]},
                {"gh a null", @"gh", @[@"a", NSNull.null, @"c"]},
                {"gd missing", @"gd", nil},
                {"gd short", @"gd", @[@1, @2]},
                {"gd negative", @"gd", @[@1, @-2, @3]},
                {"gd a string", @"gd", @[@1, @"2", @3]},
                {"gd true", @"gd", @[@1, @YES, @3]},
                {"gd not a list", @"gd", @"x"},
                {"ss missing", @"ss", nil},
                {"ss falling", @"ss", @[@20, @14]},
                {"ss at n", @"ss", @[@14, @40]},
                {"ss a string", @"ss", @[@14, @"20"]},
                {"sh missing", @"sh", nil},
                {"sh short", @"sh", @[@"one"]},
                {"sh a number", @"sh", @[@"one", @2]},
            };
            for (const Rule &rule : rules) {
                NSMutableDictionary *document = sampleDocument();
                document[rule.field] = rule.value;
                CHECK(decodeDocument(document) == nullptr, rule.what);
            }

            GroupLayoutPtr later = [] {
                NSMutableDictionary *document = sampleDocument();
                document[@"later"] = @[@1];
                return decodeDocument(document);
            }();
            CHECK(later != nullptr, "a field from later is no reason to throw it away");

            NSData *infinite = dataOf(@"{\"v\":2,\"spec\":\"x\",\"n\":3,\"fp\":\"0000000000000000\",\"gs\":[0],\"gh\":[\"a\"],\"gd\":[1e999],\"ss\":[],\"sh\":[]}");
            CHECK(decodeGroupCache(infinite) == nullptr, "a duration past what a double holds");
        }

        {
            g_context = "a header with anything in it";
            GroupLayout layout =
                makeGroupLayout(3, 3, {0, 1, 2}, {"", std::string("\0x", 2), "\U0001F3B5 \\ \t"}, {}, {});
            layout.groupDurations = {0, 0, 0};
            layout.specKey = "x";
            GroupLayoutPtr back = decodeGroupCache(encodeGroupCache(layout));
            CHECK(back != nullptr, "decodes");
            if (back) CHECK(back->groupHeaders == layout.groupHeaders, "unchanged");
        }

        {
            // The file has the mark, but NSJSONSerialization leaves it out of a string it reads.
            g_context = "a header with a byte order mark in front";
            GroupLayout layout = makeGroupLayout(1, 1, {0}, {"\xEF\xBB\xBFz"}, {}, {});
            layout.groupDurations = {0};
            layout.specKey = "x";
            NSData *file = encodeGroupCache(layout);
            const std::string written((const char *)file.bytes, file.length);
            CHECK(written.find("\"gh\":[\"\xEF\xBB\xBFz\"]") != std::string::npos, "written with it");
            GroupLayoutPtr back = decodeGroupCache(file);
            CHECK(back != nullptr, "decodes");
            if (back) CHECK(back->groupHeaders == SharedList<std::string>({"z"}), "read without it");
        }

        {
            g_context = "what detectFull makes is what the cache takes";
            Tracks tracks(100);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = "Album " + std::to_string(i / 7);
                tracks[i].subgroup = "Disc " + std::to_string(i % 7 / 4 + 1);
                tracks[i].length = 60;
            }
            GroupSpec spec;
            spec.headerPattern = "H";
            spec.subgroupPattern = "S";
            spec.showFirstSubgroup = true;
            FakeSource source(tracks);
            GroupLayout layout = *detectFull(source, spec, nullptr);
            layout.fingerprint = 0x1234;
            GroupLayoutPtr back = decodeGroupCache(encodeGroupCache(layout));
            CHECK(back != nullptr, "written and read");
            if (back) checkSameLayout(*back, layout, "the same");
            if (back) CHECK(back->fingerprint == 0x1234, "the fingerprint too");
            FakeSource windowSource(tracks);
            GroupLayoutPtr reachesEnd = detectWindow(windowSource, spec, 99, 0, 0);
            CHECK(reachesEnd != nullptr && encodeGroupCache(*reachesEnd) == nil, "a window to the end isn't written");
        }

        // P7. Seeded, so a failure comes back the same way.
        {
            g_context = "fuzz";
            NSData *good = encodeGroupCache(sampleLayout());
            std::mt19937 random(0x51A7);
            int decoded = 0, refused = 0;
            for (int round = 0; round < 6000; round++) {
                @autoreleasepool {
                    NSMutableData *bad = [good mutableCopy];
                    uint8_t *bytes = (uint8_t *)bad.mutableBytes;
                    const int flips = 1 + (int)(random() % 8);
                    for (int f = 0; f < flips; f++) {
                        const size_t at = random() % bad.length;
                        switch (random() % 3) {
                            case 0: bytes[at] ^= (uint8_t)(1u << (random() % 8)); break;
                            case 1: bytes[at] = (uint8_t)random(); break;
                            // A digit for a digit: the bad values JSON still parses, which are the
                            // ones validation is for.
                            default: if (bytes[at] >= '0' && bytes[at] <= '9') bytes[at] = (uint8_t)('0' + random() % 10); break;
                        }
                    }
                    if (round % 3 == 0) bad.length = random() % (bad.length + 1);
                    GroupLayoutPtr layout = decodeGroupCache(bad);
                    if (layout) {
                        decoded++;
                        checkPreconditionsAndWalk(*layout, "what comes back is usable");
                    } else {
                        refused++;
                    }
                }
            }
            printf("fuzz: %d refused, %d decoded\n", refused, decoded);
            CHECK(refused > 0, "some are refused");
            CHECK(decoded > 0, "and some get through, so the walk above has run");
        }
    }
    TEST_MAIN_END();
}
