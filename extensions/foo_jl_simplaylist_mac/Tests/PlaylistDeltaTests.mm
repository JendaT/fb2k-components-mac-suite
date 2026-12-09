//
//  PlaylistDeltaTests.mm
//  foo_simplaylist_mac
//
//  What the accumulator makes of a turn's notes, where translateIndex says a track went, what
//  applyDelta does to a layout, and what detectSpan then reads and finds. Tables worked out by
//  hand, then P6 of the speed design: on random lists and random edits, a delta applied and its
//  dirty span detected equals detecting the whole list. Seeded so a failure comes back the same.
//
//  S20's parts: a window that moves as a whole, a dirty span carried from one shift to the next,
//  spanReadBound against what detectSpan reads, and planRefresh, which the panel decides by.
//

// TEST_DEPS: src/Core/DetectionCore.mm src/Core/GroupLayout.mm
// By itself, after the other suites (run_tests.sh): the walk over 50k runs is held to 20 ms and 100 ms.
// TEST_RUN: alone

#import <Foundation/Foundation.h>
#import "../src/Core/PlaylistDelta.h"
#import "TestHarness.h"
#include "FakeTrackSource.h"

#include <algorithm>
#include <chrono>
#include <functional>
#include <optional>
#include <random>
#include <string>
#include <utility>
#include <vector>

using namespace simplaylist;

namespace {

using Ranges = std::vector<IndexRange>;

const PlaylistRef kList = *PlaylistRef::parse("00000000-0000-0000-0000-000000000001");
const PlaylistRef kOtherList = *PlaylistRef::parse("00000000-0000-0000-0000-000000000002");

size_t totalOf(const Ranges &ranges) {
    size_t total = 0;
    for (const IndexRange &range : ranges) total += range.end - range.begin;
    return total;
}

// A note to the accumulator as data, in the shape of the edit it makes when it's alone.
PlaylistEdit ins(size_t at, size_t count, size_t oldCount) {
    return {PlaylistEdit::Insert, oldCount, oldCount + count, {{at, at + count}}};
}
PlaylistEdit rem(Ranges removed, size_t oldCount) {
    const size_t total = totalOf(removed);
    return {PlaylistEdit::Remove, oldCount, oldCount - total, std::move(removed)};
}
PlaylistEdit mod(Ranges ranges, size_t count) {
    return {PlaylistEdit::Modify, count, count, std::move(ranges)};
}
PlaylistEdit ord(size_t first, size_t lastPlusOne, size_t count) {
    return {PlaylistEdit::Reorder, count, count, {{first, lastPlusOne}}};
}

void feed(PlaylistChangeAccumulator &changes, const PlaylistRef &ref, const PlaylistEdit &note) {
    switch (note.kind) {
        case PlaylistEdit::Insert:
            changes.noteInserted(ref, note.ranges[0].begin, note.ranges[0].end - note.ranges[0].begin, note.oldCount);
            break;
        case PlaylistEdit::Remove:
            changes.noteRemoved(ref, note.ranges, note.oldCount, note.newCount);
            break;
        case PlaylistEdit::Modify:
            changes.noteModified(ref, note.ranges, note.newCount);
            break;
        case PlaylistEdit::Reorder:
            changes.noteReordered(ref, note.ranges[0].begin, note.ranges[0].end, note.newCount);
            break;
    }
}

PlaylistDelta accumulated(const std::vector<PlaylistEdit> &notes) {
    PlaylistChangeAccumulator changes;
    for (const PlaylistEdit &note : notes) feed(changes, kList, note);
    return changes.take();
}

// Each note an edit of its own, which the accumulator wouldn't leave, so applyDelta has to compose
// what it otherwise only sees merged.
PlaylistDelta unmerged(const std::vector<PlaylistEdit> &notes) {
    PlaylistDelta delta;
    delta.ref = kList;
    delta.edits = notes;
    if (!notes.empty()) delta.newCount = notes.back().newCount;
    return delta;
}

std::string describe(const std::vector<PlaylistEdit> &edits) {
    std::string text;
    for (const PlaylistEdit &edit : edits) {
        text += "IRMO"[edit.kind];
        text += " " + std::to_string(edit.oldCount) + ">" + std::to_string(edit.newCount);
        for (const IndexRange &range : edit.ranges) {
            text += " [" + std::to_string(range.begin) + "," + std::to_string(range.end) + ")";
        }
        text += "; ";
    }
    return text;
}

// One track per letter, its header. Its subgroup, if it has one, is the digit at the same place.
Tracks lettered(const std::string &letters, const std::string &digits = "") {
    Tracks tracks(letters.size());
    for (size_t i = 0; i < letters.size(); i++) {
        tracks[i].header = std::string(1, letters[i]);
        if (i < digits.size()) tracks[i].subgroup = std::string(1, digits[i]);
        tracks[i].length = 10;
    }
    return tracks;
}

// With a group pattern, the source answers each track's key (FakeTrackSource.h's withDerivedKeys).
GroupLayoutPtr detected(const Tracks &tracks, const GroupSpec &spec) {
    FakeSource source(tracks, spec.hasGroupPattern());
    return detectFull(source, spec, nullptr);
}

// PlaylistLayoutModel.h's preconditions, and what the rest of a layout keeps parallel.
void checkShapeImpl(const GroupLayout &layout, size_t count, const char *file, int line) {
    g_checks++;
    NSArray<NSNumber *> *starts = layout.groupStarts;
    bool good = layout.itemCount == count && layout.groupHeaders.count == starts.count &&
                layout.subgroupHeaders.count == layout.subgroupStarts.count;
    if (starts.count > 0) {
        good = good && starts[0].integerValue == 0 && layout.detectedEnd == count && layout.detectedBegin == 0 &&
               layout.groupDurations.count == starts.count;
    }
    for (NSArray<NSNumber *> *rising : @[starts, layout.subgroupStarts]) {
        NSInteger previous = -1;
        for (NSNumber *start in rising) {
            good = good && start.integerValue > previous && (size_t)start.integerValue < count;
            previous = start.integerValue;
        }
    }
    if (!good) {
        FAIL_AT(file, line, "not a good shape for %zu tracks: %zu tracks, detected %zu..%zu, %s %s %s %s %s", count,
                layout.itemCount, layout.detectedBegin, layout.detectedEnd, starts.description.UTF8String,
                layout.groupHeaders.description.UTF8String, layout.groupDurations.description.UTF8String,
                layout.subgroupStarts.description.UTF8String, layout.subgroupHeaders.description.UTF8String);
    }
}
#define checkShape(layout, count) checkShapeImpl(layout, count, __FILE__, __LINE__)

struct RandomList {
    Tracks tracks;
    std::vector<int> ids;
    int nextId = 0;
};

// Few headers and discs, so that edits keep landing next to a track they can merge with.
class ListEditor {
public:
    explicit ListEditor(uint32_t seed) : m_random(seed) {}

    size_t below(size_t limit) { return limit == 0 ? 0 : m_random() % limit; }

    RandomList randomList(size_t count) {
        RandomList list;
        while (list.tracks.size() < count) {
            const std::string header = randomHeader();
            const size_t run = 1 + below(below(5) == 0 ? 30 : 8);
            for (size_t r = 0; r < run && list.tracks.size() < count; r++) add(list, list.tracks.size(), newTrack(header));
        }
        return list;
    }

    // Makes one change to the list and says what the host would.
    std::optional<PlaylistEdit> edit(RandomList &list) {
        const size_t pick = below(10);
        if (list.tracks.empty() || pick < 3) return insert(list);
        if (pick < 6) return remove(list);
        if (pick < 9) return modify(list);
        return reorder(list);
    }

private:
    std::string randomHeader() {
        static const char *const kHeaders[] = {"A", "B", "C", ""};
        return kHeaders[below(4)];
    }

    Track newTrack(const std::string &header) {
        static const char *const kSubgroups[] = {"", "1", "2"};
        double length = (double)below(400000) / 1000.0;
        if (below(8) == 0) length = below(2) ? 0 : -1;
        return {header, kSubgroups[below(3)], length};
    }

    void add(RandomList &list, size_t at, Track track) {
        list.tracks.insert(list.tracks.begin() + (long)at, std::move(track));
        list.ids.insert(list.ids.begin() + (long)at, list.nextId++);
    }

    // A position next to a change of header half the time, where the rules have most to do.
    size_t position(const RandomList &list, size_t limit) {
        size_t at = below(limit);
        if (below(2) == 0) {
            while (at > 0 && at < list.tracks.size() && list.tracks[at - 1].header == list.tracks[at].header) at--;
        }
        return at;
    }

    std::string neighbourHeader(const RandomList &list, size_t at) {
        if (below(2) == 0 && at > 0) return list.tracks[at - 1].header;
        if (at + 1 < list.tracks.size()) return list.tracks[at + 1].header;
        return randomHeader();
    }

    PlaylistEdit insert(RandomList &list) {
        const size_t oldCount = list.tracks.size();
        const size_t at = position(list, oldCount + 1);
        const size_t count = 1 + below(4);
        for (size_t i = 0; i < count; i++) {
            const std::string header =
                below(2) == 0 && oldCount > 0 ? list.tracks[std::min(at, list.tracks.size() - 1)].header : randomHeader();
            add(list, at + i, newTrack(header));
        }
        return ins(at, count, oldCount);
    }

    PlaylistEdit remove(RandomList &list) {
        const size_t oldCount = list.tracks.size();
        Ranges ranges;
        if (below(12) == 0) {
            ranges.push_back({0, oldCount});
        } else {
            const size_t pieces = 1 + below(3);
            size_t from = 0;
            for (size_t p = 0; p < pieces && from < oldCount; p++) {
                const size_t begin = std::max(from, position(list, oldCount));
                size_t end = std::min(begin + 1 + below(4), oldCount);
                // A whole run of one header, now and then.
                if (below(3) == 0) {
                    while (end < oldCount && list.tracks[end].header == list.tracks[begin].header) end++;
                }
                ranges.push_back({begin, end});
                from = end + 1;
            }
        }
        for (auto range = ranges.rbegin(); range != ranges.rend(); ++range) {
            list.tracks.erase(list.tracks.begin() + (long)range->begin, list.tracks.begin() + (long)range->end);
            list.ids.erase(list.ids.begin() + (long)range->begin, list.ids.begin() + (long)range->end);
        }
        return rem(std::move(ranges), oldCount);
    }

    PlaylistEdit modify(RandomList &list) {
        const size_t count = list.tracks.size();
        Ranges ranges;
        const size_t pieces = 1 + below(3);
        size_t from = 0;
        for (size_t p = 0; p < pieces && from < count; p++) {
            const size_t begin = std::max(from, position(list, count));
            const size_t end = std::min(begin + 1 + below(3), count);
            for (size_t i = begin; i < end; i++) {
                const size_t how = below(6);
                std::string header = list.tracks[i].header;
                if (how < 3) header = neighbourHeader(list, i);
                else if (how == 3) header = randomHeader();
                list.tracks[i] = newTrack(header);
            }
            ranges.push_back({begin, end});
            from = end + 1;
        }
        return mod(std::move(ranges), count);
    }

    std::optional<PlaylistEdit> reorder(RandomList &list) {
        const size_t count = list.tracks.size();
        const size_t begin = position(list, count);
        const size_t end = std::min(begin + 2 + below(below(4) == 0 ? 20 : 4), count);
        std::vector<size_t> order;
        for (size_t i = begin; i < end; i++) order.push_back(i);
        std::shuffle(order.begin(), order.end(), m_random);
        // The first and the last that moved, as on_items_reordered will look for.
        size_t first = end;
        size_t last = begin;
        Tracks tracks;
        std::vector<int> ids;
        for (size_t i = 0; i < order.size(); i++) {
            if (order[i] != begin + i) {
                first = std::min(first, begin + i);
                last = begin + i + 1;
            }
            tracks.push_back(list.tracks[order[i]]);
            ids.push_back(list.ids[order[i]]);
        }
        if (first >= last) return std::nullopt;
        std::copy(tracks.begin(), tracks.end(), list.tracks.begin() + (long)begin);
        std::copy(ids.begin(), ids.end(), list.ids.begin() + (long)begin);
        return ord(first, last, count);
    }

