//
//  DetectionCoreTests.mm
//  foo_simplaylist_mac
//
//  The layout fingerprint: its golden values, since it's stored, and what it catches. Detection
//  through a TrackSource: chunks and windows against the whole-list result from before S16, which is
//  one buildGroups over the list as the controller's worker ran it, and what each may read.
//
//  P2 and P3 of the speed design, seeded so a failure comes back the same. detectSpan is in
//  PlaylistDeltaTests.mm, with the layouts it builds on.
//

// TEST_DEPS: src/Core/GroupLayout.mm src/Core/GroupCacheCodec.mm

#import <Foundation/Foundation.h>
#import "../src/Core/DetectionCore.h"
#import "../src/Core/GroupBuilder.h"
#import "../src/Core/GroupCacheCodec.h"
#import "TestHarness.h"
#include "FakeTrackSource.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <random>
#include <string>
#include <utility>
#include <vector>

using namespace simplaylist;

namespace {

// How many tracks these ranges take in between them, each one once.
size_t distinctTracks(std::vector<IndexRange> ranges) {
    std::sort(ranges.begin(), ranges.end(), [](const IndexRange &a, const IndexRange &b) { return a.begin < b.begin; });
    size_t total = 0;
    size_t reached = 0;
    for (const IndexRange &range : ranges) {
        const size_t begin = std::max(range.begin, reached);
        if (range.end > begin) {
            total += range.end - begin;
            reached = range.end;
        }
    }
    return total;
}

class CountingTrackList final : public TrackList {
public:
    explicit CountingTrackList(std::vector<std::string> paths) : m_paths(std::move(paths)) {}
    size_t count() const override { return m_paths.size(); }
    uint64_t locationHash(size_t i) const override {
        reads.push_back(i);
        return hashTrackLocation(m_paths[i].c_str(), (uint32_t)(subsongOfAll));
    }
    // The location, as the fake host's lists have it. Not a read of locationHash, so it isn't counted.
    uint64_t identity(size_t i) const override { return hashTrackLocation(m_paths[i].c_str(), (uint32_t)(subsongOfAll)); }
    mutable std::vector<size_t> reads;
    uint32_t subsongOfAll = 0;
    std::vector<std::string> &paths() { return m_paths; }

private:
    std::vector<std::string> m_paths;
};

std::vector<std::string> pathsOf(size_t count) {
    std::vector<std::string> paths;
    paths.reserve(count);
    for (size_t i = 0; i < count; i++) paths.push_back("mac-volume://music/album/" + std::to_string(i) + ".flac");
    return paths;
}

NSArray<NSNumber *> *everyNth(size_t count, size_t n) {
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    for (size_t i = 0; i < count; i += n) [starts addObject:@(i)];
    return starts;
}

// The controller's worker before S16: one buildGroups over the whole list, then a walk over the
// groups that added up each one's durations.
GroupLayout wholeListBeforeS16(const Tracks &tracks, const GroupSpec &spec) {
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
    const bool hasSubgroups = !spec.subgroupPattern.empty();

    GroupBuildCallbacks callbacks;
    callbacks.formatHeader = [&](size_t i) { return tracks[i].header.c_str(); };
    if (hasSubgroups) callbacks.formatSubgroup = [&](size_t i) { return tracks[i].subgroup.c_str(); };

    std::string currentHeader;
    SubgroupDetector detector(spec.showFirstSubgroup);
    buildGroups(0, tracks.size(), hasSubgroups, /* forceFirstNewGroup */ true, currentHeader, detector, callbacks,
                groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);

    GroupLayout layout =
        makeGroupLayout(tracks.size(), tracks.size(), groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
    NSMutableArray<NSNumber *> *durations = [NSMutableArray array];
    for (NSUInteger g = 0; g < groupStarts.count; g++) {
        const size_t start = (size_t)groupStarts[g].integerValue;
        const size_t end = g + 1 < groupStarts.count ? (size_t)groupStarts[g + 1].integerValue : tracks.size();
        double total = 0;
        for (size_t i = start; i < end; i++) {
            if (tracks[i].length > 0) total += tracks[i].length;
        }
        [durations addObject:@(keptGroupDuration(total))];
    }
    layout.groupDurations = durations;
    layout.specKey = spec.key();
    return layout;
}

// What a full scan has inside [begin, end), as a window of it would have them.
GroupLayout sliceOf(const GroupLayout &full, size_t begin, size_t end) {
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *durations = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
    for (NSUInteger g = 0; g < full.groupStarts.count; g++) {
        const size_t start = (size_t)full.groupStarts[g].integerValue;
        if (start < begin || start >= end) continue;
        [groupStarts addObject:full.groupStarts[g]];
        [groupHeaders addObject:full.groupHeaders[g]];
        [durations addObject:full.groupDurations[g]];
    }
    for (NSUInteger s = 0; s < full.subgroupStarts.count; s++) {
        const size_t start = (size_t)full.subgroupStarts[s].integerValue;
        if (start < begin || start >= end) continue;
        [subgroupStarts addObject:full.subgroupStarts[s]];
        [subgroupHeaders addObject:full.subgroupHeaders[s]];
    }
    GroupLayout slice = makeGroupLayout(full.itemCount, end, groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
    slice.detectedBegin = begin;
    slice.groupDurations = durations;
    slice.specKey = full.specKey;
    return slice;
}

Tracks tracksOf(std::vector<std::string> headers, std::vector<std::string> subgroups = {},
                std::vector<double> lengths = {}) {
    Tracks tracks(headers.size());
    for (size_t i = 0; i < tracks.size(); i++) {
        tracks[i].header = headers[i];
        if (i < subgroups.size()) tracks[i].subgroup = subgroups[i];
        tracks[i].length = i < lengths.size() ? lengths[i] : 10;
    }
    return tracks;
}

// Runs of headers over runs of discs, with missing tags and lengths that count for nothing. One run
// in longRunEvery is past a window's margin; 0 means none.
Tracks randomTracks(uint32_t seed, size_t count, uint32_t longRunEvery) {
    std::mt19937 random(seed);
    const std::vector<std::string> headers = {"Album A", "Album B", "Album C", ""};
    const std::vector<std::string> subgroups = {"", "Disc 1", "Disc 2", "Disc 3"};
    Tracks tracks;
    std::string subgroup;
    while (tracks.size() < count) {
        const std::string &header = headers[random() % headers.size()];
        size_t run = 1 + random() % 12;
        if (longRunEvery > 0 && random() % longRunEvery == 0) run = 65 + random() % 40;
        for (size_t r = 0; r < run && tracks.size() < count; r++) {
            if (random() % 4 == 0) subgroup = subgroups[random() % subgroups.size()];
            double length = (double)(random() % 400000) / 1000.0;
            if (random() % 8 == 0) length = (random() % 2) ? 0 : -1;
            tracks.push_back({header, subgroup, length});
        }
    }
    return tracks;
}

// What a group pattern makes of a list, written out on its own (P9-5): a group starts at 0 and wherever
// the key differs from the track before's, its header is its first track's, and the subgroup detector
// starts over at each group as buildGroups' does.
GroupLayout wholeListWithKeys(const Tracks &tracks, const GroupSpec &spec) {
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *durations = [NSMutableArray array];
    const bool hasSubgroups = !spec.subgroupPattern.empty();
    SubgroupDetector detector(spec.showFirstSubgroup);
    double total = 0;
    for (size_t i = 0; i < tracks.size(); i++) {
        const bool isNew = i == 0 || tracks[i].key != tracks[i - 1].key;
        if (isNew) {
            if (i > 0) [durations addObject:@(keptGroupDuration(total))];
            total = 0;
            [groupStarts addObject:@(i)];
            [groupHeaders addObject:[NSString stringWithUTF8String:tracks[i].header.c_str()] ?: @""];
            detector.enterNewGroup();
        }
        if (hasSubgroups) detector.shouldAddSubgroup(tracks[i].subgroup.c_str(), isNew, subgroupStarts, subgroupHeaders, i);
        if (tracks[i].length > 0) total += tracks[i].length;
    }
    if (!tracks.empty()) [durations addObject:@(keptGroupDuration(total))];
    GroupLayout layout =
        makeGroupLayout(tracks.size(), tracks.size(), groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
    layout.groupDurations = durations;
    layout.specKey = spec.key();
    return layout;
}

// randomTracks with keys in runs of their own, apart from the headers', so a walk crosses a key's edge
// where the header goes on, and the other way round. One run in longRunEvery is past a window's margin.
Tracks withRandomKeys(Tracks tracks, uint32_t seed, uint32_t longRunEvery) {
    std::mt19937 random(seed * 7919u + 1u);
    const std::vector<std::string> keys = {"Key 1", "Key 2", "Key 3", ""};
    size_t i = 0;
    while (i < tracks.size()) {
        const std::string &key = keys[random() % keys.size()];
        size_t run = 1 + random() % 15;
        if (longRunEvery > 0 && random() % longRunEvery == 0) run = 65 + random() % 60;
        for (size_t r = 0; r < run && i < tracks.size(); r++, i++) tracks[i].key = key;
    }
    return tracks;
}

struct SeamCase {
    const char *name;
    Tracks tracks;
    GroupSpec spec;
    size_t chunk;
    NSArray *groupStarts;
    NSArray *groupHeaders;
    NSArray *durations;
    NSArray *subgroupStarts;
    NSArray *subgroupHeaders;
};

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "hashTrackLocation golden";
            // Worked out separately: FNV-1a 64 over the path's bytes and 4 of subsong, low byte first.
            CHECK(hashTrackLocation("", 0) == 0x4d25767f9dce13f5ULL, "empty");
            CHECK(hashTrackLocation("a", 1) == 0x0de47e06a7ff87ddULL, "a path and a subsong");
            CHECK(hashTrackLocation(nullptr, 0) == hashTrackLocation("", 0), "a null path is an empty one");
        }

        {
            // Stored in files. If these change, every file misses once, and that has to be on
            // purpose. Worked out separately from the rule in DetectionCore.h.
            g_context = "golden";
            CountingTrackList tracks(pathsOf(20));
            const uint64_t value = layoutFingerprint(@[@0, @5, @10, @15], 20, tracks);
            CHECK(value == 0x59381a1334c2994dULL, "four groups in twenty tracks");
            CountingTrackList none(pathsOf(0));
            const uint64_t empty = layoutFingerprint(@[], 0, none);
            CHECK(empty == 0xa8c7f832281a39c5ULL, "nothing");
        }

        {
            g_context = "what it catches";
            const std::vector<std::string> paths = pathsOf(100);
            NSArray<NSNumber *> *starts = everyNth(100, 10);
            CountingTrackList tracks(paths);
            const uint64_t base = layoutFingerprint(starts, 100, tracks);
            CHECK(base == layoutFingerprint(starts, 100, tracks), "the same every time");

            CHECK(base != layoutFingerprint(starts, 99, tracks), "another item count");

            CountingTrackList changed(paths);
            changed.paths()[30] = "mac-volume://music/other.flac";
            CHECK(base != layoutFingerprint(starts, 100, changed), "another track at a group's start");

            CountingTrackList subsong(paths);
            subsong.subsongOfAll = 1;
            CHECK(base != layoutFingerprint(starts, 100, subsong), "another subsong of the same file");

            CountingTrackList inside(paths);
            inside.paths()[31] = "mac-volume://music/other.flac";
            CHECK(base == layoutFingerprint(starts, 100, inside), "not a track inside a group, which is the trade-off");

            CountingTrackList swapped(paths);
            std::swap(swapped.paths()[0], swapped.paths()[10]);
            CHECK(base != layoutFingerprint(starts, 100, swapped), "two groups swapped");
        }

        {
            g_context = "sampling";
            // Up to 4,096 groups: all of them.
            CountingTrackList all(pathsOf(4096));
            layoutFingerprint(everyNth(4096, 1), 4096, all);
            CHECK_EQ(all.reads.size(), 4096, "every group");

            // 4,097: every 2nd and the last.
            CountingTrackList justOver(pathsOf(4097));
            layoutFingerprint(everyNth(4097, 1), 4097, justOver);
            CHECK_EQ(justOver.reads.size(), 2049, "the first of each pair; the last is one of them");
            CHECK_EQ(justOver.reads.front(), 0, "from the first");
            CHECK_EQ(justOver.reads.back(), 4096, "to the last");

            // An even count's last isn't on the stride, so it's added.
            CountingTrackList even(pathsOf(4098));
            layoutFingerprint(everyNth(4098, 1), 4098, even);
            CHECK_EQ(even.reads.size(), 2050, "2,049 on the stride and the last");
            CHECK_EQ(even.reads.back(), 4097, "the last");

            // A ceiling on the cost, whatever the size.
            for (size_t groups : {(size_t)8192, (size_t)8193, (size_t)50000, (size_t)200000}) {
                CountingTrackList big(pathsOf(groups));
                layoutFingerprint(everyNth(groups, 1), groups, big);
                CHECK(big.reads.size() <= 4097, "at most 4,097 tracks read");
                CHECK(big.reads.back() == groups - 1, "and the last is one");
            }

            // The stride goes by G, so the same layout samples the same tracks however long the list.
            CountingTrackList shortList(pathsOf(9000));
            CountingTrackList longList(pathsOf(90000));
            NSArray<NSNumber *> *starts = everyNth(9000, 1);
            layoutFingerprint(starts, 9000, shortList);
            layoutFingerprint(starts, 90000, longList);
            CHECK(shortList.reads == longList.reads, "same tracks read");
        }

        {
            g_context = "a list shorter than the layout";
            CountingTrackList tracks(pathsOf(5));
            layoutFingerprint(@[@0, @3, @9, @-1], 10, tracks);
            CHECK_EQ(tracks.reads.size(), 2, "only what's there is read");
        }

        {
            // Worked out by hand, so the oracle has to be right as well as detectFull agreeing.
            const GroupSpec plain = specOf(false, true);
            const GroupSpec discs = specOf(true, true);
            const GroupSpec discsNoFirst = specOf(true, false);
            const Tracks twoGroups = tracksOf({"A", "A", "A", "A", "A", "B", "B", "B", "B", "B"});
            const std::vector<SeamCase> cases = {
                {"a seam inside a group", twoGroups, plain, 3, @[@0, @5], @[@"A", @"B"], @[@50, @50], @[], @[]},
                {"a seam on a group change", twoGroups, plain, 5, @[@0, @5], @[@"A", @"B"], @[@50, @50], @[], @[]},
                {"a seam at every track", twoGroups, plain, 1, @[@0, @5], @[@"A", @"B"], @[@50, @50], @[], @[]},
                {"one disc over a seam", tracksOf({"A", "A", "A", "A"}, {"1", "1", "1", "1"}), discs, 2, @[@0], @[@"A"],
                 @[@40], @[@0], @[@"1"]},
                {"a seam on a subgroup change", tracksOf({"A", "A", "A", "A"}, {"1", "1", "2", "2"}), discs, 2, @[@0],
                 @[@"A"], @[@40], @[@0, @2], @[@"1", @"2"]},
                {"a seam on a subgroup change, first hidden", tracksOf({"A", "A", "A", "A"}, {"1", "1", "2", "2"}),
                 discsNoFirst, 2, @[@0], @[@"A"], @[@40], @[@2], @[@"2"]},
                {"a seam just past a subgroup change", tracksOf({"A", "A", "A", "A"}, {"1", "2", "2", "2"}), discs, 2,
                 @[@0], @[@"A"], @[@40], @[@0, @1], @[@"1", @"2"]},
                {"a group's first disc after the seam, not on its first track",
                 tracksOf({"A", "A", "A", "A"}, {"", "", "1", "2"}), discs, 2, @[@0], @[@"A"], @[@40], @[@3], @[@"2"]},
                {"missing disc tags on a seam", tracksOf({"A", "A", "A", "A", "A"}, {"1", "", "", "1", "2"}), discs, 2,
                 @[@0], @[@"A"], @[@50], @[@0, @4], @[@"1", @"2"]},
                {"the next group on a seam, same disc", tracksOf({"A", "A", "B", "B"}, {"1", "1", "1", "1"}), discs, 2,
                 @[@0, @2], @[@"A", @"B"], @[@20, @20], @[@0, @2], @[@"1", @"1"]},
                {"the next group on a seam, same disc, first hidden",
                 tracksOf({"A", "A", "B", "B"}, {"1", "1", "1", "1"}), discsNoFirst, 2, @[@0, @2], @[@"A", @"B"],
                 @[@20, @20], @[], @[]},
                {"a group and a disc change together", tracksOf({"A", "A", "B", "B"}, {"1", "1", "2", "2"}), discs, 2,
                 @[@0, @2], @[@"A", @"B"], @[@20, @20], @[@0, @2], @[@"1", @"2"]},
                {"no header is one group, not one a chunk", tracksOf({"", "", ""}), plain, 1, @[@0], @[@""], @[@30], @[],
                 @[]},
                {"no header, then one", tracksOf({"", "", "A"}), plain, 2, @[@0, @2], @[@"", @"A"], @[@20, @10], @[], @[]},
                {"a header, then none", tracksOf({"A", ""}), plain, 1, @[@0, @1], @[@"A", @""], @[@10, @10], @[], @[]},
                {"bad bytes compare as bytes", tracksOf({"\xC3\x28", "\xC3\x28", "B"}), plain, 1, @[@0, @2], @[@"", @"B"],
                 @[@20, @10], @[], @[]},
                {"lengths that add nothing, over a seam", tracksOf({"A", "A", "A", "A"}, {}, {10, -1, 0, 2.5}), plain, 2,
                 @[@0], @[@"A"], @[@12.5], @[], @[]},
                {"a duration cut only at the end", tracksOf({"A", "A"}, {}, {0.06, 0.06}), plain, 1, @[@0], @[@"A"],
                 @[@0.1], @[], @[]},
                // As a float this is just under 0.7, which would cut to 0.6.
                {"lengths add up as doubles", tracksOf({"A"}, {}, {0.7}), plain, 1, @[@0], @[@"A"], @[@0.7], @[], @[]},
            };

            for (const SeamCase &seam : cases) {
                g_context = std::string("seam table: ") + seam.name;
                const GroupLayout oracle = wholeListBeforeS16(seam.tracks, seam.spec);
                checkArray(oracle.groupStarts, seam.groupStarts, "oracle's group starts");
                checkArray(oracle.groupHeaders, seam.groupHeaders, "oracle's group headers");
                checkArray(oracle.groupDurations, seam.durations, "oracle's durations");
                checkArray(oracle.subgroupStarts, seam.subgroupStarts, "oracle's subgroup starts");
                checkArray(oracle.subgroupHeaders, seam.subgroupHeaders, "oracle's subgroup headers");

                FakeSource source(seam.tracks);
                GroupLayoutPtr found = detectFull(source, seam.spec, nullptr, seam.chunk);
                CHECK(found != nullptr, "not cancelled");
                if (found) checkSameLayout(*found, oracle, "the table's chunk");
                CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");

                for (size_t chunk = 1; chunk <= seam.tracks.size() + 1; chunk++) {
                    FakeSource each(seam.tracks);
                    GroupLayoutPtr again = detectFull(each, seam.spec, nullptr, chunk);
                    if (again) checkSameLayout(*again, oracle, "every other chunk");
                }
            }
        }

        {
            // On the real chunk size: a group over the seam at 2,048, its disc changing right there,
            // and a group starting right on the seam at 4,096.
            g_context = "the real seams";
            Tracks tracks(5000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = i < 2000 ? "A" : i < 2100 ? "B" : i < 4000 ? "C" : i < 4096 ? "D" : "E";
                tracks[i].subgroup = i < 2048 ? "1" : "2";
                tracks[i].length = 1;
            }
            CHECK_EQ(kDetectionChunk, 2048, "the size the design and the seams here are about");
            const GroupSpec spec = specOf(true, false);
            FakeSource source(tracks);
            GroupLayoutPtr found = detectFull(source, spec, nullptr);
            CHECK(found != nullptr, "not cancelled");
            if (found) {
                checkArray(found->groupStarts, @[@0, @2000, @2100, @4000, @4096], "no group from a seam");
                checkArray(found->groupDurations, @[@2000, @100, @1900, @96, @904], "lengths add up over seams");
                checkArray(found->subgroupStarts, @[@2048], "the disc change on the seam");
                checkArray(found->subgroupHeaders, @[@"2"], "and its text");
                checkSameLayout(*found, wholeListBeforeS16(tracks, spec), "the result from before S16");
                CHECK(found->isFull(), "the whole list");
            }
            CHECK_EQ(source.prepares.size(), 3, "three chunks");
            CHECK_EQ(source.prepares[0].begin, 0, "the first's begin");
            CHECK_EQ(source.prepares[0].end, 2048, "the first's end");
            CHECK_EQ(source.prepares[1].end, 4096, "the second's end");
            CHECK_EQ(source.prepares[2].begin, 4096, "the third's begin");
            CHECK_EQ(source.prepares[2].end, 5000, "the third's end");
        }

        {
            // P2.
            g_context = "any chunk size is the result from before S16";
            for (uint32_t seed = 1; seed <= 20; seed++) {
                const Tracks tracks = randomTracks(seed, 30 + seed, 0);
                for (const GroupSpec &spec : {specOf(false, true), specOf(true, true), specOf(true, false)}) {
                    const GroupLayout oracle = wholeListBeforeS16(tracks, spec);
                    for (size_t chunk = 1; chunk <= tracks.size() + 1; chunk++) {
                        FakeSource source(tracks);
                        GroupLayoutPtr found = detectFull(source, spec, nullptr, chunk);
                        CHECK(found != nullptr, "not cancelled");
                        if (found) checkSameLayout(*found, oracle, "chunked");
                        CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                    }
                }
            }
            const Tracks two = tracksOf({"A", "B"});
            FakeSource zero(two);
            GroupLayoutPtr found = detectFull(zero, specOf(false, true), nullptr, 0);
            CHECK(found != nullptr && found->isFull(), "a chunk size of 0 still ends");
        }

        {
            g_context = "cancellation";
            const Tracks tracks = evenTracks(5000, 7);
            const GroupSpec spec = specOf(true, true);

            FakeSource before(tracks);
            CHECK(detectFull(before, spec, [] { return true; }) == nullptr, "before the first chunk");
            CHECK_EQ(before.prepares.size(), 0, "nothing prepared");
            CHECK_EQ(before.headerCalls, 0, "nothing read");

            int looks = 0;
            FakeSource between(tracks);
            CHECK(detectFull(between, spec, [&] { return ++looks > 1; }) == nullptr, "after the first chunk");
            CHECK_EQ(looks, 2, "looked at once per chunk");
            CHECK_EQ(between.prepares.size(), 1, "the second chunk wasn't prepared");
            CHECK_EQ(between.headerCalls, kDetectionChunk, "nor read");

            looks = 0;
            FakeSource never(tracks);
            GroupLayoutPtr whole = detectFull(never, spec, [&] {
                looks++;
                return false;
            });
            CHECK(whole != nullptr, "a detection still wanted finishes");
            CHECK_EQ(looks, 3, "one look per chunk, so a chunk's work is the longest a cancel waits");

            looks = 0;
            FakeSource last(tracks);
            CHECK(detectFull(last, spec, [&] { return ++looks > 3; }) != nullptr, "there's no look after the last chunk");
        }

        {
            g_context = "what a job looks at";
            DetectionTokens tokens;
            const Cancelled first = tokens.cancelledFor(tokens.begin());
            CHECK(!first(), "a new job is wanted");
            const Cancelled second = tokens.cancelledFor(tokens.begin());
            CHECK(first(), "the next one cancels it");
            CHECK(!second(), "and is wanted itself");
            tokens.cancelAll();
            CHECK(second(), "cancelAll reaches the latest");
            const Cancelled third = tokens.cancelledFor(tokens.begin());
            CHECK(!third(), "and a job after it is wanted");

            Cancelled outlives;
            {
                DetectionTokens goes;
                outlives = goes.cancelledFor(goes.begin());
                CHECK(!outlives(), "wanted");
                goes.cancelAll();
            }
            CHECK(outlives(), "it can still say so after the panel has gone");

            DetectionTokens other;
            const Cancelled elsewhere = other.cancelledFor(other.begin());
            tokens.cancelAll();
            CHECK(!elsewhere(), "one panel's cancel doesn't reach another's job");
        }

        {
            g_context = "nothing to detect";
            const Tracks tracks = evenTracks(100, 7);
            GroupSpec ungrouped = specOf(true, true);
            ungrouped.headerPattern.clear();

            FakeSource full(tracks);
            GroupLayoutPtr flat = detectFull(full, ungrouped, nullptr);
            CHECK(flat != nullptr && equalRaw(*flat, flatLayout(100)), "no pattern is flat");
            CHECK_EQ(full.prepares.size(), 0, "and reads nothing");

            FakeSource window(tracks);
            flat = detectWindow(window, ungrouped, 50, 10, 10);
            CHECK(flat != nullptr && equalRaw(*flat, flatLayout(100)), "a window too");
            CHECK_EQ(window.prepares.size(), 0, "reading nothing too");

            const Tracks none;
            FakeSource empty(none);
            flat = detectFull(empty, specOf(true, true), nullptr);
            CHECK(flat != nullptr && equalRaw(*flat, flatLayout(0)), "no items is flat");
            flat = detectWindow(empty, specOf(true, true), 5, 10, 10);
            CHECK(flat != nullptr && equalRaw(*flat, flatLayout(0)), "a window too");
            CHECK_EQ(empty.prepares.size(), 0, "reading nothing");
        }

        {
            g_context = "no subgroup pattern";
            const Tracks tracks = evenTracks(100, 7);
            FakeSource full(tracks);
            detectFull(full, specOf(false, true), nullptr);
            CHECK_EQ(full.subgroupCalls, 0, "isn't asked for, whole");
            FakeSource window(tracks);
            detectWindow(window, specOf(false, true), 50, 10, 10);
            CHECK_EQ(window.subgroupCalls, 0, "or in a window");
        }

        {
            g_context = "what detectFull makes is what the cache takes";
            const Tracks tracks = evenTracks(100, 7);
            const GroupSpec spec = specOf(true, true);
            FakeSource source(tracks);
            GroupLayout layout = *detectFull(source, spec, nullptr);
            CHECK(layout.fingerprint == 0, "the fingerprint is for whoever holds the list");
            layout.fingerprint = 0x1234;
            GroupLayoutPtr back = decodeGroupCache(encodeGroupCache(layout));
            CHECK(back != nullptr, "written and read");
            if (back) {
                checkSameLayout(*back, layout, "the same");
                CHECK(back->fingerprint == 0x1234, "the fingerprint too");
            }

            FakeSource windowSource(tracks);
            GroupLayoutPtr reachesEnd = detectWindow(windowSource, spec, 99, 0, 0);
            CHECK(reachesEnd != nullptr && reachesEnd->detectedEnd == 100 && !reachesEnd->isFull(), "a window to the end");
            CHECK(encodeGroupCache(*reachesEnd) == nil, "isn't written");
        }

        {
            g_context = "window table";
            // A A A B B B B C C C D D
            const Tracks tracks = tracksOf({"A", "A", "A", "B", "B", "B", "B", "C", "C", "C", "D", "D"});
            const GroupSpec spec = specOf(false, true);
            struct Row {
                const char *what;
                size_t target, before, after;
                size_t begin, end;
                NSArray *groupStarts;
                NSArray *groupHeaders;
                NSArray *durations;
            };
            const std::vector<Row> rows = {
                {"inside a group, out to its ends", 5, 0, 0, 3, 7, @[@3], @[@"B"], @[@40]},
                {"first of its group, alone", 3, 0, 0, 3, 7, @[@3], @[@"B"], @[@40]},
                {"first of its group, one before takes that group in", 3, 1, 0, 0, 7, @[@0, @3], @[@"A", @"B"], @[@30, @40]},
                {"last of its group, one after takes the next in", 6, 0, 1, 3, 10, @[@3, @7], @[@"B", @"C"], @[@40, @30]},
                {"before past the start", 1, 50, 0, 0, 3, @[@0], @[@"A"], @[@30]},
                {"after past the end", 10, 0, 50, 10, 12, @[@10], @[@"D"], @[@20]},
                {"a target past the end is the last track", 99, 0, 0, 10, 12, @[@10], @[@"D"], @[@20]},
                {"sizes that would overflow", 5, SIZE_MAX, SIZE_MAX, 0, 12, @[@0, @3, @7, @10],
                 @[@"A", @"B", @"C", @"D"], @[@30, @40, @30, @20]},
            };
            for (const Row &row : rows) {
                g_context = std::string("window table: ") + row.what;
                FakeSource source(tracks);
                GroupLayoutPtr window = detectWindow(source, spec, row.target, row.before, row.after);
                CHECK(window != nullptr, "a layout");
                if (!window) continue;
                CHECK_EQ(window->itemCount, tracks.size(), "item count");
                CHECK_EQ(window->detectedBegin, row.begin, "begin");
                CHECK_EQ(window->detectedEnd, row.end, "end");
                checkArray(window->groupStarts, row.groupStarts, "group starts");
                checkArray(window->groupHeaders, row.groupHeaders, "group headers");
                checkArray(window->groupDurations, row.durations, "durations");
                CHECK(window->specKey == spec.key(), "spec key");
                CHECK_EQ(source.prepares.size(), 1, "one prepare");
                CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
            }

            g_context = "window table: the whole list is a full layout";
            FakeSource source(tracks);
            GroupLayoutPtr all = detectWindow(source, spec, 5, 100, 100);
            CHECK(all != nullptr && all->isFull(), "full");
            if (all) checkSameLayout(*all, wholeListBeforeS16(tracks, spec), "the result from before S16");

            g_context = "window table: a window's first track starts a group whatever its header";
            const Tracks noHeader = tracksOf({"A", "", "", "B"});
            FakeSource noHeaderSource(noHeader);
            GroupLayoutPtr blank = detectWindow(noHeaderSource, spec, 2, 0, 0);
            CHECK(blank != nullptr, "a layout");
            if (blank) {
                checkArray(blank->groupStarts, @[@1], "a group, though currentHeader starts out as this one");
                checkArray(blank->groupHeaders, @[@""], "with no text");
            }

            g_context = "window table: discs";
            const Tracks discs = tracksOf({"A", "A", "A", "B", "B", "B", "C"}, {"1", "2", "2", "1", "1", "2", "1"});
            FakeSource on(discs);
            GroupLayoutPtr shown = detectWindow(on, specOf(true, true), 4, 0, 0);
            CHECK(shown != nullptr, "a layout");
            if (shown) {
                checkArray(shown->subgroupStarts, @[@3, @5], "first shown");
                checkArray(shown->subgroupHeaders, @[@"1", @"2"], "and the change");
            }
            FakeSource off(discs);
            GroupLayoutPtr hidden = detectWindow(off, specOf(true, false), 4, 0, 0);
            CHECK(hidden != nullptr, "a layout");
            if (hidden) {
                checkArray(hidden->subgroupStarts, @[@5], "first hidden, as in a full scan");
                checkArray(hidden->subgroupHeaders, @[@"2"], "the change only");
            }
        }

        {
            // P3, for every target. The long runs send walks past the first prepare.
            g_context = "a window equals the full scan inside it";
            struct Reach {
                size_t before, after;
            };
            const Reach reaches[] = {{0, 0}, {3, 0}, {1, 3}, {8, 20}, {64, 40}};
            const std::vector<std::pair<uint32_t, uint32_t>> lists = {{101, 0}, {102, 0}, {103, 6}, {104, 3}};
            for (const auto &[seed, longRunEvery] : lists) {
                const Tracks tracks = randomTracks(seed, 240, longRunEvery);
                for (const GroupSpec &spec : {specOf(true, true), specOf(true, false)}) {
                    const GroupLayout full = wholeListBeforeS16(tracks, spec);
                    NSSet<NSNumber *> *fullStarts = [NSSet setWithArray:full.groupStarts];
                    for (const Reach &reach : reaches) {
                        for (size_t target = 0; target < tracks.size(); target++) {
                            FakeSource source(tracks);
                            GroupLayoutPtr window = detectWindow(source, spec, target, reach.before, reach.after);
                            CHECK(window != nullptr, "a layout");
                            if (!window) continue;
                            const size_t from = target >= reach.before ? target - reach.before : 0;
                            const size_t to = std::min(target + reach.after + 1, tracks.size());
                            CHECK(window->detectedBegin <= from, "covers what was asked before");
                            CHECK(window->detectedEnd >= to, "and after");
                            CHECK([fullStarts containsObject:@(window->detectedBegin)], "begins where a group does");
                            CHECK(window->detectedEnd == tracks.size() ||
                                      [fullStarts containsObject:@(window->detectedEnd)],
                                  "ends where a group does");
                            checkSameLayout(*window, sliceOf(full, window->detectedBegin, window->detectedEnd), "the slice");
                            CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                            CHECK(source.prepares.size() <= 11, "the first, and at most five steps a side");
                            CHECK_EQ(source.preparedTracks, distinctTracks(source.prepares), "no track read twice");
                            CHECK_EQ(source.headerCalls, source.preparedTracks, "and each header asked for once");
                        }
                    }
                }
            }
        }

        {
            // The first prepare's edge lands exactly on the group's, so only a second look can tell.
            g_context = "a group that ends exactly at the margin";
            Tracks tracks(600);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = i < 136 ? "A" : i < 265 ? "B" : "C";
                tracks[i].length = 1;
            }
            const GroupSpec spec = specOf(false, true);
            FakeSource source(tracks);
            GroupLayoutPtr window = detectWindow(source, spec, 200, 0, 0);
            CHECK(window != nullptr, "a layout");
            if (window) {
                CHECK_EQ(window->detectedBegin, 136, "begins at the group's start");
                CHECK_EQ(window->detectedEnd, 265, "ends at the group's end");
                checkArray(window->groupStarts, @[@136], "one group");
                checkArray(window->groupDurations, @[@129], "whole");
            }
            CHECK_EQ(source.prepares.size(), 3, "a second look on each side");
            CHECK_EQ(source.prepares[1].begin, 72, "the next step back");
            CHECK_EQ(source.prepares[1].end, 136, "from what's read");
            CHECK_EQ(source.prepares[2].begin, 265, "the next step on");
            CHECK_EQ(source.prepares[2].end, 329, "the same size");
            CHECK_EQ(source.preparedTracks, 129 + 64 + 64, "and nothing past those");
        }

        {
            // The one S14 read about 4,200 tracks for.
            g_context = "a group a little past the margin";
            Tracks tracks(10000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = i < 5000 ? "Album " + std::to_string(i / 10)
                                            : i < 5065 ? "Long" : "Album " + std::to_string(i / 10);
                tracks[i].length = 1;
            }
            const GroupSpec spec = specOf(false, true);
            FakeSource source(tracks);
            GroupLayoutPtr window = detectWindow(source, spec, 5000, 0, 0);
            CHECK(window != nullptr, "a layout");
            if (window) {
                CHECK_EQ(window->detectedBegin, 5000, "begins at its start");
                CHECK_EQ(window->detectedEnd, 5065, "ends at its end");
                checkArray(window->groupDurations, @[@65], "whole");
            }
            CHECK_EQ(source.prepares.size(), 2, "the margin, then one step on");
            CHECK_EQ(source.preparedTracks, 129 + 64, "under 200 tracks, for a group of 65");

            g_context = "a long group, by how long";
            struct Row {
                size_t tracksPast;
                size_t prepares;
                size_t read;
            };
            // Past the window on one side, starting a group at the target so the other finds its edge at once.
            const Row rows[] = {
                {63, 1, 1 + 64 + 64},
                {64, 2, 1 + 64 + 64 + 64},
                {128, 3, 1 + 64 + 64 + 64 + 128},
                {256, 4, 1 + 64 + 64 + 64 + 128 + 256},
                {1000, 5, 1 + 64 + 64 + 64 + 128 + 256 + 512},
                {2047, 6, 1 + 64 + 2048},
            };
            for (const Row &row : rows) {
                Tracks one(8000);
                for (size_t i = 0; i < one.size(); i++) {
                    one[i].header = i >= 4000 && i <= 4000 + row.tracksPast ? "Long" : "Before " + std::to_string(i);
                    one[i].length = 1;
                }
                FakeSource longOne(one);
                GroupLayoutPtr found = detectWindow(longOne, spec, 4000, 0, 0);
                CHECK(found != nullptr, "a layout");
                if (found) CHECK_EQ(found->detectedEnd, 4001 + row.tracksPast, "out to its end");
                // Each track before it is its own group, so the walk back stops at the first it reads.
                CHECK_EQ(longOne.preparedTracks, row.read, "this many reads");
                CHECK_EQ(longOne.prepares.size(), row.prepares, "in this many goes");
            }
        }

        {
            g_context = "a group past the walk cap";
            CHECK_EQ(kWindowWalkCap, 2048, "the cap the design set");
            Tracks tracks(10000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = "Long";
                tracks[i].subgroup = i < 1000 ? "1" : i < 2500 ? "2" : i < 4000 ? "3" : "4";
                tracks[i].length = 1;
            }
            FakeSource source(tracks);
            GroupLayoutPtr window = detectWindow(source, specOf(true, true), 2500, 0, 0);
            CHECK(window != nullptr, "a layout");
            if (window) {
                CHECK_EQ(window->detectedBegin, 452, "cut 2,048 back");
                CHECK_EQ(window->detectedEnd, 4549, "and 2,048 on");
                checkArray(window->groupStarts, @[@452], "a start the full scan doesn't have, until correction");
                checkArray(window->groupHeaders, @[@"Long"], "the right text");
                checkArray(window->groupDurations, @[@0], "no time, as what's covered isn't the group's");
                checkArray(window->subgroupStarts, @[@452, @1000, @2500, @4000], "a subgroup at the cut, and the real ones");
                CHECK(!window->isFull(), "not full");
            }
            CHECK_EQ(source.prepares.size(), 1 + 5 + 5, "the margin, then five steps a side");
            CHECK_EQ(source.preparedTracks, 2048 + 1 + 2048, "and no track twice");

            g_context = "a group cut on one side";
            Tracks cut(10000);
            for (size_t i = 0; i < cut.size(); i++) {
                cut[i].header = i < 5000 ? "Before " + std::to_string(i / 10) : "Long";
                cut[i].length = 1;
            }
            FakeSource endCut(cut);
            GroupLayoutPtr atEnd = detectWindow(endCut, specOf(false, true), 5000, 20, 0);
            CHECK(atEnd != nullptr, "a layout");
            if (atEnd) {
                const NSUInteger last = atEnd->groupDurations.count - 1;
                CHECK_EQ(atEnd->detectedEnd, 5001 + 2048, "cut at the cap");
                CHECK_DOUBLE_EQ(atEnd->groupDurations[last].doubleValue, 0, "the cut one has no time");
                CHECK_DOUBLE_EQ(atEnd->groupDurations[0].doubleValue, 10, "a whole one has its own");
                CHECK(![atEnd->groupHeaders[last] isEqualToString:@""], "and the cut one its text");
            }
            FakeSource startCut(cut);
            GroupLayoutPtr atStart = detectWindow(startCut, specOf(false, true), 9500, 0, 0);
            CHECK(atStart != nullptr, "a layout");
            if (atStart) {
                CHECK_EQ(atStart->detectedBegin, 9500 - 2048, "cut back at the cap");
                CHECK_EQ(atStart->detectedEnd, 10000, "to the list's end, which is no cut");
                CHECK_DOUBLE_EQ(atStart->groupDurations[0].doubleValue, 0, "no time, cut on one side is enough");
            }
            Tracks wholeOfIt(3000);
            for (Track &track : wholeOfIt) {
                track.header = "All";
                track.length = 1;
            }
            FakeSource noCut(wholeOfIt);
            GroupLayoutPtr reachesBoth = detectWindow(noCut, specOf(false, true), 1500, 0, 0);
            CHECK(reachesBoth != nullptr && reachesBoth->isFull(), "caps past both ends of the list: it's all of it");
            if (reachesBoth) checkArray(reachesBoth->groupDurations, @[@3000], "with its time");
        }

        {
            // A cut group next to whole ones: the whole ones are still the full scan's.
            g_context = "a cut group leaves the others alone";
            Tracks tracks(6000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = i < 3000 ? "Long" : "Album " + std::to_string(i / 10);
                tracks[i].subgroup = i < 3000 ? "1" : "Disc " + std::to_string(i % 3);
                tracks[i].length = 1;
            }
            const GroupSpec spec = specOf(true, true);
            const GroupLayout full = wholeListBeforeS16(tracks, spec);
            FakeSource source(tracks);
            GroupLayoutPtr window = detectWindow(source, spec, 3000, 200, 20);
            CHECK(window != nullptr, "a layout");
            if (window) {
                CHECK_EQ(window->detectedBegin, 752, "the long group cut");
                checkSameLayout(sliceOf(*window, 3000, window->detectedEnd), sliceOf(full, 3000, window->detectedEnd),
                                "the rest are the full scan's");
            }
        }

        {
            // Calls are what's counted, because wall-clock under ASan wouldn't tell. In a real source
            // a prepare is the cost, and a read is a pointer into it.
            const size_t before = 64;
            const size_t after = 100;
            const GroupSpec spec = specOf(true, true);

            g_context = "budget: a window at any depth";
            const Tracks fiftyK = evenTracks(50000, 10);
            FakeSource at100(fiftyK);
            detectWindow(at100, spec, 100, before, after);
            FakeSource at49000(fiftyK);
            detectWindow(at49000, spec, 49000, before, after);
            CHECK(at100.headerCalls <= at49000.headerCalls, "no more at 100, where the margin runs into the list's start");
            CHECK_EQ(at49000.prepares.size(), 1, "one prepare");
            CHECK_EQ(at100.prepares.size(), 1, "at both");
            CHECK_EQ(at49000.preparedTracks, before + 1 + after + 2 * 64, "the window and the margins");
            CHECK_EQ(at49000.headerCalls, at49000.preparedTracks, "and each header asked for once");

            FakeSource at1000(fiftyK);
            detectWindow(at1000, spec, 1000, before, after);
            CHECK_EQ(at49000.headerCalls, at1000.headerCalls, "the same header calls at 49,000 as at 1,000");
            CHECK_EQ(at49000.subgroupCalls, at1000.subgroupCalls, "the same subgroup calls");
            CHECK_EQ(at49000.lengthCalls, at1000.lengthCalls, "the same length calls");
            CHECK_EQ(at1000.preparedTracks, at49000.preparedTracks, "prepared the same away from the list's start");

            g_context = "budget: a window on any length of list";
            const Tracks twoHundredK = evenTracks(200000, 10);
            FakeSource longList(twoHundredK);
            detectWindow(longList, spec, 49000, before, after);
            CHECK_EQ(longList.headerCalls, at49000.headerCalls, "the same header calls on 200k");
            CHECK_EQ(longList.preparedTracks, at49000.preparedTracks, "the same prepared");

            g_context = "budget: groups of 7, where no two depths line up by chance";
            const Tracks sevens = evenTracks(50000, 7);
            FakeSource shallow(sevens);
            detectWindow(shallow, spec, 100 + 7 * 200, before, after);
            FakeSource deep(sevens);
            detectWindow(deep, spec, 100 + 7 * 6985, before, after);
            CHECK_EQ(deep.headerCalls, shallow.headerCalls, "the same at the same place in a group");

            g_context = "budget: one group of 50k";
            Tracks oneGroup(50000);
            for (Track &track : oneGroup) track.header = "All";
            FakeSource at10k(oneGroup);
            detectWindow(at10k, spec, 10000, before, after);
            FakeSource at20k(oneGroup);
            detectWindow(at20k, spec, 20000, before, after);
            CHECK_EQ(at20k.headerCalls, at10k.headerCalls, "the same at any depth");
            CHECK_EQ(at20k.prepares.size(), 1 + 5 + 5, "the first, then five steps a side");
            CHECK_EQ(at20k.preparedTracks, before + 1 + after + 2 * kWindowWalkCap, "out to the caps, each track once");

            g_context = "budget: the whole list";
            FakeSource whole(fiftyK);
            GroupLayoutPtr found = detectFull(whole, spec, nullptr);
            CHECK(found != nullptr, "not cancelled");
            CHECK_EQ(whole.headerCalls, 50000, "each header once");
            CHECK_EQ(whole.subgroupCalls, 50000, "each subgroup once");
            CHECK_EQ(whole.lengthCalls, 50000, "each length once");
            CHECK_EQ(whole.prepares.size(), 25, "a prepare per chunk");
            CHECK_EQ(whole.preparedTracks, 50000, "nothing prepared twice");
            CHECK_EQ(whole.outside, 0, "reads stay in the range prepared last");
        }

        // ---- A group pattern (P9-5, P9-D10): boundaries on the key, names from each group's first track.
        {
            g_context = "group pattern: a key equal to the header is no group pattern";
            for (uint32_t seed = 1; seed <= 20; seed++) {
                Tracks tracks = randomTracks(seed, 40 + seed, 5);
                for (Track &track : tracks) track.key = track.header;
                for (const bool subgroups : {false, true}) {
                    const GroupSpec plain = specOf(subgroups, seed % 2 == 0);
                    const GroupSpec keyed = keyedSpecOf(subgroups, seed % 2 == 0);
                    FakeSource plainSource(tracks);
                    FakeSource keyedSource(tracks, true);
                    GroupLayoutPtr without = detectFull(plainSource, plain, nullptr, 7);
                    GroupLayoutPtr with = detectFull(keyedSource, keyed, nullptr, 7);
                    CHECK(without && with, "both");
                    if (!without || !with) continue;
                    CHECK(equalRaw(*with, *without), "the same groups");
                    CHECK([with->groupDurations isEqualToArray:without->groupDurations], "the same durations");
                    CHECK(with->specKey != without->specKey, "under another spec key");
                    CHECK_EQ(keyedSource.keyCalls, tracks.size(), "each key once");
                    CHECK(keyedSource.headerCalls < tracks.size() || without->groupStarts.count == tracks.size(),
                          "headers only at a group's first track");
                    CHECK_EQ(keyedSource.headerCalls, with->groupStarts.count, "one per group");
                }
            }
        }

        {
            g_context = "group pattern: the fixture's split album";
            // split, then next: six tracks of three artists on one album, then another album.
            Tracks tracks = tracksOf({"Artist A - Fixture Album One", "Artist A - Fixture Album One",
                                      "Artist B - Fixture Album One", "Artist B - Fixture Album One",
                                      "Artist C - Fixture Album One", "Artist C - Fixture Album One",
                                      "Artist D - Fixture Album Two", "Artist D - Fixture Album Two",
                                      "Artist D - Fixture Album Two"});
            for (size_t i = 0; i < tracks.size(); i++) tracks[i].key = i < 6 ? "[2001] Fixture Album One" : "[2002] Fixture Album Two";
            FakeSource off(tracks);
            GroupLayoutPtr split = detectFull(off, specOf(false, true), nullptr);
            CHECK(split != nullptr, "off");
            if (split) checkArray(split->groupStarts, (@[@0, @2, @4, @6]), "off: one group per artist");
            FakeSource on(tracks, true);
            GroupLayoutPtr joined = detectFull(on, keyedSpecOf(false, true), nullptr);
            CHECK(joined != nullptr, "on");
            if (joined) {
                checkArray(joined->groupStarts, (@[@0, @6]), "on: the album is one group");
                checkArray(joined->groupHeaders, (@[@"Artist A - Fixture Album One", @"Artist D - Fixture Album Two"]),
                           "named by its first track");
                checkArray(joined->groupDurations, (@[@60, @30]), "the whole album's time");
            }
        }

        {
            g_context = "group pattern: any chunk size is the whole list";
            for (uint32_t seed = 1; seed <= 30; seed++) {
                const Tracks tracks = withRandomKeys(randomTracks(seed, 60 + seed * 3, 0), seed, 0);
                for (const GroupSpec &spec : {keyedSpecOf(false, true), keyedSpecOf(true, true), keyedSpecOf(true, false)}) {
                    const GroupLayout oracle = wholeListWithKeys(tracks, spec);
                    for (const size_t chunk : {(size_t)1, (size_t)2, (size_t)7, kDetectionChunk}) {
                        FakeSource source(tracks, true);
                        GroupLayoutPtr found = detectFull(source, spec, nullptr, chunk);
                        CHECK(found != nullptr, "not cancelled");
                        if (found) checkSameLayout(*found, oracle, "chunked");
                        CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                        CHECK_EQ(source.keyCalls, tracks.size(), "each key once");
                    }
                }
            }
        }

        {
            g_context = "group pattern: a window equals the full scan inside it";
            struct Reach {
                size_t before, after;
            };
            const Reach reaches[] = {{0, 0}, {3, 0}, {1, 3}, {8, 20}, {64, 40}};
            const std::vector<std::pair<uint32_t, uint32_t>> lists = {{201, 0}, {202, 0}, {203, 6}, {204, 3}};
            for (const auto &[seed, longRunEvery] : lists) {
                const Tracks tracks = withRandomKeys(randomTracks(seed, 240, longRunEvery), seed, longRunEvery);
                for (const GroupSpec &spec : {keyedSpecOf(true, true), keyedSpecOf(false, false)}) {
                    const GroupLayout full = wholeListWithKeys(tracks, spec);
                    NSSet<NSNumber *> *fullStarts = [NSSet setWithArray:full.groupStarts];
                    for (const Reach &reach : reaches) {
                        for (size_t target = 0; target < tracks.size(); target++) {
                            FakeSource source(tracks, true);
                            GroupLayoutPtr window = detectWindow(source, spec, target, reach.before, reach.after);
                            CHECK(window != nullptr, "a layout");
                            if (!window) continue;
                            const size_t from = target >= reach.before ? target - reach.before : 0;
                            const size_t to = std::min(target + reach.after + 1, tracks.size());
                            CHECK(window->detectedBegin <= from, "covers what was asked before");
                            CHECK(window->detectedEnd >= to, "and after");
                            CHECK([fullStarts containsObject:@(window->detectedBegin)], "begins where a group does");
                            CHECK(window->detectedEnd == tracks.size() || [fullStarts containsObject:@(window->detectedEnd)],
                                  "ends where a group does");
                            checkSameLayout(*window, sliceOf(full, window->detectedBegin, window->detectedEnd), "the slice");
                            CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                            CHECK_EQ(source.preparedTracks, distinctTracks(source.prepares), "no track read twice");
                            CHECK_EQ(source.keyCalls, source.preparedTracks, "each key asked for once");
                        }
                    }
                }
            }
        }

        {
            // Long runs either way, so the walks go past the first prepare on the key and not the header.
            g_context = "group pattern: walks go by the key";
            Tracks tracks(600);
            for (size_t i = 0; i < tracks.size(); i++) {
                // The header changes every 50 tracks; the key runs 100..399 as one, and 0..99 and 400.. by tens.
                tracks[i].header = "Header " + std::to_string(i / 50);
                tracks[i].key = i >= 100 && i < 400 ? "One" : "Key " + std::to_string(i / 10);
                tracks[i].length = 1;
            }
            const GroupSpec spec = keyedSpecOf(false, true);
            FakeSource across(tracks, true);
            GroupLayoutPtr window = detectWindow(across, spec, 250, 0, 0);
            CHECK(window != nullptr, "a layout");
            if (window) {
                CHECK_EQ(window->detectedBegin, 100, "back past three header changes to the key's start");
                CHECK_EQ(window->detectedEnd, 400, "on past three more to its end");
                checkArray(window->groupStarts, @[@100], "one group");
                checkArray(window->groupHeaders, @[@"Header 2"], "named by its first track");
                checkArray(window->groupDurations, @[@300], "whole");
            }
            FakeSource within(tracks, true);
            window = detectWindow(within, spec, 25, 0, 0);
            CHECK(window != nullptr, "a layout");
            if (window) {
                CHECK_EQ(window->detectedBegin, 20, "a key's edge inside a header's run");
                CHECK_EQ(window->detectedEnd, 30, "both sides");
                checkArray(window->groupHeaders, @[@"Header 0"], "the header it's in");
            }
        }

        // Last: it closes the process's gate.
        {
            g_context = "what a job looks at, at quit";
            DetectionTokens tokens;
            const Cancelled wanted = tokens.cancelledFor(tokens.begin());
            CHECK(!wanted(), "wanted");
            hostShutdownGate().beginShutdown();
            CHECK(wanted(), "a job still wanted stops when the host goes down");
            const Cancelled afterQuit = tokens.cancelledFor(tokens.begin());
            CHECK(afterQuit(), "and so does one asked for after that");
        }
    }
    TEST_MAIN_END();
}