    std::mt19937 m_random;
};

// Where each position's pointer goes in one edit, worked out from a list of who survives rather
// than from ranges, so it isn't translateIndex over again.
void movePointers(std::vector<size_t> &pointers, const PlaylistEdit &edit) {
    if (edit.kind == PlaylistEdit::Insert) {
        const size_t at = edit.ranges[0].begin;
        const size_t by = edit.ranges[0].end - at;
        for (size_t &pointer : pointers) {
            if (pointer >= at) pointer += by;
        }
    } else if (edit.kind == PlaylistEdit::Remove) {
        std::vector<bool> gone(edit.oldCount, false);
        for (const IndexRange &range : edit.ranges) {
            for (size_t i = range.begin; i < range.end; i++) gone[i] = true;
        }
        std::vector<size_t> survivor(edit.oldCount, 0);
        size_t place = edit.newCount;
        for (size_t i = edit.oldCount; i-- > 0;) {
            if (!gone[i]) place--;
            // Nothing after it: the last track, or 0 if there's none.
            survivor[i] = place >= edit.newCount ? (edit.newCount > 0 ? edit.newCount - 1 : 0) : place;
        }
        // A list emptied and added to leaves a pointer past the end. Those deltas start over, so
        // it isn't compared.
        for (size_t &pointer : pointers) pointer = survivor[std::min(pointer, edit.oldCount - 1)];
    }
}

struct Tally {
    size_t deltas = 0;
    size_t startedOver = 0;
    size_t readLess = 0;
    size_t readFewerTracksThanHalf = 0;
};

// P6, one delta on a list that's already had the edits.
void checkDelta(const GroupLayout &old, const PlaylistDelta &delta, const RandomList &list, const GroupSpec &spec,
                size_t chunk, const std::vector<PlaylistEdit> &notes, Tally &tally) {
    const std::string saved = g_context;
    g_context += " " + describe(notes);

    const AppliedDelta applied = applyDelta(old, delta);
    // A group pattern's keys come from each track's own fields, so an edit that changes a track changes its key too.
    const bool keyed = spec.hasGroupPattern();
    const Tracks tracks = keyed ? withDerivedKeys(list.tracks) : list.tracks;
    GroupLayoutPtr whole = detected(tracks, spec);
    tally.deltas++;
    if (delta.replaceAll) {
        CHECK(applied.shifted == nullptr, "nothing to shift");
        tally.startedOver++;
    } else {
        CHECK(applied.shifted != nullptr, "shifted");
        if (applied.shifted) {
            checkShape(*applied.shifted, list.tracks.size());
            GroupLayoutPtr result = applied.shifted;
            if (applied.dirty) {
                CHECK(applied.dirty->begin <= applied.dirty->end && applied.dirty->end <= list.tracks.size(), "dirty fits");
                FakeSource source(tracks, keyed);
                result = detectSpan(source, spec, *applied.shifted, *applied.dirty, nullptr, chunk);
                CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                CHECK(source.preparedTracks <= spanReadBound(*applied.shifted, *applied.dirty), "within spanReadBound");
                CHECK(source.lengthCalls <= list.tracks.size(), "each length once at most");
                if (source.lengthCalls < list.tracks.size()) tally.readLess++;
                if (source.lengthCalls * 2 < list.tracks.size()) tally.readFewerTracksThanHalf++;
            } else {
                CHECK(list.tracks.empty() || delta.edits.empty(), "only an empty list has nothing to read, or no edits");
            }
            CHECK(result != nullptr, "not cancelled");
            if (result) {
                checkShape(*result, list.tracks.size());
                checkSameLayout(*result, *whole, "the same as detecting it all");
            }
        }
    }
    g_context = saved;
}

// The list a TrackPatch makes (E1): what it keeps from before, and what it takes from now, at its place in it. -1 for a
// place now doesn't have.
std::vector<int> patchedIds(const TrackPatch &patch, const std::vector<int> &before, const std::vector<int> &now) {
    std::vector<int> ids;
    for (const TrackPatch::Run &run : patch.runs) {
        for (size_t i = 0; i < run.count; i++) {
            if (run.kept) {
                ids.push_back(run.from + i < before.size() ? before[run.from + i] : -1);
            } else {
                ids.push_back(ids.size() < now.size() ? now[ids.size()] : -1);
            }
        }
    }
    return ids;
}

// That a patch's runs are as TrackPatch says: none empty, none that could be one with the one before it.
void checkRunsImpl(const TrackPatch &patch, const char *file, int line) {
    size_t total = 0;
    for (size_t i = 0; i < patch.runs.size(); i++) {
        const TrackPatch::Run &run = patch.runs[i];
        total += run.count;
        if (run.count == 0) FAIL_AT(file, line, "an empty run");
        if (i > 0 && patch.runs[i - 1].kept == run.kept &&
            (!run.kept || patch.runs[i - 1].from + patch.runs[i - 1].count == run.from)) {
            FAIL_AT(file, line, "two runs that could be one");
        }
    }
    if (total != patch.newCount) FAIL_AT(file, line, "runs of %zu tracks for a list of %zu", total, patch.newCount);
    g_checks++;
}
#define checkRuns(patch) checkRunsImpl((patch), __FILE__, __LINE__)

// That what patchCheckPlaces gives is what it says: kept tracks only, each where the patch has it, in order, each once,
// and no more than its bound.
void checkPlacesImpl(const TrackPatch &patch, const std::vector<PatchCheck> &checks, const std::vector<int> &before,
                     const std::vector<int> &after, const char *file, int line) {
    g_checks++;
    const std::vector<int> made = patchedIds(patch, before, std::vector<int>(patch.newCount, -1));
    if (checks.size() > 2 * kPatchCheckNeighbours * kPatchCheckEdges + kPatchCheckSpread) {
        FAIL_AT(file, line, "%zu places, past the bound", checks.size());
    }
    for (size_t i = 0; i < checks.size(); i++) {
        const PatchCheck &c = checks[i];
        if (i > 0 && checks[i - 1].now >= c.now) FAIL_AT(file, line, "places out of order or twice at %zu", c.now);
        if (c.now >= patch.newCount || c.before >= patch.oldCount) {
            FAIL_AT(file, line, "a place past a list's end: %zu from %zu", c.now, c.before);
        } else if (made[c.now] == -1 || made[c.now] != before[c.before]) {
            FAIL_AT(file, line, "place %zu isn't the kept track %zu", c.now, c.before);
        } else if (after[c.now] != before[c.before]) {
            FAIL_AT(file, line, "place %zu: the list after has another track", c.now);
        }
    }
}
#define checkPlaces(patch, checks, before, after) checkPlacesImpl((patch), (checks), (before), (after), __FILE__, __LINE__)

// Whether patchCheckPlaces looks at this place in the list after.
bool looksAt(const std::vector<PatchCheck> &checks, size_t now) {
    return std::any_of(checks.begin(), checks.end(), [now](const PatchCheck &c) { return c.now == now; });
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

GroupLayoutPtr windowOf(const Tracks &tracks, const GroupSpec &spec, size_t target, size_t before, size_t after) {
    FakeSource source(tracks);
    return detectWindow(source, spec, target, before, after);
}

// The window rule, written out on its own, to check reaches() and applyDelta by.
bool reachesByHand(const IndexRange &dirty, size_t begin, size_t end) {
    if (begin >= end) return true;
    for (size_t i = dirty.begin == 0 ? 0 : dirty.begin - 1; i < dirty.end + 1; i++) {
        if (i >= begin && i < end) return true;
    }
    return false;
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            struct Row {
                const char *what;
                std::vector<PlaylistEdit> notes;
                std::vector<PlaylistEdit> edits;
            };
            const std::vector<Row> rows = {
                {"modifies merge", {mod({{2, 3}}, 10), mod({{5, 6}}, 10)}, {mod({{2, 3}, {5, 6}}, 10)}},
                {"modifies that touch", {mod({{2, 3}}, 10), mod({{3, 5}}, 10)}, {mod({{2, 5}}, 10)}},
                {"modifies that overlap", {mod({{2, 5}}, 10), mod({{4, 7}}, 10)}, {mod({{2, 7}}, 10)}},
                {"modifies of one track, ten times",
                 std::vector<PlaylistEdit>(10, mod({{4, 5}}, 10)),
                 {mod({{4, 5}}, 10)}},
                {"a modify's ranges out of order", {mod({{5, 6}, {2, 3}}, 10)}, {mod({{2, 3}, {5, 6}}, 10)}},
                {"a modify's empty range is nothing", {mod({{3, 3}, {5, 6}}, 10)}, {mod({{5, 6}}, 10)}},
                {"reorders take their whole span", {ord(10, 12, 100), ord(20, 22, 100)}, {ord(10, 22, 100)}},
                {"an insert inside the last", {ins(3, 2, 10), ins(4, 1, 12)}, {ins(3, 3, 10)}},
                {"an insert right after the last", {ins(3, 2, 10), ins(5, 1, 12)}, {ins(3, 3, 10)}},
                {"an insert right before the last", {ins(3, 2, 10), ins(3, 1, 12)}, {ins(3, 3, 10)}},
                {"adding to the end, a track at a time",
                 {ins(10, 1, 10), ins(11, 1, 11), ins(12, 1, 12)},
                 {ins(10, 3, 10)}},
                {"an insert a track past the last", {ins(3, 2, 10), ins(6, 1, 12)}, {ins(3, 2, 10), ins(6, 1, 12)}},
                {"an insert a track before the last", {ins(3, 2, 10), ins(2, 1, 12)}, {ins(3, 2, 10), ins(2, 1, 12)}},
                {"removals from the front, one at a time", {rem({{0, 1}}, 10), rem({{0, 1}}, 9)}, {rem({{0, 2}}, 10)}},
                {"removals going down", {rem({{5, 6}}, 10), rem({{4, 5}}, 9)}, {rem({{4, 6}}, 10)}},
                {"removals going up", {rem({{4, 5}}, 10), rem({{4, 5}}, 9)}, {rem({{4, 6}}, 10)}},
                {"a removal over the place of an earlier one", {rem({{2, 4}}, 10), rem({{1, 3}}, 8)}, {rem({{1, 5}}, 10)}},
                {"removals apart, in the positions the first left", {rem({{2, 3}}, 10), rem({{7, 8}}, 9)},
                 {rem({{2, 3}, {8, 9}}, 10)}},
                {"removals in several places, twice", {rem({{1, 2}, {4, 5}}, 10), rem({{0, 1}, {3, 4}}, 8)},
                 {rem({{0, 2}, {4, 6}}, 10)}},
                {"a removal's ranges out of order", {rem({{5, 6}, {2, 3}}, 10)}, {rem({{2, 3}, {5, 6}}, 10)}},
                {"a removal's ranges that touch", {rem({{2, 3}, {3, 4}}, 10)}, {rem({{2, 4}}, 10)}},
                {"other kinds stay apart", {mod({{1, 2}}, 10), ins(0, 1, 10), mod({{1, 2}}, 11)},
                 {mod({{1, 2}}, 10), ins(0, 1, 10), mod({{1, 2}}, 11)}},
                {"an insert and a removal stay apart", {ins(3, 2, 10), rem({{3, 5}}, 12)}, {ins(3, 2, 10), rem({{3, 5}}, 12)}},
                {"a removal and an insert stay apart", {rem({{3, 5}}, 10), ins(3, 2, 8)}, {rem({{3, 5}}, 10), ins(3, 2, 8)}},
                {"filling a list that was empty", {ins(0, 5, 0)}, {ins(0, 5, 0)}},
                {"emptying one, with nothing after", {rem({{0, 10}}, 10)}, {rem({{0, 10}}, 10)}},
            };
            for (const Row &row : rows) {
                g_context = std::string("reducer: ") + row.what;
                PlaylistChangeAccumulator changes;
                for (const PlaylistEdit &note : row.notes) feed(changes, kList, note);
                CHECK(changes.hasPending(), "pending");
                const PlaylistDelta delta = changes.take();
                CHECK(!changes.hasPending(), "taken");
                CHECK(!delta.replaceAll, "still edits");
                CHECK(delta.ref == kList, "its list");
                CHECK_EQ(delta.newCount, row.notes.back().newCount, "the count after");
                const std::string got = describe(delta.edits);
                const std::string want = describe(row.edits);
                if (got != want) FAIL_AT(__FILE__, __LINE__, "got %s, expected %s", got.c_str(), want.c_str());
                g_checks++;
            }
        }

        {
            g_context = "notes that change nothing";
            PlaylistChangeAccumulator changes;
            CHECK(!changes.hasPending(), "nothing yet");
            changes.noteInserted(kList, 3, 0, 10);
            changes.noteRemoved(kList, {}, 10, 10);
            changes.noteRemoved(kList, {{3, 3}}, 10, 10);
            changes.noteModified(kList, {}, 10);
            changes.noteModified(kList, {{3, 3}}, 10);
            changes.noteReordered(kList, 5, 5, 10);
            changes.noteReordered(kList, 6, 5, 10);
            CHECK(!changes.hasPending(), "aren't pending");
            const PlaylistDelta none = changes.take();
            CHECK(none.edits.empty() && !none.replaceAll, "taking nothing gives an empty delta");

            changes.noteModified(kList, {{1, 2}}, 10);
            changes.noteModified(kList, {}, 10);
            const PlaylistDelta one = changes.take();
            CHECK_EQ(one.edits.size(), 1, "and among others they leave no mark");
        }

        {
            // A header sort's mark goes by this (p9-design P9-D14, N14): an add, a remove, a reorder or a replace, never a
            // modify of the tracks' tags, and whatever the edits came to.
            struct Row {
                const char *what;
                std::function<void(PlaylistChangeAccumulator &)> notes;
                bool moves;
            };
            const std::vector<Row> rows = {
                {"a modify", [](auto &c) { c.noteModified(kList, {{1, 2}}, 10); }, false},
                {"modifies scattered past kMaxDeltaEdits' merging",
                 [](auto &c) {
                     for (size_t i = 0; i < 40; i += 2) c.noteModified(kList, {{i, i + 1}}, 100);
                 },
                 false},
                {"a modify that makes no sense (replaceAll)", [](auto &c) { c.noteModified(kList, {{9, 11}}, 10); }, false},
                {"a replace", [](auto &c) { c.noteModified(kList, {{1, 2}}, 10, false, true); }, true},
                {"an insert", [](auto &c) { c.noteInserted(kList, 3, 1, 10); }, true},
                {"a remove", [](auto &c) { c.noteRemoved(kList, {{3, 4}}, 10, 9); }, true},
                {"a narrow reorder", [](auto &c) { c.noteReordered(kList, 3, 5, 100); }, true},
                {"a wide reorder (replaceAll)", [](auto &c) { c.noteReordered(kList, 0, 100, 100); }, true},
                {"a modify, then a reorder", [](auto &c) {
                     c.noteModified(kList, {{1, 2}}, 10);
                     c.noteReordered(kList, 0, 10, 10);
                 },
                 true},
                {"a reorder that moves nothing is no note", [](auto &c) { c.noteReordered(kList, 5, 5, 10); }, false},
                {"an insert of nothing is no note", [](auto &c) { c.noteInserted(kList, 3, 0, 10); }, false},
            };
            for (const Row &row : rows) {
                g_context = std::string("movesTracks: ") + row.what;
                PlaylistChangeAccumulator changes;
                row.notes(changes);
                const PlaylistDelta delta = changes.take();
                CHECK(delta.movesTracks == row.moves, row.moves ? "moves tracks" : "doesn't");
            }

            g_context = "movesTracks: per playlist";
            PlaylistChangeAccumulator changes;
            changes.noteModified(kList, {{1, 2}}, 10);
            changes.noteInserted(kOtherList, 0, 1, 20);
            const PlaylistDelta first = changes.take();
            const PlaylistDelta second = changes.take();
            CHECK(!first.movesTracks, "the modified playlist's doesn't");
            CHECK(second.movesTracks, "the other's insert does");
        }

        {
            g_context = "another playlist's notes";
            PlaylistChangeAccumulator changes;
            changes.noteModified(kList, {{1, 2}}, 10);
            changes.noteModified(kOtherList, {{3, 4}}, 20);
            changes.noteInserted(kList, 0, 1, 10);
            PlaylistDelta first = changes.take();
            CHECK(first.ref == kList && first.edits.size() == 1, "the first is what came first");
            CHECK_EQ(first.edits[0].kind, PlaylistEdit::Modify, "its modify");
            CHECK(changes.hasPending(), "two more");
            PlaylistDelta second = changes.take();
            CHECK(second.ref == kOtherList && second.newCount == 20, "the other playlist's, with its own count");
            CHECK(changes.hasPending(), "one more");
            PlaylistDelta third = changes.take();
            CHECK(third.ref == kList && third.newCount == 11, "and back, as its own delta");
            CHECK_EQ(third.edits[0].kind, PlaylistEdit::Insert, "its insert");
            CHECK(!changes.hasPending(), "that's all");
        }

        {
            g_context = "replaceAll: over 32 edits";
            CHECK_EQ(kMaxDeltaEdits, 32, "the limit the design set");
            PlaylistChangeAccumulator changes;
            size_t count = 100;
            for (size_t i = 1; i <= 32; i++) {
                // Other kinds in turn, so nothing merges.
                if (i % 2 == 1) {
                    changes.noteModified(kList, {{1, 2}}, count);
                } else {
                    changes.noteInserted(kList, 0, 1, count);
                    count++;
                }
            }
            changes.noteModified(kList, {{1, 2}}, count);
            const PlaylistDelta over = changes.take();
            CHECK(over.replaceAll, "33 is over");
            CHECK(over.edits.empty(), "and the edits are gone");
            CHECK_EQ(over.newCount, count, "with the count kept");

            for (size_t i = 1; i <= 32; i++) {
                if (i % 2 == 1) changes.noteModified(kList, {{1, 2}}, 100);
                else changes.noteRemoved(kList, {{0, 1}}, 100, 99), changes.noteInserted(kList, 0, 1, 99);
            }
            CHECK(changes.take().replaceAll, "whichever edits they are");

            for (size_t i = 1; i <= 32; i++) {
                if (i % 2 == 1) changes.noteModified(kList, {{1, 2}}, 100);
                else changes.noteReordered(kList, 1, 2, 100);
            }
            const PlaylistDelta exactly = changes.take();
            CHECK(!exactly.replaceAll, "32 isn't");
            CHECK_EQ(exactly.edits.size(), 32, "all there");

            for (size_t i = 0; i < 1000; i++) changes.noteModified(kList, {{i, i + 1}}, 2000);
            const PlaylistDelta merged = changes.take();
            CHECK(!merged.replaceAll, "a burst of one kind merges, so it isn't over");
            CHECK_EQ(merged.edits.size(), 1, "one edit");
        }

        {
            g_context = "replaceAll: a reorder over a quarter of the list";
            struct Row {
                size_t first, last, count;
                bool over;
            };
            const std::vector<Row> rows = {
                {0, 25, 100, false},  {0, 26, 100, true},   {74, 100, 100, true}, {75, 100, 100, false},
                {3, 5, 10, false},    {3, 6, 10, true},     {0, 2, 11, false},    {0, 3, 11, true},
                {0, 3, 12, false},    {0, 4, 12, true},     {0, 1, 3, true},      {0, 2, 8, false},
                {0, 3, 8, true},      {0, 12500, 50000, false}, {0, 12501, 50000, true},
            };
            for (const Row &row : rows) {
                g_context = "replaceAll: a reorder of " + std::to_string(row.last - row.first) + " in " + std::to_string(row.count);
                PlaylistChangeAccumulator changes;
                changes.noteReordered(kList, row.first, row.last, row.count);
                const PlaylistDelta delta = changes.take();
                CHECK(delta.replaceAll == row.over, "as the row says");
                CHECK_EQ(delta.newCount, row.count, "the count");
            }

            g_context = "replaceAll: reorders over a quarter between them";
            PlaylistChangeAccumulator changes;
            changes.noteReordered(kList, 0, 10, 100);
            changes.noteReordered(kList, 20, 25, 100);
            CHECK(!changes.take().replaceAll, "25 in all");
            changes.noteReordered(kList, 0, 10, 100);
            changes.noteReordered(kList, 20, 26, 100);
            CHECK(changes.take().replaceAll, "26 in all, though neither is wide");
        }

        {
            g_context = "replaceAll: emptied and then added to";
            PlaylistChangeAccumulator changes;
            changes.noteRemoved(kList, {{0, 10}}, 10, 0);
            changes.noteInserted(kList, 0, 5, 0);
            const PlaylistDelta cleared = changes.take();
            CHECK(cleared.replaceAll && cleared.emptied, "clear then add");
            CHECK_EQ(cleared.newCount, 5, "the new count");
            CHECK(cleared.edits.empty(), "no edits");

            changes.noteRemoved(kList, {{0, 10}}, 10, 0);
            const PlaylistDelta justCleared = changes.take();
            CHECK(!justCleared.replaceAll && justCleared.emptied, "clear alone is an edit");

            changes.noteInserted(kList, 0, 5, 0);
            const PlaylistDelta justAdded = changes.take();
            CHECK(!justAdded.replaceAll && !justAdded.emptied, "add to an empty list is too");

            changes.noteInserted(kList, 0, 1, 9);
            changes.noteRemoved(kList, {{0, 2}, {3, 10}}, 10, 1);
            changes.noteRemoved(kList, {{0, 1}}, 1, 0);
            changes.noteInserted(kList, 0, 3, 0);
            const PlaylistDelta inTwo = changes.take();
            CHECK(inTwo.replaceAll && inTwo.emptied && inTwo.newCount == 3, "emptied in two goes, with edits before");
        }

        {
            g_context = "replaceAll: notes that make no sense";
            struct Row {
                const char *what;
                std::function<void(PlaylistChangeAccumulator &)> notes;
                size_t newCount;
            };
            const std::vector<Row> rows = {
                {"an insert past the end", [](auto &c) { c.noteInserted(kList, 11, 1, 10); }, 11},
                {"a removal past the end", [](auto &c) { c.noteRemoved(kList, {{8, 11}}, 10, 7); }, 7},
                {"a removal that's backwards", [](auto &c) { c.noteRemoved(kList, {{5, 4}}, 10, 9); }, 9},
                {"a removal that doesn't add up", [](auto &c) { c.noteRemoved(kList, {{0, 2}}, 10, 9); }, 9},
                {"a removal that says nothing and a smaller count", [](auto &c) { c.noteRemoved(kList, {}, 10, 9); }, 9},
                {"a modify past the end", [](auto &c) { c.noteModified(kList, {{9, 11}}, 10); }, 10},
                {"a modify that's backwards", [](auto &c) { c.noteModified(kList, {{5, 4}}, 10); }, 10},
                {"a reorder past the end", [](auto &c) { c.noteReordered(kList, 0, 11, 100), c.noteReordered(kList, 99, 101, 100); }, 100},
                {"counts that don't follow on",
                 [](auto &c) {
                     c.noteInserted(kList, 0, 1, 10);
                     c.noteModified(kList, {{0, 1}}, 20);
                 },
                 20},
            };
            for (const Row &row : rows) {
                g_context = std::string("replaceAll: ") + row.what;
                PlaylistChangeAccumulator changes;
                row.notes(changes);
                const PlaylistDelta delta = changes.take();
                CHECK(delta.replaceAll, "starts over");
                CHECK_EQ(delta.newCount, row.newCount, "with the count it was told");
            }

            g_context = "replaceAll: once over, it stays over";
            PlaylistChangeAccumulator changes;
            changes.noteInserted(kList, 11, 1, 10);
            changes.noteModified(kList, {{0, 1}}, 11);
            changes.noteInserted(kList, 0, 4, 11);
            changes.noteRemoved(kList, {{0, 5}}, 15, 10);
            PlaylistDelta delta = changes.take();
            CHECK(delta.replaceAll && delta.edits.empty(), "over, with no edits");
            CHECK_EQ(delta.newCount, 10, "following the count");
            changes.noteModified(kList, {{0, 1}}, 10);
            delta = changes.take();
            CHECK(!delta.replaceAll && delta.edits.size() == 1, "until it's taken");
        }

        {
            struct Row {
                const char *what;
                std::vector<PlaylistEdit> notes;
                std::vector<std::pair<size_t, size_t>> moves;
            };
            const std::vector<Row> rows = {
                {"an insert moves what's at or after it", {ins(3, 2, 10)}, {{0, 0}, {2, 2}, {3, 5}, {9, 11}}},
                {"an insert at the top", {ins(0, 2, 10)}, {{0, 2}, {9, 11}}},
                {"an insert at the end moves nothing", {ins(10, 2, 10)}, {{0, 0}, {9, 9}}},
                {"a removal: next survivor", {rem({{3, 5}}, 10)}, {{2, 2}, {3, 3}, {4, 3}, {5, 3}, {9, 7}}},
                {"a removal at the top", {rem({{0, 3}}, 10)}, {{0, 0}, {2, 0}, {3, 0}, {5, 2}}},
                {"a removal at the end: nothing follows, so the last track", {rem({{8, 10}}, 10)}, {{7, 7}, {8, 7}, {9, 7}}},
                {"a removal of everything", {rem({{0, 10}}, 10)}, {{0, 0}, {5, 0}, {9, 0}}},
                {"a removal in two places", {rem({{2, 3}, {5, 6}}, 10)}, {{1, 1}, {2, 2}, {3, 2}, {4, 3}, {5, 4}, {6, 4}, {9, 7}}},
                {"a modify moves nothing", {mod({{2, 5}}, 10)}, {{0, 0}, {3, 3}, {9, 9}}},
                {"a reorder keeps the index", {ord(2, 4, 10)}, {{2, 2}, {3, 3}, {9, 9}}},
                {"in turn: insert, then removal", {ins(0, 2, 10), rem({{5, 6}}, 12)}, {{0, 2}, {2, 4}, {3, 5}, {4, 5}, {9, 10}}},
                {"in turn: a survivor, then that goes too", {rem({{3, 4}}, 10), mod({{1, 2}}, 9), rem({{3, 4}}, 9)},
                 {{2, 2}, {3, 3}, {4, 3}, {5, 3}, {6, 4}}},
                {"in turn: the track an insert landed in front of", {rem({{3, 4}}, 10), ins(3, 2, 9)}, {{2, 2}, {3, 5}, {4, 5}, {5, 6}}},
            };
            for (const Row &row : rows) {
                g_context = std::string("translateIndex: ") + row.what;
                const PlaylistDelta reduced = accumulated(row.notes);
                const PlaylistDelta raw = unmerged(row.notes);
                for (const auto &[from, to] : row.moves) {
                    CHECK_EQ(reduced.translateIndex(from), to, "reduced");
                    CHECK_EQ(raw.translateIndex(from), to, "one edit at a time");
                }
            }

            g_context = "translateIndex: nothing happened";
            CHECK_EQ(PlaylistDelta().translateIndex(7), 7, "the same");

            g_context = "translateIndex: replaceAll";
            PlaylistChangeAccumulator changes;
            changes.noteReordered(kList, 0, 90, 100);
            PlaylistDelta delta = changes.take();
            CHECK_EQ(delta.translateIndex(50), 50, "a sort keeps the index");
            CHECK_EQ(delta.translateIndex(99), 99, "up to the last");
            changes.noteReordered(kList, 0, 90, 100);
            changes.noteRemoved(kList, {{50, 100}}, 100, 50);
            delta = changes.take();
            CHECK_EQ(delta.translateIndex(60), 49, "as far as the list still reaches");
            changes.noteRemoved(kList, {{0, 100}}, 100, 0);
            changes.noteInserted(kList, 0, 100, 0);
            delta = changes.take();
            CHECK_EQ(delta.translateIndex(60), 0, "emptied and refilled goes to the top");
        }

        const GroupSpec plain = specOf(false, true);
        const GroupSpec discs = specOf(true, true);
        const GroupSpec discsNoFirst = specOf(true, false);

        {
            // Each row was worked out by hand, then has the whole of detection to agree with.
            struct Row {
                const char *what;
                const char *before;
                std::vector<PlaylistEdit> notes;
                const char *after;
                NSArray *starts;
                NSArray *headers;
                std::optional<IndexRange> dirty;
            };
            const char *const threeGroups = "AAABBBBCCC";
            const std::vector<Row> rows = {
                {"an insert inside a group", threeGroups, {ins(5, 2, 10)}, "AAABBXXBBCCC", @[@0, @3, @9], @[@"A", @"B", @"C"], IndexRange{5, 7}},
                {"an insert on a group's start", threeGroups, {ins(3, 2, 10)}, "AAAXXBBBBCCC", @[@0, @5, @9], @[@"A", @"B", @"C"], IndexRange{3, 5}},
                {"an insert at the top keeps a start at 0", threeGroups, {ins(0, 2, 10)}, "XXAAABBBBCCC", @[@0, @5, @9], @[@"A", @"B", @"C"], IndexRange{0, 2}},
                {"an insert at the end", threeGroups, {ins(10, 2, 10)}, "AAABBBBCCCXX", @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{10, 12}},
                {"a removal inside a group", threeGroups, {rem({{4, 5}}, 10)}, "AAABBBCCC", @[@0, @3, @6], @[@"A", @"B", @"C"], IndexRange{4, 5}},
                {"a group's first track removed", threeGroups, {rem({{3, 4}}, 10)}, "AAABBBCCC", @[@0, @3, @6], @[@"A", @"B", @"C"], IndexRange{3, 4}},
                {"a whole group removed", threeGroups, {rem({{3, 7}}, 10)}, "AAACCC", @[@0, @3], @[@"A", @"C"], IndexRange{3, 4}},
                {"a removal over a whole group and parts of two", threeGroups, {rem({{2, 8}}, 10)}, "AACC", @[@0, @2], @[@"A", @"C"], IndexRange{2, 3}},
                {"the last group removed", threeGroups, {rem({{7, 10}}, 10)}, "AAABBBB", @[@0, @3], @[@"A", @"B"], IndexRange{7, 7}},
                {"the last group's tail removed", threeGroups, {rem({{9, 10}}, 10)}, "AAABBBBCC", @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{9, 9}},
                {"the first group removed", threeGroups, {rem({{0, 3}}, 10)}, "BBBBCCC", @[@0, @4], @[@"B", @"C"], IndexRange{0, 1}},
                {"everything removed", threeGroups, {rem({{0, 10}}, 10)}, "", @[], @[], std::nullopt},
                {"removals in two places", threeGroups, {rem({{1, 2}, {8, 9}}, 10)}, "AABBBBCC", @[@0, @2, @6], @[@"A", @"B", @"C"], IndexRange{1, 8}},
                {"a removal brings two of one header together", "AABBAA", {rem({{2, 4}}, 6)}, "AAAA", @[@0, @2], @[@"A", @"A"], IndexRange{2, 3}},
                {"a modify", threeGroups, {mod({{4, 5}}, 10)}, "AAABXBBCCC", @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{4, 5}},
                {"modifies far apart make one wide span", threeGroups, {mod({{1, 2}, {8, 9}}, 10)}, "AXABBBBCXC", @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{1, 9}},
                {"a reorder", threeGroups, {ord(2, 4, 10)}, "AABABBBCCC", @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{2, 4}},
                {"an insert, then a removal above it", threeGroups, {ins(5, 2, 10), rem({{0, 1}}, 12)}, "AABBXXBBCCC", @[@0, @2, @8], @[@"A", @"B", @"C"], IndexRange{0, 6}},
                {"a removal, then an insert in its place", threeGroups, {rem({{4, 5}}, 10), ins(4, 2, 9)}, "AAABXXBBCCC", @[@0, @3, @8], @[@"A", @"B", @"C"], IndexRange{4, 7}},
                {"an insert, then its tracks removed", threeGroups, {ins(5, 2, 10), rem({{5, 7}}, 12)}, threeGroups, @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{5, 6}},
                {"a removal at the end, then an insert there", threeGroups, {rem({{9, 10}}, 10), ins(9, 2, 9)}, "AAABBBBCCXX", @[@0, @3, @7], @[@"A", @"B", @"C"], IndexRange{9, 11}},
                {"a modify, then a removal over it", threeGroups, {mod({{4, 5}}, 10), rem({{3, 6}}, 10)}, "AAABCCC", @[@0, @3, @4], @[@"A", @"B", @"C"], IndexRange{3, 4}},
            };
            for (const Row &row : rows) {
                for (const bool reduce : {true, false}) {
                    g_context = std::string("shift: ") + row.what + (reduce ? "" : ", one edit at a time");
                    GroupLayoutPtr old = detected(lettered(row.before), plain);
                    const PlaylistDelta delta = reduce ? accumulated(row.notes) : unmerged(row.notes);
                    const AppliedDelta applied = applyDelta(*old, delta);
                    CHECK(applied.shifted != nullptr, "shifted");
                    if (!applied.shifted) continue;

                    const Tracks after = lettered(row.after);
                    checkShape(*applied.shifted, after.size());
                    checkArray(applied.shifted->groupStarts, row.starts, "starts");
                    checkArray(applied.shifted->groupHeaders, row.headers, "headers");
                    CHECK(applied.dirty.has_value() == row.dirty.has_value(), "dirty, or not");
                    if (applied.dirty && row.dirty) {
                        CHECK_EQ(applied.dirty->begin, row.dirty->begin, "dirty from");
                        CHECK_EQ(applied.dirty->end, row.dirty->end, "dirty to");
                    }

                    GroupLayoutPtr result = applied.shifted;
                    if (applied.dirty) {
                        FakeSource source(after);
                        result = detectSpan(source, plain, *applied.shifted, *applied.dirty, nullptr);
                        CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                    }
                    checkSameLayout(*result, *detected(after, plain), "the same as detecting it all");
                }
            }
        }

        {
            // Subgroups at 0 (1), 2 (2), 4 (1) and 5 (2).
            const char *const before = "AAAABB";
            const char *const beforeDiscs = "112212";
            struct Row {
                const char *what;
                std::vector<PlaylistEdit> notes;
                const char *after;
                const char *afterDiscs;
                NSArray *starts;
                NSArray *headers;
            };
            const std::vector<Row> rows = {
                {"subgroups move up with an insert", {ins(3, 2, 6)}, "AAAXXABB", "11211212", @[@0, @2, @6, @7], @[@"1", @"2", @"1", @"2"]},
                {"an insert at the top moves the first too", {ins(0, 2, 6)}, "XXAAAABB", "11112212", @[@2, @4, @6, @7], @[@"1", @"2", @"1", @"2"]},
                {"a disc's first track removed: dropped until scanned", {rem({{2, 3}}, 6)}, "AAABB", "11212", @[@0, @3, @4], @[@"1", @"1", @"2"]},
                {"a track after a disc's first removed", {rem({{3, 4}}, 6)}, "AAABB", "11212", @[@0, @2, @3, @4], @[@"1", @"2", @"1", @"2"]},
                {"the last group removed", {rem({{4, 6}}, 6)}, "AAAA", "1122", @[@0, @2], @[@"1", @"2"]},
                {"a whole group removed, with what it had", {rem({{0, 4}}, 6)}, "BB", "12", @[@0, @1], @[@"1", @"2"]},
            };
            for (const Row &row : rows) {
                g_context = std::string("shift: ") + row.what;
                GroupLayoutPtr old = detected(lettered(before, beforeDiscs), discs);
                const AppliedDelta applied = applyDelta(*old, accumulated(row.notes));
                CHECK(applied.shifted != nullptr, "shifted");
                if (!applied.shifted) continue;
                const Tracks after = lettered(row.after, row.afterDiscs);
                checkShape(*applied.shifted, after.size());
                checkArray(applied.shifted->subgroupStarts, row.starts, "subgroup starts");
                checkArray(applied.shifted->subgroupHeaders, row.headers, "subgroup headers");
                FakeSource source(after);
                GroupLayoutPtr result = detectSpan(source, discs, *applied.shifted, *applied.dirty, nullptr);
                checkSameLayout(*result, *detected(after, discs), "the same as detecting it all");
            }
        }

        {
            g_context = "what applyDelta leaves alone";
            GroupLayoutPtr old = detected(lettered("AAABBBBCCC"), plain);

            PlaylistDelta nothing;
            AppliedDelta applied = applyDelta(*old, nothing);
            CHECK(applied.shifted != nullptr && equalRaw(*applied.shifted, *old), "no edits, the same layout");
            CHECK(!applied.dirty.has_value(), "and nothing to read");

            GroupLayout withFingerprint = *old;
            withFingerprint.fingerprint = 0x1234;
            applied = applyDelta(withFingerprint, accumulated({mod({{4, 5}}, 10)}));
            CHECK(applied.shifted->groupStarts == withFingerprint.groupStarts, "a modify moves no start, so it copies none");
            CHECK(applied.shifted->groupHeaders == withFingerprint.groupHeaders, "or header");
            CHECK(applied.shifted->groupDurations == withFingerprint.groupDurations, "or duration");
            CHECK(applied.shifted->fingerprint == 0, "the fingerprint is for whoever holds the list");
            CHECK(applied.shifted->specKey == withFingerprint.specKey, "the spec stays");

            applied = applyDelta(withFingerprint, accumulated({ord(2, 4, 10)}));
            CHECK(applied.shifted->groupStarts == withFingerprint.groupStarts, "nor does a reorder");
        }

        {
            g_context = "layouts applyDelta won't shift";
            const Tracks tracks = lettered("AAABBBBCCC");
            GroupLayoutPtr full = detected(tracks, plain);
            const PlaylistDelta edit = accumulated({mod({{4, 5}}, 10)});

            PlaylistChangeAccumulator changes;
            changes.noteReordered(kList, 0, 8, 10);
            CHECK(applyDelta(*full, changes.take()).shifted == nullptr, "replaceAll");

            FakeSource windowSource(tracks);
            GroupLayoutPtr window = detectWindow(windowSource, plain, 5, 0, 0);
            CHECK(applyDelta(*window, edit).shifted == nullptr, "a window");
            CHECK(!applyDelta(*window, edit).dirty.has_value(), "with nothing dirty");

            GroupLayout prefix = *full;
            prefix.detectedEnd = 7;
            CHECK(applyDelta(prefix, edit).shifted == nullptr, "a sync prefix");

            CHECK(applyDelta(*full, accumulated({mod({{4, 5}}, 20)})).shifted == nullptr, "a delta for another count");
            CHECK(applyDelta(*full, unmerged({mod({{4, 5}}, 10), mod({{4, 5}}, 11)})).shifted == nullptr,
                  "edits that don't follow on");

            GroupLayout notParallel = *full;
            notParallel.groupHeaders = @[@"A"];
            CHECK(applyDelta(notParallel, edit).shifted == nullptr, "arrays that aren't parallel");
        }

        {
            g_context = "a flat layout";
            GroupLayout flat = flatLayout(10);
            AppliedDelta applied = applyDelta(flat, accumulated({ins(3, 2, 10)}));
            CHECK(applied.shifted != nullptr && equalRaw(*applied.shifted, flatLayout(12)), "stays flat");
            CHECK(applied.dirty && applied.dirty->begin == 0 && applied.dirty->end == 12, "with everything to read");

            const Tracks tracks = lettered("AAABBCCCCDDD");
            FakeSource source(tracks);
            GroupLayoutPtr found = detectSpan(source, plain, *applied.shifted, *applied.dirty, nullptr);
            checkSameLayout(*found, *detected(tracks, plain), "if a spec groups it, that's all of it");

            applied = applyDelta(flatLayout(0), accumulated({ins(0, 5, 0)}));
            CHECK(applied.shifted != nullptr && equalRaw(*applied.shifted, flatLayout(5)), "an empty list with tracks added");
            CHECK(applied.dirty && applied.dirty->begin == 0 && applied.dirty->end == 5, "all of them to read");

            applied = applyDelta(flatLayout(10), accumulated({rem({{0, 10}}, 10)}));
            CHECK(applied.shifted != nullptr && equalRaw(*applied.shifted, flatLayout(0)), "a flat list emptied");
            CHECK(!applied.dirty.has_value(), "nothing to read");

            GroupSpec ungrouped = plain;
            ungrouped.headerPattern.clear();
            applied = applyDelta(flat, accumulated({mod({{1, 2}}, 10)}));
            const Tracks ten = lettered("ABCDEFGHIJ");
            FakeSource tenSource(ten);
            found = detectSpan(tenSource, ungrouped, *applied.shifted, *applied.dirty, nullptr);
            CHECK(equalRaw(*found, flatLayout(10)), "an ungrouped list comes back flat");
            CHECK_EQ(tenSource.prepares.size(), 0, "reading nothing");
        }

        {
            struct Row {
                const char *what;
                const char *before;
                PlaylistEdit note;
                const char *after;
                NSArray *starts;
                std::vector<IndexRange> prepares;
            };
            const std::vector<Row> rows = {
                {"a dirty first track joins the group before", "AABBBCC", mod({{2, 3}}, 7), "AAABBCC", @[@0, @3, @5], {{0, 6}}},
                {"a dirty last track joins the group after, so it goes one group on", "AABBCC", mod({{3, 4}}, 6), "AABCCC", @[@0, @2, @3], {{2, 5}, {4, 6}}},
                {"a track in the middle starts a group of its own", "AAAAAABB", mod({{3, 4}}, 8), "AAAXAABB", @[@0, @3, @4, @6], {{0, 7}}},
                {"a dirty first track of the list", "AABB", mod({{0, 1}}, 4), "XABB", @[@0, @1, @2], {{0, 3}}},
                {"a group's first track reads the group before", "AABBCC", mod({{2, 3}}, 6), "AABBCC", @[@0, @2, @4], {{0, 5}}},
                {"a track inside a group reads that group", "AABBBBCC", mod({{3, 4}}, 8), "AABBBBCC", @[@0, @2, @6], {{2, 7}}},
                {"stops on the start a dirty span ends at", "AABBCCDD", mod({{2, 4}}, 8), "AAXXCCDD", @[@0, @2, @4, @6], {{0, 5}}},
                {"goes on to the end if no start follows", "AABBCC", mod({{4, 5}}, 6), "AABBXC", @[@0, @2, @4, @5], {{2, 6}}},
                {"a whole group's tracks take the next group's header, so that start isn't one",
                 "AABBCCDD", mod({{2, 4}}, 8), "AACCCCDD", @[@0, @2, @6], {{0, 5}, {4, 7}}},
                {"a removal reads on past its first survivor", "AAABBCC", rem({{2, 3}}, 7), "AABBCC", @[@0, @2, @4], {{0, 5}}},
                {"an insert stops on the start right after it", "AABB", ins(2, 1, 4), "AAXBB", @[@0, @2, @3], {{0, 4}}},
                {"an insert with its neighbour's header goes on", "AABBCC", ins(2, 1, 6), "AABBBCC", @[@0, @2, @5], {{0, 4}, {3, 6}}},
            };
            for (const Row &row : rows) {
                g_context = std::string("scan and resync: ") + row.what;
                GroupLayoutPtr old = detected(lettered(row.before), plain);
                const AppliedDelta applied = applyDelta(*old, accumulated({row.note}));
                const Tracks after = lettered(row.after);
                FakeSource source(after);
                GroupLayoutPtr result = detectSpan(source, plain, *applied.shifted, *applied.dirty, nullptr);
                checkArray(result->groupStarts, row.starts, "starts");
                checkSameLayout(*result, *detected(after, plain), "the same as detecting it all");
                CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                CHECK_EQ(source.prepares.size(), row.prepares.size(), "prepares");
                for (size_t i = 0; i < std::min(source.prepares.size(), row.prepares.size()); i++) {
                    CHECK_EQ(source.prepares[i].begin, row.prepares[i].begin, "a prepare's begin");
                    CHECK_EQ(source.prepares[i].end, row.prepares[i].end, "a prepare's end");
                }
            }
        }

        {
            // If they weren't kept, these made-up values wouldn't be there to find.
            g_context = "only what's scanned is recomputed";
            const Tracks tracks = lettered("AABBCCDD", "11223344");
            GroupLayout shifted = *detected(tracks, discs);
            shifted.groupDurations = @[@1, @2, @3, @4];
            shifted.subgroupHeaders = @[@"a", @"b", @"c", @"d"];
            FakeSource source(tracks);
            GroupLayoutPtr result = detectSpan(source, discs, shifted, IndexRange{3, 4}, nullptr);
            checkArray(result->groupDurations, @[@1, @20, @3, @4], "a duration of its group alone");
            checkArray(result->subgroupHeaders, @[@"a", @"2", @"c", @"d"], "a subgroup of its group alone");
            CHECK_EQ(source.lengthCalls, 2, "two lengths read");
            CHECK_EQ(source.subgroupCalls, 2, "two subgroups read");
            CHECK(result->fingerprint == 0, "no fingerprint");
            CHECK(result->isFull(), "a full layout");
            CHECK(result->specKey == discs.key(), "and its spec");
        }

        {
            g_context = "a dirty range that doesn't fit";
            const Tracks tracks = lettered("AABBCC");
            GroupLayoutPtr shifted = detected(tracks, plain);
            FakeSource past(tracks);
            checkSameLayout(*detectSpan(past, plain, *shifted, IndexRange{100, 200}, nullptr), *shifted, "past the end");
            CHECK_EQ(past.lengthCalls, 2, "reads the last group");
            FakeSource backwards(tracks);
            checkSameLayout(*detectSpan(backwards, plain, *shifted, IndexRange{3, 1}, nullptr), *shifted, "backwards");
            CHECK_EQ(backwards.outside, 0, "reads stay in the range prepared last");
            FakeSource empty(tracks);
            checkSameLayout(*detectSpan(empty, plain, *shifted, IndexRange{0, 0}, nullptr), *shifted, "empty, at the top");
            CHECK_EQ(empty.lengthCalls, 2, "reads the first group");
        }

        {
            g_context = "a layout detectSpan can't build on";
            const Tracks tracks = lettered("AAABBCC");
            GroupLayoutPtr whole = detected(tracks, plain);
            const auto readsAll = [&](const GroupLayout &shifted, const char *what) {
                FakeSource source(tracks);
                GroupLayoutPtr result = detectSpan(source, plain, shifted, IndexRange{0, 1}, nullptr);
                CHECK(result != nullptr, what);
                if (result) checkSameLayout(*result, *whole, what);
                CHECK_EQ(source.lengthCalls, tracks.size(), what);
            };

            FakeSource windowSource(tracks);
            readsAll(*detectWindow(windowSource, plain, 5, 0, 0), "a window");
            GroupLayout other = *whole;
            other.specKey = discs.key();
            readsAll(other, "another spec");
            GroupLayout noDurations = *whole;
            noDurations.groupDurations = @[];
            readsAll(noDurations, "no durations");
            GroupLayout noHeaders = *whole;
            noHeaders.groupHeaders = @[];
            readsAll(noHeaders, "no headers");
            GroupLayout otherCount = *whole;
            otherCount.itemCount = 8;
            otherCount.detectedEnd = 8;
            readsAll(otherCount, "another count");
            GroupLayout noZero = *whole;
            noZero.groupStarts = @[@1, @3, @5];
            readsAll(noZero, "no start at 0");
            readsAll(flatLayout(7), "no groups");

            const Tracks none;
            FakeSource empty(none);
            CHECK(equalRaw(*detectSpan(empty, plain, *whole, IndexRange{0, 1}, nullptr), flatLayout(0)), "no tracks is flat");
        }

        {
            g_context = "cancellation";
            Tracks tracks(10000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = i < 9000 ? "Long" : "Next";
                tracks[i].length = 1;
            }
            GroupLayoutPtr shifted = detected(tracks, plain);

            FakeSource before(tracks);
            CHECK(detectSpan(before, plain, *shifted, IndexRange{100, 101}, [] { return true; }) == nullptr, "before the first chunk");
            CHECK_EQ(before.prepares.size(), 0, "nothing prepared");

            int looks = 0;
            FakeSource between(tracks);
            CHECK(detectSpan(between, plain, *shifted, IndexRange{100, 101}, [&] { return ++looks > 1; }) == nullptr,
                  "after the first chunk");
            CHECK_EQ(between.prepares.size(), 1, "the second chunk wasn't prepared");
            CHECK_EQ(between.headerCalls, kDetectionChunk, "nor read");

            looks = 0;
            FakeSource never(tracks);
            GroupLayoutPtr result = detectSpan(never, plain, *shifted, IndexRange{100, 101}, [&] {
                looks++;
                return false;
            });
            CHECK(result != nullptr, "a detection still wanted finishes");
            CHECK_EQ(looks, 5, "9,000 tracks and the next's first, in chunks of 2,048");
            CHECK_EQ(never.preparedTracks, 9001, "and no more");
            checkSameLayout(*result, *shifted, "the same");
        }

        {
            // Calls are what's counted, as in DetectionCoreTests. The design's budget for a one-track
            // edit is 2 x group size + a constant, at any depth.
            const size_t groupSize = 10;
            const size_t constant = 4;
            const GroupSpec spec = discs;
            const Tracks fiftyK = evenTracks(50000, groupSize);
            const Tracks twoHundredK = evenTracks(200000, groupSize);
            GroupLayoutPtr layout50 = detected(fiftyK, spec);
            GroupLayoutPtr layout200 = detected(twoHundredK, spec);

            struct Reads {
                size_t headers, subgroups, lengths, prepared;
                bool operator==(const Reads &o) const {
                    return headers == o.headers && subgroups == o.subgroups && lengths == o.lengths && prepared == o.prepared;
                }
            };

            // Edits a list at `at`, in a way that's the same at any depth, and detects the span.
            const auto readsFor = [&](const Tracks &base, const GroupLayout &layout, size_t at, int how) {
                Tracks tracks = base;
                PlaylistEdit note;
                switch (how) {
                    case 0:  // a track's tags, its header unchanged
                        note = mod({{at, at + 1}}, tracks.size());
                        tracks[at].subgroup = "Disc 2";
                        break;
                    case 1:  // a track gets a header of its own
                        note = mod({{at, at + 1}}, tracks.size());
                        tracks[at].header = "Other";
                        break;
                    case 2:  // the last of a group takes the next one's header
                        note = mod({{at, at + 1}}, tracks.size());
                        tracks[at].header = tracks[at + 1].header;
                        break;
                    case 3:  // a track removed
                        note = rem({{at, at + 1}}, tracks.size());
                        tracks.erase(tracks.begin() + (long)at);
                        break;
                    default:  // a track added
                        note = ins(at, 1, tracks.size());
                        tracks.insert(tracks.begin() + (long)at, tracks[at]);
                        break;
                }
                const AppliedDelta applied = applyDelta(layout, accumulated({note}));
                FakeSource source(tracks);
                GroupLayoutPtr result = detectSpan(source, spec, *applied.shifted, *applied.dirty, nullptr);
                CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                CHECK(result != nullptr && result->groupStarts.count >= layout.groupStarts.count - 1, "a result");
                return Reads{source.headerCalls, source.subgroupCalls, source.lengthCalls, source.preparedTracks};
            };

            struct Case {
                const char *what;
                int how;
                size_t offset;  // from a group's first track
            };
            const std::vector<Case> cases = {
                {"a modify inside a group", 0, 3},
                {"a modify of a group's first track", 0, 0},
                {"a modify of a group's last track", 0, 9},
                {"a new header inside a group", 1, 3},
                {"a new header on a group's first track", 1, 0},
                {"the last track takes the next header", 2, 9},
                {"a removal inside a group", 3, 3},
                {"a removal of a group's first track", 3, 0},
                {"a removal of a group's last track", 3, 9},
                {"an insert inside a group", 4, 3},
                {"an insert on a group's first track", 4, 0},
            };
            for (const Case &one : cases) {
                g_context = std::string("budget: ") + one.what;
                const Reads shallow = readsFor(fiftyK, *layout50, 100 + one.offset, one.how);
                const Reads deep = readsFor(fiftyK, *layout50, 49000 + one.offset, one.how);
                const Reads longList = readsFor(twoHundredK, *layout200, 49000 + one.offset, one.how);
                CHECK(deep == shallow, "the same reads at 49,000 as at 100");
                CHECK(longList == shallow, "the same reads on 200k");
                CHECK(deep.headers <= 2 * groupSize + constant, "headers within budget");
                CHECK(deep.subgroups <= 2 * groupSize + constant, "subgroups within budget");
                CHECK(deep.lengths <= 2 * groupSize + constant, "lengths within budget");
                CHECK(deep.prepared <= 2 * groupSize + constant, "tracks prepared within budget");
            }
        }

        {
            // E1's budget: what a one-track edit's layouts share with the one before, on a 50k list. An array kept is
            // one whose objects nothing touched, and building one anew retains every object in it, a cache miss apiece
            // on a list this long. What the edit can't keep is the durations, one of which changed, and the starts
            // after an insert or a removal, which are numbers held in the pointer, with no object to touch.
            const GroupSpec spec = discs;
            const Tracks fiftyK = evenTracks(50000, 10);
            GroupLayoutPtr layout = detected(fiftyK, spec);
            struct Kept {
                bool starts, headers, subgroupStarts, subgroupHeaders, durations;
            };
            const auto keptOf = [](const GroupLayout &now, const GroupLayout &before) {
                return Kept{now.groupStarts == before.groupStarts, now.groupHeaders == before.groupHeaders,
                            now.subgroupStarts == before.subgroupStarts, now.subgroupHeaders == before.subgroupHeaders,
                            now.groupDurations == before.groupDurations};
            };
            // The edit at `at`, its shifted layout and its span, with the span checked against the whole list's.
            const auto edit = [&](size_t at, int how, Kept *shiftedKept, Kept *resultKept) {
                Tracks tracks = fiftyK;
                PlaylistEdit note;
                switch (how) {
                    case 0:  // a copy of the track added after it
                        note = ins(at + 1, 1, tracks.size());
                        tracks.insert(tracks.begin() + (long)at + 1, tracks[at]);
                        break;
                    case 1:  // removed
                        note = rem({{at, at + 1}}, tracks.size());
                        tracks.erase(tracks.begin() + (long)at);
                        break;
                    default:  // its tags refreshed, nothing changed
                        note = mod({{at, at + 1}}, tracks.size());
                        break;
                }
                const AppliedDelta applied = applyDelta(*layout, accumulated({note}));
                FakeSource source(tracks);
                GroupLayoutPtr result = detectSpan(source, spec, *applied.shifted, *applied.dirty, nullptr);
                checkSameLayout(*result, *detected(tracks, spec), "what the whole list gives");
                *shiftedKept = keptOf(*applied.shifted, *layout);
                *resultKept = keptOf(*result, *layout);
            };
            Kept shifted{}, result{};

            g_context = "E1 budget: a copy of the last track added after it";
            edit(49999, 0, &shifted, &result);
            CHECK(shifted.starts && shifted.headers && shifted.subgroupStarts && shifted.subgroupHeaders && shifted.durations,
                  "the shifted layout is the old one's arrays, every one");
            CHECK(result.starts && result.headers && result.subgroupStarts && result.subgroupHeaders, "so are the span's");
            CHECK(!result.durations, "but for the durations, one of which changed");

            g_context = "E1 budget: the last track removed";
            edit(49999, 1, &shifted, &result);
            CHECK(shifted.starts && shifted.headers && shifted.subgroupStarts && shifted.subgroupHeaders && shifted.durations,
                  "the shifted layout is the old one's arrays");
            CHECK(result.starts && result.headers && result.subgroupStarts && result.subgroupHeaders, "and the span's");
            CHECK(!result.durations, "but for the durations");

            g_context = "E1 budget: a copy of a track in the middle added after it";
            edit(25003, 0, &shifted, &result);
            CHECK(!shifted.starts && !shifted.subgroupStarts, "the starts after it moved");
            CHECK(shifted.headers && shifted.subgroupHeaders && shifted.durations, "what's parallel to them is kept");
            CHECK(result.headers && result.subgroupHeaders, "and the span keeps the headers");
            CHECK(!result.durations, "with new durations");

            g_context = "E1 budget: a track in the middle removed";
            edit(25003, 1, &shifted, &result);
            CHECK(shifted.headers && shifted.subgroupHeaders && shifted.durations, "what's parallel is kept");
            CHECK(result.headers && result.subgroupHeaders, "and the span keeps the headers");

            g_context = "E1 budget: a tag refresh that changes nothing";
            edit(25003, 2, &shifted, &result);
            CHECK(result.starts && result.headers && result.subgroupStarts && result.subgroupHeaders && result.durations,
                  "the span gives back the old arrays, every one");
        }

        {
            // Every list of two headers up to 5 long, over each pattern of discs, with four shapes of
            // edit, each at every place it can go: one track inserted, a contiguous run removed, one
            // track modified and two neighbours swapped. Other shapes, and more than one edit, are the
            // random runs' below. Those only try what they draw. This tries every place, and only for these.
            g_context = "P6, four shapes of edit on short lists";
            const std::vector<std::string> discPatterns = {"11111", "12121", "11222", "1 2 1", "  1 2"};
            size_t cases = 0;
            for (size_t length = 0; length <= 5; length++) {
                std::vector<PlaylistEdit> notes;
                for (size_t at = 0; at <= length; at++) notes.push_back(ins(at, 1, length));
                for (size_t begin = 0; begin < length; begin++) {
                    for (size_t end = begin + 1; end <= length; end++) notes.push_back(rem({{begin, end}}, length));
                    notes.push_back(mod({{begin, begin + 1}}, length));
                }
                for (size_t begin = 0; begin + 1 < length; begin++) notes.push_back(ord(begin, begin + 2, length));

                for (size_t bits = 0; bits < ((size_t)1 << length); bits++) {
                    std::string letters;
                    for (size_t i = 0; i < length; i++) letters += (bits >> i) & 1 ? 'B' : 'A';
                    for (const std::string &pattern : discPatterns) {
                        std::string digits = pattern.substr(0, length);
                        for (char &digit : digits) digit = digit == ' ' ? '\0' : digit;
                        Tracks before = lettered(letters);
                        for (size_t i = 0; i < length; i++) before[i].subgroup = digits[i] ? std::string(1, digits[i]) : "";

                        for (const GroupSpec &spec : {discs, discsNoFirst}) {
                            GroupLayoutPtr old = detected(before, spec);
                            for (const PlaylistEdit &note : notes) {
                                // Every header a change could bring, the list's two and a new one.
                                for (const char *header : {"A", "B", "X"}) {
                                    Tracks after = before;
                                    if (note.kind == PlaylistEdit::Insert) {
                                        after.insert(after.begin() + (long)note.ranges[0].begin, Track{header, "1", 10});
                                    } else if (note.kind == PlaylistEdit::Remove) {
                                        if (header[0] != 'A') continue;
                                        after.erase(after.begin() + (long)note.ranges[0].begin,
                                                    after.begin() + (long)note.ranges[0].end);
                                    } else if (note.kind == PlaylistEdit::Modify) {
                                        after[note.ranges[0].begin].header = header;
                                        after[note.ranges[0].begin].subgroup = "2";
                                    } else {
                                        if (header[0] != 'A') continue;
                                        std::swap(after[note.ranges[0].begin], after[note.ranges[0].begin + 1]);
                                    }
                                    g_context = "P6, short list " + letters + " " + describe({note}) + " " + header;
                                    const AppliedDelta applied = applyDelta(*old, unmerged({note}));
                                    CHECK(applied.shifted != nullptr, "shifted");
                                    checkShape(*applied.shifted, after.size());
                                    GroupLayoutPtr result = applied.shifted;
                                    if (applied.dirty) {
                                        FakeSource source(after);
                                        result = detectSpan(source, spec, *applied.shifted, *applied.dirty, nullptr);
                                        CHECK_EQ(source.outside, 0, "reads stay in the range prepared last");
                                    }
                                    checkSameLayout(*result, *detected(after, spec), "the same as detecting it all");
                                    cases++;
                                }
                            }
                        }
                    }
                }
            }
            g_context = "P6, four shapes of edit on short lists";
            CHECK(cases > 10000, "all of those ran");
        }

        {
            // From the group holding the track before dirty to the first start that's sure to stop it,
            // and that start's own track. Worked out by hand on groups of four.
            g_context = "spanReadBound";
            const Tracks tracks = lettered("AAAABBBBCCCCDDDD");
            GroupLayoutPtr full = detected(tracks, plain);
            struct Row {
                const char *what;
                IndexRange dirty;
                size_t bound;
            };
            const std::vector<Row> rows = {
                {"inside a group: its group, then the next start's track", {5, 6}, 5},
                {"a group's first track: the group before it too", {4, 5}, 9},
                {"a group's last track: the next start may join it, so one more group", {7, 8}, 10},
                {"the list's first track", {0, 1}, 5},
                {"the list's last track: to the end", {15, 16}, 4},
                {"empty at the end, as a removal there leaves", {16, 16}, 4},
                {"a span over two groups", {3, 9}, 13},
            };
            for (const Row &row : rows) {
                g_context = std::string("spanReadBound: ") + row.what;
                CHECK_EQ(spanReadBound(*full, row.dirty), row.bound, "the bound");
                FakeSource source(tracks);
                detectSpan(source, plain, *full, row.dirty, nullptr);
                CHECK(source.preparedTracks <= row.bound, "what detectSpan reads is within it");
            }
            g_context = "spanReadBound";
            FakeSource windowSource(tracks);
            CHECK_EQ(spanReadBound(*detectWindow(windowSource, plain, 5, 0, 0), IndexRange{5, 6}), tracks.size(),
                     "a layout it can't build on is the whole list");
        }

        {
            // Groups of four, and a window over the third, tracks 8 to 11.
            g_context = "a window moves as a whole";
            const Tracks tracks = lettered("AAAABBBBCCCCDDDD");
            GroupLayoutPtr window = windowOf(tracks, plain, 9, 0, 0);
            CHECK(window && window->detectedBegin == 8 && window->detectedEnd == 12, "the window");
            struct Row {
                const char *what;
                PlaylistEdit note;
                bool moves;
                size_t begin;
            };
            const std::vector<Row> rows = {
                {"tracks added well before it", ins(2, 2, 16), true, 10},
                {"added just before the track before it", ins(7, 3, 16), true, 11},
                {"added between it and the track before it", ins(8, 1, 16), false, 0},
                {"added inside it", ins(10, 1, 16), false, 0},
                {"added right after it", ins(12, 1, 16), false, 0},
                {"added one track on from it", ins(13, 2, 16), true, 8},
                {"removed well before it", rem({{0, 2}}, 16), true, 6},
                {"removed two before it: kept off, a track short of what it needs", rem({{6, 7}}, 16), false, 0},
                {"the track before it removed", rem({{7, 8}}, 16), false, 0},
                {"one of its own removed", rem({{9, 10}}, 16), false, 0},
                {"the track after it removed", rem({{12, 13}}, 16), false, 0},
                {"removed two on from it", rem({{13, 14}}, 16), true, 8},
                {"the rest of the list removed, from two on", rem({{13, 16}}, 16), true, 8},
                {"a track modified two before it", mod({{6, 7}}, 16), true, 8},
                {"the track before it modified", mod({{7, 8}}, 16), false, 0},
                {"the track after it modified", mod({{12, 13}}, 16), false, 0},
                {"a reorder before it", ord(0, 4, 16), true, 8},
            };
            for (const Row &row : rows) {
                g_context = std::string("a window moves as a whole: ") + row.what;
                const AppliedDelta applied = applyDelta(*window, accumulated({row.note}));
                CHECK_EQ(applied.shifted != nullptr, row.moves, "moves or not");
                if (!applied.shifted || !row.moves) {
                    CHECK(!applied.dirty.has_value(), "and with nothing to read when it doesn't");
                    continue;
                }
                CHECK_EQ(applied.shifted->detectedBegin, row.begin, "where it begins now");
                CHECK_EQ(applied.shifted->detectedEnd, row.begin + 4, "and ends");
                CHECK_EQ(applied.shifted->itemCount, row.note.newCount, "the list's count");
                CHECK(!applied.shifted->isFull(), "still a window");
                CHECK_EQ(applied.shifted->groupStarts.count, 1, "its one group");
                CHECK_EQ((size_t)applied.shifted->groupStarts[0].integerValue, row.begin, "at its start");
                CHECK([applied.shifted->groupHeaders isEqualToArray:window->groupHeaders], "with its header");
                CHECK([applied.shifted->groupDurations isEqualToArray:window->groupDurations], "and its time");
                CHECK(applied.dirty.has_value(), "what's outside it to read");
            }
        }

        {
            // Random lists and windows, edits anywhere: a window that moves has what a full scan of the
            // new list has over its range, and one that doesn't was reached by an edit.
            g_context = "P6 for a window, random";
            size_t moved = 0;
            size_t refused = 0;
            for (uint32_t seed = 1; seed <= 400; seed++) {
                ListEditor editor(seed + 5000);
                RandomList list = editor.randomList(30 + editor.below(250));
                const GroupSpec &spec = seed % 3 == 0 ? plain : seed % 3 == 1 ? discs : discsNoFirst;
                const size_t target = editor.below(list.tracks.size());
                GroupLayoutPtr window = windowOf(list.tracks, spec, target, editor.below(12), editor.below(30));
                if (!window || window->isFull()) continue;

                const size_t edits = 1 + editor.below(3);
                std::vector<PlaylistEdit> notes;
                for (size_t e = 0; e < edits; e++) {
                    const std::optional<PlaylistEdit> note = editor.edit(list);
                    if (note) notes.push_back(*note);
                }
                g_context = "P6 for a window, random, seed " + std::to_string(seed) + " " + describe(notes);
                const PlaylistDelta delta = accumulated(notes);
                const AppliedDelta applied = applyDelta(*window, delta);
                if (!applied.shifted) {
                    if (!delta.replaceAll && !list.tracks.empty()) refused++;
                    continue;
                }
                if (applied.shifted->groupStarts.count == 0) continue;  // emptied
                moved++;
                const GroupLayout &shifted = *applied.shifted;
                CHECK(!applied.dirty || !reachesByHand(*applied.dirty, shifted.detectedBegin, shifted.detectedEnd),
                      "no edit reached it");
                CHECK_EQ(shifted.itemCount, list.tracks.size(), "the count");
                checkSameLayout(shifted, sliceOf(*detected(list.tracks, spec), shifted.detectedBegin, shifted.detectedEnd),
                                "what a full scan of the new list has there");
            }
            g_context = "P6 for a window, random: that it tried what it's for";
            CHECK(moved > 50, "plenty moved");
            CHECK(refused > 50, "plenty were reached");
        }

        {
            // A layout shifted and not yet read, shifted again, and again: the dirty span it carries
            // comes through each one, and reading it gives the whole list's groups.
            g_context = "P6, composed";
            size_t composed = 0;
            for (uint32_t seed = 1; seed <= 200; seed++) {
                ListEditor editor(seed + 9000);
                RandomList list = editor.randomList(20 + editor.below(300));
                const GroupSpec &spec = seed % 3 == 0 ? plain : seed % 3 == 1 ? discs : discsNoFirst;
                GroupLayoutPtr layout = detected(list.tracks, spec);
                std::optional<IndexRange> dirty;
                std::vector<PlaylistEdit> all;
                for (size_t round = 0; round < 4 && layout; round++) {
                    const std::optional<PlaylistEdit> note = editor.edit(list);
                    if (!note) continue;
                    all.push_back(*note);
                    const AppliedDelta applied = applyDelta(*layout, accumulated({*note}), dirty);
                    layout = applied.shifted;
                    dirty = applied.dirty;
                    if (!layout || layout->groupStarts.count == 0) break;
                    g_context = "P6, composed, seed " + std::to_string(seed) + " " + describe(all);
                    checkShape(*layout, list.tracks.size());
                    CHECK(dirty.has_value(), "something to read");
                    if (!dirty) break;
                    FakeSource source(list.tracks);
                    GroupLayoutPtr result = detectSpan(source, spec, *layout, *dirty, nullptr);
                    CHECK(source.preparedTracks <= spanReadBound(*layout, *dirty), "within spanReadBound");
                    if (result) checkSameLayout(*result, *detected(list.tracks, spec), "the same as detecting it all");
                    composed++;
                }
            }
            g_context = "P6, composed";
            CHECK(composed > 400, "plenty of layouts shifted more than once");
        }

        {
            g_context = "reaches";
            for (size_t db = 0; db < 8; db++) {
                for (size_t de = db; de < 9; de++) {
                    for (size_t b = 0; b < 8; b++) {
                        for (size_t e = b; e < 9; e++) {
                            CHECK_EQ(reaches(IndexRange{db, de}, b, e), reachesByHand(IndexRange{db, de}, b, e), "by hand");
                        }
                    }
                }
            }
        }

        {
            g_context = "planRefresh";
            const Tracks tracks = evenTracks(2000, 10);
            GroupLayoutPtr full = detected(tracks, discs);
            const std::vector<const PlaylistDelta *> none;

            const PlaylistDelta oneTrack = accumulated({mod({{995, 996}}, 2000)});
            RefreshPlan plan = planRefresh(*full, std::nullopt, {&oneTrack});
            CHECK_EQ(plan.kind, RefreshPlan::Span, "a full layout and an edit: a span");
            CHECK(plan.readsInline(), "of a group or two, inline");
            CHECK(plan.dirty && plan.dirty->begin == 995 && plan.dirty->end == 996, "over the track");
            CHECK_EQ(plan.reads, spanReadBound(*plan.shifted, *plan.dirty), "with the bound");

            Tracks oneLongGroup = tracks;
            for (size_t i = 0; i < 1000; i++) oneLongGroup[i].header = "Long";
            GroupLayoutPtr withLong = detected(oneLongGroup, discs);
            const PlaylistDelta inLong = accumulated({ins(500, 1, 2000)});
            plan = planRefresh(*withLong, std::nullopt, {&inLong});
            CHECK_EQ(plan.kind, RefreshPlan::Span, "a group of 1,000");
            CHECK(!plan.readsInline() && plan.reads > kInlineSpanTracks, "is read off main");

            plan = planRefresh(*full, IndexRange{100, 101}, {&oneTrack});
            CHECK(plan.dirty && plan.dirty->begin == 100 && plan.dirty->end == 996, "what was dirty comes in");

            // Groups a refresh kept up unread, as after a sort: an edit doesn't make any of them read.
            plan = planRefresh(*full, IndexRange{0, 2000}, {&oneTrack});
            CHECK_EQ(plan.kind, RefreshPlan::Span, "all dirty and an edit: a span");
            CHECK(plan.dirty && plan.dirty->begin == 0 && plan.dirty->end == 2000, "over the whole list");
            CHECK(!plan.readsInline() && plan.reads == 2000, "read in full, off main");
            const PlaylistDelta oneGone = accumulated({rem({{995, 996}}, 2000)});
            plan = planRefresh(*full, IndexRange{0, 2000}, {&oneGone});
            CHECK(plan.dirty && plan.dirty->begin == 0 && plan.dirty->end == 1999, "a removal: the whole of what's left");
            CHECK_EQ(plan.reads, 1999, "all of it read");

            PlaylistChangeAccumulator changes;
            changes.noteReordered(kList, 0, 1900, 2000);
            const PlaylistDelta sorted = changes.take();
            CHECK_EQ(planRefresh(*full, std::nullopt, {&sorted}).kind, RefreshPlan::Redetect, "replaceAll");
            const PlaylistDelta wrongCount = accumulated({mod({{4, 5}}, 1999)});
            CHECK_EQ(planRefresh(*full, std::nullopt, {&wrongCount}).kind, RefreshPlan::Redetect, "a count that doesn't follow");
            const PlaylistDelta emptied = accumulated({rem({{0, 2000}}, 2000)});
            CHECK_EQ(planRefresh(*full, std::nullopt, {&emptied}).kind, RefreshPlan::Redetect, "nothing left");
            CHECK_EQ(planRefresh(flatLayout(0), std::nullopt, {&oneTrack}).kind, RefreshPlan::Redetect, "no groups up");

            PlaylistDelta noEdits;
            noEdits.ref = kList;
            noEdits.newCount = 2000;
            plan = planRefresh(*full, std::nullopt, {&noEdits});
            CHECK_EQ(plan.kind, RefreshPlan::Unchanged, "no edit");
            CHECK(plan.shifted && equalRaw(*plan.shifted, *full), "with what's up");
            CHECK_EQ(planRefresh(*full, std::nullopt, none).kind, RefreshPlan::Unchanged, "no delta at all");

            FakeSource windowSource(tracks);
            GroupLayoutPtr window = detectWindow(windowSource, discs, 1500, 64, 60);
            const PlaylistDelta farAbove = accumulated({ins(100, 3, 2000)});
            plan = planRefresh(*window, std::nullopt, {&farAbove});
            CHECK_EQ(plan.kind, RefreshPlan::ShiftWindow, "a window and an edit far from it: it moves");
            CHECK(plan.shifted && plan.shifted->detectedBegin == window->detectedBegin + 3, "by what came before it");
            const PlaylistDelta inside = accumulated({mod({{1500, 1501}}, 2000)});
            CHECK_EQ(planRefresh(*window, std::nullopt, {&inside}).kind, RefreshPlan::Redetect, "one in it: read again");

            // Two deltas, oldest first, as a flush hands them over.
            const PlaylistDelta first = accumulated({ins(100, 3, 2000)});
            const PlaylistDelta second = accumulated({mod({{1000, 1001}}, 2003)});
            plan = planRefresh(*full, std::nullopt, {&first, &second});
            CHECK_EQ(plan.kind, RefreshPlan::Span, "two deltas");
            CHECK(plan.dirty && plan.dirty->begin == 100 && plan.dirty->end == 1001, "one span over both");
            CHECK_EQ(translateIndex({&first, &second}, 500), 503, "a track through both");
        }

        {
            g_context = "P6, random";
            Tally tally;
            size_t pointersChecked = 0;
            size_t patchesChecked = 0;
            for (uint32_t seed = 1; seed <= 300; seed++) {
                ListEditor editor(seed);
                RandomList list = editor.randomList(editor.below(4) == 0 ? editor.below(8) : 20 + editor.below(300));
                const GroupSpec &spec = seed % 3 == 0 ? plain : seed % 3 == 1 ? discs : discsNoFirst;
                GroupLayoutPtr old = detected(list.tracks, spec);

                for (size_t round = 0; round < 6; round++) {
                    g_context = "P6, random, seed " + std::to_string(seed) + " round " + std::to_string(round);
                    const std::vector<int> idsBefore = list.ids;
                    std::vector<size_t> pointers(idsBefore.size());
                    for (size_t i = 0; i < pointers.size(); i++) pointers[i] = i;

                    // One edit, or a few, and now and then a burst that's over the limit.
                    const size_t size = editor.below(10);
                    const size_t edits = size == 0 ? 25 + editor.below(40) : size < 6 ? 1 : 1 + editor.below(6);
                    std::vector<PlaylistEdit> notes;
                    bool reordered = false;
                    for (size_t e = 0; e < edits; e++) {
                        const std::optional<PlaylistEdit> note = editor.edit(list);
                        if (!note) continue;
                        notes.push_back(*note);
                        movePointers(pointers, *note);
                        reordered = reordered || note->kind == PlaylistEdit::Reorder;
                    }

                    // Past the first prepare's end, past a chunk's end, or right on it, by turns.
                    const size_t chunk = 1 + editor.below(editor.below(2) == 0 ? 4 : 200);
                    const PlaylistDelta reduced = accumulated(notes);
                    checkDelta(*old, reduced, list, spec, chunk, notes, tally);
                    checkDelta(*old, unmerged(notes), list, spec, chunk, notes, tally);

                    // E1: the list after them, made from the one before and what they took from the playlist.
                    for (const PlaylistDelta &delta : {reduced, unmerged(notes)}) {
                        const std::optional<TrackPatch> patch = trackPatchFor({&delta}, idsBefore.size());
                        if (delta.replaceAll || delta.emptied) {
                            CHECK(!patch, "no patch for a delta that starts over or was emptied");
                            continue;
                        }
                        CHECK(patch.has_value(), "a patch");
                        if (!patch) continue;
                        checkRuns(*patch);
                        CHECK_EQ(patch->oldCount, idsBefore.size(), "from the list before");
                        CHECK_EQ(patch->newCount, list.ids.size(), "to the list now");
                        CHECK(patchedIds(*patch, idsBefore, list.ids) == list.ids, "the list now, track for track");
                        checkPlaces(*patch, patchCheckPlaces(*patch), idsBefore, list.ids);
                        patchesChecked++;
                    }

                    if (!reduced.replaceAll && !reordered) {
                        const PlaylistDelta raw = unmerged(notes);
                        for (size_t i = 0; i < idsBefore.size(); i++) {
                            const size_t got = reduced.translateIndex(i);
                            CHECK_EQ(got, pointers[i], "where a track went");
                            CHECK_EQ(raw.translateIndex(i), pointers[i], "the same, one edit at a time");
                            if (std::find(list.ids.begin(), list.ids.end(), idsBefore[i]) != list.ids.end()) {
                                CHECK(got < list.ids.size() && list.ids[got] == idsBefore[i], "the same track");
                                pointersChecked++;
                            }
                        }
                    }

                    old = detected(list.tracks, spec);
                }
            }
            g_context = "P6, random: that it tried what it's for";
            CHECK(tally.deltas > 1000, "plenty of deltas");
            CHECK(tally.startedOver > 10, "some of them over the limit");
            CHECK(tally.readLess * 2 > tally.deltas, "most read less than the list");
            CHECK(tally.readFewerTracksThanHalf * 4 > tally.deltas, "many much less");
            CHECK(pointersChecked > 1000, "plenty of tracks followed");
            CHECK(patchesChecked > 1000, "plenty of lists patched");
        }

        {
            // P9-5: the same with a group pattern, whose keys change where the header doesn't (C's subgroups) and stay
            // where it does (A and B).
            g_context = "P6, random, with a group pattern";
            Tally tally;
            for (uint32_t seed = 1; seed <= 150; seed++) {
                ListEditor editor(seed + 5000);
                RandomList list = editor.randomList(editor.below(4) == 0 ? editor.below(8) : 20 + editor.below(300));
                const GroupSpec spec = keyedSpecOf(seed % 2 == 0, seed % 3 != 0);
                GroupLayoutPtr old = detected(withDerivedKeys(list.tracks), spec);
                for (size_t round = 0; round < 6; round++) {
                    g_context = "P6, random, with a group pattern, seed " + std::to_string(seed) + " round " + std::to_string(round);
                    const size_t size = editor.below(10);
                    const size_t edits = size == 0 ? 25 + editor.below(40) : size < 6 ? 1 : 1 + editor.below(6);
                    std::vector<PlaylistEdit> notes;
                    for (size_t e = 0; e < edits; e++) {
                        const std::optional<PlaylistEdit> note = editor.edit(list);
                        if (note) notes.push_back(*note);
                    }
                    const size_t chunk = 1 + editor.below(editor.below(2) == 0 ? 4 : 200);
                    checkDelta(*old, accumulated(notes), list, spec, chunk, notes, tally);
                    checkDelta(*old, unmerged(notes), list, spec, chunk, notes, tally);
                    old = detected(withDerivedKeys(list.tracks), spec);
                }
            }
            g_context = "P6, random, with a group pattern: that it tried what it's for";
            CHECK(tally.deltas > 1000, "plenty of deltas");
            CHECK(tally.readLess * 2 > tally.deltas, "most read less than the list");
        }

        {
            // E1's budget for the list: a one-track edit of a 50k list takes one track from the playlist, or none for a
            // removal, in three runs at most, the same at any depth.
            const size_t fiftyK = 50000;
            struct Row {
                const char *what;
                std::function<PlaylistEdit(size_t)> edit;
                size_t taken;
            };
            const std::vector<Row> rows = {
                {"an insert", [&](size_t at) { return ins(at, 1, fiftyK); }, 1},
                {"an insert at the end", [&](size_t) { return ins(fiftyK, 1, fiftyK); }, 1},
                {"a removal", [&](size_t at) { return rem({{at, at + 1}}, fiftyK); }, 0},
                {"a modify", [&](size_t at) { return mod({{at, at + 1}}, fiftyK); }, 1},
                {"a reorder of two", [&](size_t at) { return ord(at, at + 2, fiftyK); }, 2},
            };
            for (const Row &row : rows) {
                g_context = std::string("E1 budget, the list: ") + row.what;
                for (const size_t at : {(size_t)100, (size_t)25000, (size_t)49000}) {
                    const PlaylistDelta delta = accumulated({row.edit(at)});
                    const std::optional<TrackPatch> patch = trackPatchFor({&delta}, fiftyK);
                    CHECK(patch.has_value(), "a patch");
                    if (!patch) continue;
                    checkRuns(*patch);
                    CHECK_EQ(patch->taken(), row.taken, "what it takes from the playlist");
                    CHECK(patch->runs.size() <= 3, "three runs at most");
                }
            }

            g_context = "E1: trackPatchFor through two deltas";
            {
                const PlaylistDelta first = accumulated({ins(100, 3, 2000)});
                const PlaylistDelta second = accumulated({rem({{1000, 1001}}, 2003)});
                const std::optional<TrackPatch> patch = trackPatchFor({&first, &second}, 2000);
                CHECK(patch && patch->newCount == 2002 && patch->taken() == 3, "the inserts taken, the removal gone");
                std::vector<int> before(2000);
                for (size_t i = 0; i < before.size(); i++) before[i] = (int)i;
                std::vector<int> now = before;
                now.insert(now.begin() + 100, {-2, -3, -4});
                now.erase(now.begin() + 1000);
                CHECK(patch && patchedIds(*patch, before, now) == now, "the list after both");
                CHECK(!trackPatchFor({&first, &second}, 1999), "none from a list of another count");
            }

            g_context = "E1: where a held list is checked before it's built on";
            {
                std::vector<int> before(2000);
                for (size_t i = 0; i < before.size(); i++) before[i] = (int)i;
                // One track in at 1000: the kept tracks either side of it, and the spread.
                const PlaylistDelta insert = accumulated({ins(1000, 1, 2000)});
                const std::optional<TrackPatch> patch = trackPatchFor({&insert}, 2000);
                std::vector<int> after = before;
                after.insert(after.begin() + 1000, -1);
                const std::vector<PatchCheck> checks = patch ? patchCheckPlaces(*patch) : std::vector<PatchCheck>();
                if (patch) checkPlaces(*patch, checks, before, after);
                CHECK(looksAt(checks, 998) && looksAt(checks, 999), "the two kept tracks before it");
                CHECK(looksAt(checks, 1001) && looksAt(checks, 1002), "and the two after it");
                CHECK(!looksAt(checks, 1000), "not the one it takes, which the playlist gives");
                CHECK(looksAt(checks, 0) && looksAt(checks, 2000), "the first and the last");
                CHECK(checks.size() <= 4 + kPatchCheckSpread, "and the spread, no more");
                CHECK(!looksAt(checks, 1501), "not a track away from all of those");

                // A removal at the start: the first track kept is next to it.
                const PlaylistDelta head = accumulated({rem({{0, 5}}, 2000)});
                const std::optional<TrackPatch> headPatch = trackPatchFor({&head}, 2000);
                std::vector<int> headAfter(before.begin() + 5, before.end());
                const std::vector<PatchCheck> headChecks = headPatch ? patchCheckPlaces(*headPatch) : std::vector<PatchCheck>();
                if (headPatch) checkPlaces(*headPatch, headChecks, before, headAfter);
                CHECK(looksAt(headChecks, 0), "the first track kept, the spread's first");

                // Everything taken: nothing kept to check.
                const PlaylistDelta all = accumulated({mod({{0, 2000}}, 2000)});
                const std::optional<TrackPatch> allPatch = trackPatchFor({&all}, 2000);
                CHECK(allPatch && patchCheckPlaces(*allPatch).empty(), "a patch that keeps nothing checks nothing");
                CHECK(patchCheckPlaces(TrackPatch()).empty(), "nor does an empty one");
                TrackPatch wrong = *patch;
                wrong.newCount += 1;
                CHECK(patchCheckPlaces(wrong).empty(), "nor one whose runs don't add up to its list");
            }

            g_context = "E1: no patch for a delta that starts over";
            {
                PlaylistDelta over = accumulated({ins(100, 3, 2000)});
                over.replaceAll = true;
                CHECK(!trackPatchFor({&over}, 2000), "replaceAll");
            }

            g_context = "E1: no patch for ranges that aren't sorted and apart";
            {
                const PlaylistDelta backwards = unmerged({mod({{10, 20}, {5, 8}}, 2000)});
                CHECK(!trackPatchFor({&backwards}, 2000), "a modify's out of order");
                const PlaylistDelta overlapping = unmerged({rem({{10, 20}, {15, 25}}, 2000)});
                CHECK(!trackPatchFor({&overlapping}, 2000), "a removal's over each other");
                const PlaylistDelta touching = unmerged({mod({{10, 20}, {20, 25}}, 2000)});
                CHECK(trackPatchFor({&touching}, 2000).has_value(), "touching is apart enough");
            }

            g_context = "E1: an edit of many scattered ranges";
            {
                // A search's selection in a shuffled list, its tags edited or the tracks removed: one edit of thousands
                // of ranges, as the host's mask gives them. Every other track of 50k is the most runs a list can have.
                std::vector<int> before(fiftyK);
                for (size_t i = 0; i < fiftyK; i++) before[i] = (int)i;
                Ranges everyOther;
                std::vector<int> modified = before;
                std::vector<int> removed;
                for (size_t i = 0; i < fiftyK; i++) {
                    if (i % 2 == 0) {
                        everyOther.push_back({i, i + 1});
                        modified[i] = -1 - (int)i;
                    } else {
                        removed.push_back(before[i]);
                    }
                }
                const PlaylistDelta modify = accumulated({mod(everyOther, fiftyK)});
                const PlaylistDelta remove = accumulated({rem(everyOther, fiftyK)});
                CHECK(modify.edits.size() == 1 && modify.edits[0].ranges.size() == fiftyK / 2, "25k ranges in one edit");

                const auto started = std::chrono::steady_clock::now();
                const std::optional<TrackPatch> modifyPatch = trackPatchFor({&modify}, fiftyK);
                const std::optional<TrackPatch> removePatch = trackPatchFor({&remove}, fiftyK);
                const auto took = std::chrono::steady_clock::now() - started;
                // The places a held list is checked at before a patch builds on it: as many as for one track, from one
                // walk over the 50k runs.
                const auto checkStarted = std::chrono::steady_clock::now();
                const std::vector<PatchCheck> modifyChecks = modifyPatch ? patchCheckPlaces(*modifyPatch) : std::vector<PatchCheck>();
                const std::vector<PatchCheck> removeChecks = removePatch ? patchCheckPlaces(*removePatch) : std::vector<PatchCheck>();
                const auto checkTook = std::chrono::steady_clock::now() - checkStarted;
                CHECK(checkTook < std::chrono::milliseconds(20), "the places found in one walk");
                if (modifyPatch) checkPlaces(*modifyPatch, modifyChecks, before, modified);
                if (removePatch) checkPlaces(*removePatch, removeChecks, before, removed);
                CHECK(!modifyChecks.empty() && !removeChecks.empty(), "some places for each");
                // One walk over the runs an edit, not a split and a vector insert a range: that took a third of a second
                // for each of these at -O2, on main in a flush. This is a few milliseconds under the sanitizers.
                CHECK(took < std::chrono::milliseconds(100), "the runs walked once an edit, not once a range");

                CHECK(modifyPatch.has_value() && removePatch.has_value(), "a patch for each");
                if (modifyPatch && removePatch) {
                    checkRuns(*modifyPatch);
                    checkRuns(*removePatch);
                    CHECK(patchedIds(*modifyPatch, before, modified) == modified, "the list with its tags edited");
                    CHECK_EQ(modifyPatch->taken(), fiftyK / 2, "the tracks edited taken");
                    CHECK_EQ(modifyPatch->runs.size(), fiftyK, "a run for each track, taken and kept by turns");
                    CHECK(patchedIds(*removePatch, before, removed) == removed, "the list with them removed");
                    CHECK_EQ(removePatch->taken(), 0, "nothing taken");
                    CHECK_EQ(removePatch->runs.size(), fiftyK / 2, "a run for each track left");
                }

                // At random, an edit and then a removal in one flush: one delta of both, and a delta of each.
                std::mt19937 random(7);
                Ranges picked;
                Ranges dropped;
                std::vector<int> edited = before;
                for (size_t i = 0; i < fiftyK; i++) {
                    if (random() % 5 != 0) continue;
                    picked.push_back({i, i + 1});
                    edited[i] = -1 - (int)i;
                }
                std::vector<int> after;
                size_t takenAfter = 0;
                for (size_t i = 0; i < fiftyK; i++) {
                    if (random() % 5 == 0) {
                        dropped.push_back({i, i + 1});
                    } else {
                        after.push_back(edited[i]);
                        if (edited[i] < 0) takenAfter++;
                    }
                }
                const PlaylistDelta both = accumulated({mod(picked, fiftyK), rem(dropped, fiftyK)});
                const PlaylistDelta first = accumulated({mod(picked, fiftyK)});
                const PlaylistDelta second = accumulated({rem(dropped, fiftyK)});
                CHECK(!both.replaceAll && both.edits.size() == 2, "two edits in one delta");
                for (const std::vector<const PlaylistDelta *> &deltas :
                     {std::vector<const PlaylistDelta *>{&both}, std::vector<const PlaylistDelta *>{&first, &second}}) {
                    const std::optional<TrackPatch> patch = trackPatchFor(deltas, fiftyK);
                    CHECK(patch.has_value(), "a patch");
                    if (!patch) continue;
                    checkRuns(*patch);
                    CHECK_EQ(patch->newCount, after.size(), "to the list after both");
                    CHECK(patchedIds(*patch, before, after) == after, "the list after both, track for track");
                    CHECK_EQ(patch->taken(), takenAfter, "only the edited tracks left taken");
                }
            }
        }
    }
    TEST_MAIN_END();
}
