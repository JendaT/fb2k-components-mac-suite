//
//  PlaylistDelta.mm
//  foo_simplaylist_mac
//
//  See PlaylistDelta.h.
//

#import "PlaylistDelta.h"

#include <algorithm>
#include <memory>
#include <utility>
#include <vector>

namespace simplaylist {

namespace {

size_t lengthOf(const IndexRange &range) {
    return range.end - range.begin;
}

// Sorted, apart and not empty, or false if a range is backwards or goes past limit.
bool normalized(std::vector<IndexRange> &ranges, size_t limit) {
    for (const IndexRange &range : ranges) {
        if (range.begin > range.end || range.end > limit) return false;
    }
    std::sort(ranges.begin(), ranges.end(), [](const IndexRange &a, const IndexRange &b) { return a.begin < b.begin; });
    std::vector<IndexRange> merged;
    merged.reserve(ranges.size());
    for (const IndexRange &range : ranges) {
        if (range.begin == range.end) continue;
        if (!merged.empty() && range.begin <= merged.back().end) merged.back().end = std::max(merged.back().end, range.end);
        else merged.push_back(range);
    }
    ranges = std::move(merged);
    return true;
}

size_t removedTotal(const std::vector<IndexRange> &ranges) {
    size_t total = 0;
    for (const IndexRange &range : ranges) total += lengthOf(range);
    return total;
}

// The second removal's ranges are in positions the first already moved. Back in the first's
// positions they can take in what it removed, which is why they're walked together.
std::vector<IndexRange> bothRemovals(const std::vector<IndexRange> &first, const std::vector<IndexRange> &second) {
    std::vector<IndexRange> both = first;
    size_t next = 0;
    size_t removedBefore = 0;
    const auto positionBefore = [&](size_t position) {
        while (next < first.size() && first[next].begin <= position + removedBefore) {
            removedBefore += lengthOf(first[next]);
            next++;
        }
        return position + removedBefore;
    };
    for (const IndexRange &range : second) {
        const size_t begin = positionBefore(range.begin);
        const size_t end = positionBefore(range.end - 1) + 1;
        both.push_back({begin, end});
    }
    normalized(both, SIZE_MAX);
    return both;
}

// Whether edit amounts to more of last, and last now holds both.
bool mergedInto(PlaylistEdit &last, const PlaylistEdit &edit) {
    if (last.kind != edit.kind) return false;
    switch (edit.kind) {
        case PlaylistEdit::Insert: {
            IndexRange &inserted = last.ranges[0];
            if (edit.ranges[0].begin < inserted.begin || edit.ranges[0].begin > inserted.end) return false;
            inserted.end += lengthOf(edit.ranges[0]);
            break;
        }
        case PlaylistEdit::Remove:
            last.ranges = bothRemovals(last.ranges, edit.ranges);
            break;
        case PlaylistEdit::Modify:
            last.ranges.insert(last.ranges.end(), edit.ranges.begin(), edit.ranges.end());
            normalized(last.ranges, SIZE_MAX);
            break;
        case PlaylistEdit::Reorder:
            last.ranges[0].begin = std::min(last.ranges[0].begin, edit.ranges[0].begin);
            last.ranges[0].end = std::max(last.ranges[0].end, edit.ranges[0].end);
            break;
    }
    last.newCount = edit.newCount;
    return true;
}

void startOver(PlaylistDelta &delta) {
    delta.replaceAll = true;
    delta.edits.clear();
}

// A group or subgroup start, and which of the old layout's it is.
struct Start {
    size_t index;
    NSUInteger old;
};

std::vector<Start> startsOf(NSArray<NSNumber *> *starts) {
    std::vector<Start> result;
    result.reserve(starts.count);
    NSUInteger old = 0;
    for (NSNumber *start in starts) result.push_back({(size_t)start.integerValue, old++});
    return result;
}

void shiftForInsert(std::vector<Start> &starts, const IndexRange &inserted, bool keepFirstAtZero) {
    for (Start &start : starts) {
        if (start.index < inserted.begin) continue;
        if (keepFirstAtZero && start.index == 0) continue;
        start.index += lengthOf(inserted);
    }
}

// One walk over both, since both are sorted.
void shiftForRemove(std::vector<Start> &starts, const PlaylistEdit &edit, bool toNextSurvivor) {
    size_t range = 0;
    size_t removedBefore = 0;
    size_t kept = 0;
    for (const Start &start : starts) {
        while (range < edit.ranges.size() && edit.ranges[range].end <= start.index) {
            removedBefore += lengthOf(edit.ranges[range]);
            range++;
        }
        const bool removed = range < edit.ranges.size() && edit.ranges[range].begin <= start.index;
        if (removed && !toNextSurvivor) continue;
        const size_t index = (removed ? edit.ranges[range].begin : start.index) - removedBefore;
        if (index >= edit.newCount) continue;
        if (kept > 0 && starts[kept - 1].index == index) kept--;
        starts[kept++] = {index, start.old};
    }
    starts.resize(kept);
}

// Where a position goes in a removal: to the number of survivors before it. A removed track's
// comes out as its next survivor's.
size_t survivorsBefore(const PlaylistEdit &edit, size_t position) {
    size_t removedBefore = 0;
    for (const IndexRange &range : edit.ranges) {
        if (position <= range.begin) break;
        removedBefore += std::min(position, range.end) - range.begin;
    }
    return position - removedBefore;
}

IndexRange hullOf(const std::vector<IndexRange> &ranges) {
    return {ranges.front().begin, ranges.back().end};
}

// What the edit itself makes dirty, and what was dirty before it, where that is now.
IndexRange dirtyAfter(const PlaylistEdit &edit, const std::optional<IndexRange> &dirty) {
    IndexRange own;
    std::optional<IndexRange> moved = dirty;
    switch (edit.kind) {
        case PlaylistEdit::Insert: {
            own = edit.ranges[0];
            if (moved) {
                const size_t by = lengthOf(own);
                if (moved->begin >= own.begin) moved->begin += by;
                if (moved->end > own.begin) moved->end += by;
            }
            break;
        }
        case PlaylistEdit::Remove: {
            // No track changed, but each first survivor has a new one before it. Its start may
            // be one that moved there, so it can't be where a scan stops. Past the end there's
            // no such track, and the empty range still says where to look.
            const size_t first = survivorsBefore(edit, edit.ranges.front().begin);
            const size_t last = survivorsBefore(edit, edit.ranges.back().begin);
            own = {first, std::min(last + 1, edit.newCount)};
            if (moved) moved = IndexRange{survivorsBefore(edit, moved->begin), survivorsBefore(edit, moved->end)};
            break;
        }
        case PlaylistEdit::Modify:
        case PlaylistEdit::Reorder:
            own = hullOf(edit.ranges);
            break;
    }
    if (!moved) return own;
    return {std::min(moved->begin, own.begin), std::max(moved->end, own.end)};
}

// Whether the starts left are every one of the old ones, in their order: then what's parallel to them is as it was.
bool keepsEvery(const std::vector<Start> &starts, NSUInteger oldCount) {
    if (starts.size() != oldCount) return false;
    for (size_t i = 0; i < starts.size(); i++) {
        if (starts[i].old != i) return false;
    }
    return true;
}

// The old array itself when no start moved, as an array is immutable once shared: a one-track edit at the end then
// copies nothing (E1). Otherwise one pass, into an immutable array.
NSArray<NSNumber *> *boxedStarts(const std::vector<Start> &starts, const std::vector<Start> &before, NSArray<NSNumber *> *old) {
    bool moved = !keepsEvery(starts, old.count);
    for (size_t i = 0; !moved && i < starts.size(); i++) moved = starts[i].index != before[i].index;
    if (!moved) return old;
    std::vector<NSNumber *> boxed;
    boxed.reserve(starts.size());
    for (const Start &start : starts) boxed.push_back(@(start.index));
    return [[NSArray alloc] initWithObjects:boxed.data() count:boxed.size()];
}

// What's left of a parallel array: the old array itself if every start is, as touching each of its objects costs a
// cache miss apiece on a long list (E1). Otherwise one pass.
NSArray *keptFrom(NSArray *old, const std::vector<Start> &starts) {
    if (keepsEvery(starts, old.count)) return old;
    std::vector<__unsafe_unretained id> kept;
    kept.reserve(starts.size());
    for (const Start &start : starts) kept.push_back(old[start.old]);
    return [[NSArray alloc] initWithObjects:kept.data() count:kept.size()];
}

// Where a window's end goes in an edit. Ends are only kept where no edit comes near them, so the
// cases a start would take one way and an end the other never decide anything.
size_t positionAfter(const PlaylistEdit &edit, size_t position) {
    switch (edit.kind) {
        case PlaylistEdit::Insert:
            return position >= edit.ranges[0].begin ? position + lengthOf(edit.ranges[0]) : position;
        case PlaylistEdit::Remove:
            return survivorsBefore(edit, position);
        case PlaylistEdit::Modify:
        case PlaylistEdit::Reorder:
            break;
    }
    return position;
}

// A list as runs of a TrackPatch, as trackPatchFor goes through the edits. Positions are the list's as it is so far.
// The runs are always joined: none empty, and none that could be one with the one before it.
class PatchRuns {
public:
    // [begin, end) goes, and in its place come `taken` tracks from the playlist.
    struct Cut {
        size_t begin;
        size_t end;
        size_t taken;
    };

    explicit PatchRuns(size_t count) {
        if (count > 0) m_runs.push_back({true, 0, count});
    }

    // One edit's cuts, sorted and apart, in the list's positions before any of them, none past its end. One walk over
    // the runs and the cuts together, so an edit of thousands of scattered ranges costs what they and the runs do, not
    // the one times the other.
    void replace(const std::vector<Cut> &cuts) {
        std::vector<TrackPatch::Run> runs;
        runs.reserve(m_runs.size() + 2 * cuts.size());
        size_t next = 0;  // the first cut not done
        size_t at = 0;    // where the run walked begins
        for (const TrackPatch::Run &run : m_runs) {
            const size_t runEnd = at + run.count;
            size_t position = at;
            while (position < runEnd) {
                if (next < cuts.size() && cuts[next].begin <= position) {
                    // In a cut: what's here goes, and where the cut ends what it takes comes in.
                    position = std::min(cuts[next].end, runEnd);
                    if (position == cuts[next].end) append(runs, {false, 0, cuts[next++].taken});
                } else {
                    const size_t stop = next < cuts.size() ? std::min(cuts[next].begin, runEnd) : runEnd;
                    append(runs, {run.kept, run.kept ? run.from + (position - at) : 0, stop - position});
                    position = stop;
                }
            }
            at = runEnd;
        }
        // What comes in at the end.
        for (; next < cuts.size(); next++) append(runs, {false, 0, cuts[next].taken});
        m_runs = std::move(runs);
    }

    const std::vector<TrackPatch::Run> &runs() const { return m_runs; }

private:
    // Runs that follow on as one are one.
    static void append(std::vector<TrackPatch::Run> &runs, const TrackPatch::Run &run) {
        if (run.count == 0) return;
        if (!runs.empty() && runs.back().kept == run.kept &&
            (!run.kept || runs.back().from + runs.back().count == run.from)) {
            runs.back().count += run.count;
        } else {
            runs.push_back(run);
        }
    }

    std::vector<TrackPatch::Run> m_runs;
};

// No groups to shift: flat, and if there are any tracks, all of them to read.
AppliedDelta appliedToNothing(size_t count) {
    AppliedDelta applied;
    applied.shifted = std::make_shared<const GroupLayout>(flatLayout(count));
    if (count > 0) applied.dirty = IndexRange{0, count};
    return applied;
}

}  // namespace

size_t PlaylistDelta::translateIndex(size_t index) const {
    if (replaceAll) return (emptied || newCount == 0) ? 0 : std::min(index, newCount - 1);

    for (const PlaylistEdit &edit : edits) {
        if (edit.kind == PlaylistEdit::Insert) {
            if (index >= edit.ranges[0].begin) index += lengthOf(edit.ranges[0]);
        } else if (edit.kind == PlaylistEdit::Remove) {
            if (edit.newCount == 0) {
                index = 0;
                continue;
            }
            index = std::min(survivorsBefore(edit, index), edit.newCount - 1);
        }
    }
    return index;
}

PlaylistDelta &PlaylistChangeAccumulator::deltaFor(const PlaylistRef &ref, bool bound) {
    if (m_pending.empty() || m_pending.back().ref != ref || m_pending.back().bound != bound) {
        PlaylistDelta delta;
        delta.ref = ref;
        delta.bound = bound;
        m_pending.push_back(std::move(delta));
    }
    return m_pending.back();
}

void PlaylistChangeAccumulator::note(const PlaylistRef &ref, PlaylistEdit edit, bool valid, bool bound,
                                     bool movesTracks) {
    PlaylistDelta &delta = deltaFor(ref, bound);
    if (movesTracks) delta.movesTracks = true;
    const bool started = delta.replaceAll || !delta.edits.empty();
    const bool followsOn = !started || edit.oldCount == delta.newCount;
    const bool refilled = delta.emptied && edit.kind == PlaylistEdit::Insert;

    delta.newCount = edit.newCount;
    if (edit.kind == PlaylistEdit::Remove && edit.newCount == 0) delta.emptied = true;
    if (delta.replaceAll) return;
    if (!valid || !followsOn || refilled) {
        startOver(delta);
        return;
    }

    if (delta.edits.empty() || !mergedInto(delta.edits.back(), edit)) delta.edits.push_back(std::move(edit));

    const PlaylistEdit &last = delta.edits.back();
    const bool wideReorder = last.kind == PlaylistEdit::Reorder && lengthOf(last.ranges[0]) > last.newCount / 4;
    if (wideReorder || delta.edits.size() > kMaxDeltaEdits) startOver(delta);
}

void PlaylistChangeAccumulator::noteInserted(const PlaylistRef &ref, size_t at, size_t count, size_t oldCount,
                                             bool bound) {
    if (count == 0) return;
    PlaylistEdit edit;
    edit.kind = PlaylistEdit::Insert;
    edit.oldCount = oldCount;
    edit.newCount = oldCount + count;
    edit.ranges.push_back({at, at + count});
    note(ref, std::move(edit), at <= oldCount, bound, true);
}

void PlaylistChangeAccumulator::noteRemoved(const PlaylistRef &ref, std::vector<IndexRange> removed, size_t oldCount,
                                            size_t newCount, bool bound) {
    const bool sensible = normalized(removed, oldCount);
    if (sensible && removed.empty() && oldCount == newCount) return;
    PlaylistEdit edit;
    edit.kind = PlaylistEdit::Remove;
    edit.oldCount = oldCount;
    edit.newCount = newCount;
    const bool valid = sensible && !removed.empty() && removedTotal(removed) == oldCount - newCount;
    edit.ranges = std::move(removed);
    note(ref, std::move(edit), valid, bound, true);
}

void PlaylistChangeAccumulator::noteModified(const PlaylistRef &ref, std::vector<IndexRange> ranges, size_t count,
                                             bool bound, bool replaced) {
    const bool valid = normalized(ranges, count);
    if (valid && ranges.empty()) return;
    PlaylistEdit edit;
    edit.kind = PlaylistEdit::Modify;
    edit.oldCount = count;
    edit.newCount = count;
    edit.ranges = std::move(ranges);
    note(ref, std::move(edit), valid, bound, replaced);
}

void PlaylistChangeAccumulator::noteReordered(const PlaylistRef &ref, size_t first, size_t lastPlusOne, size_t count,
                                              bool bound) {
    if (first >= lastPlusOne) return;
    PlaylistEdit edit;
    edit.kind = PlaylistEdit::Reorder;
    edit.oldCount = count;
    edit.newCount = count;
    edit.ranges.push_back({first, lastPlusOne});
    note(ref, std::move(edit), lastPlusOne <= count, bound, true);
}

PlaylistDelta PlaylistChangeAccumulator::take() {
    if (m_pending.empty()) return PlaylistDelta();
    PlaylistDelta delta = std::move(m_pending.front());
    m_pending.erase(m_pending.begin());
    return delta;
}

AppliedDelta applyDelta(const GroupLayout &old, const PlaylistDelta &delta, std::optional<IndexRange> dirty) {
    AppliedDelta applied;
    if (delta.replaceAll) return applied;

    const NSUInteger groupCount = old.groupStarts.count;
    const bool flat = groupCount == 0;
    const bool parallel = old.groupHeaders.count == groupCount && old.subgroupHeaders.count == old.subgroupStarts.count;
    const bool window = !flat && !old.isFull() && old.detectedBegin < old.detectedEnd && old.detectedEnd <= old.itemCount;
    if (!flat && ((!old.isFull() && !window) || !parallel)) return applied;

    size_t count = old.itemCount;
    bool shiftsTracks = false;
    for (const PlaylistEdit &edit : delta.edits) {
        if (edit.oldCount != count) return applied;
        count = edit.newCount;
        if (edit.kind == PlaylistEdit::Insert || edit.kind == PlaylistEdit::Remove) shiftsTracks = true;
    }

    if (delta.edits.empty()) {
        applied.shifted = std::make_shared<const GroupLayout>(old);
        applied.dirty = dirty;
        return applied;
    }
    if (flat) return appliedToNothing(count);

    applied.dirty = dirty;
    for (const PlaylistEdit &edit : delta.edits) applied.dirty = dirtyAfter(edit, applied.dirty);

    GroupLayout shifted = old;
    shifted.itemCount = count;
    shifted.fingerprint = 0;
    if (window) {
        size_t begin = old.detectedBegin;
        size_t end = old.detectedEnd;
        for (const PlaylistEdit &edit : delta.edits) {
            begin = positionAfter(edit, begin);
            end = positionAfter(edit, end);
        }
        if (reaches(*applied.dirty, begin, end)) return AppliedDelta();
        shifted.detectedBegin = begin;
        shifted.detectedEnd = end;
    }
    if (shiftsTracks) {
        std::vector<Start> groups = startsOf(old.groupStarts);
        std::vector<Start> subgroups = startsOf(old.subgroupStarts);
        const std::vector<Start> groupsBefore = groups;
        const std::vector<Start> subgroupsBefore = subgroups;
        for (const PlaylistEdit &edit : delta.edits) {
            if (edit.kind == PlaylistEdit::Insert) {
                shiftForInsert(groups, edit.ranges[0], /* keepFirstAtZero */ true);
                shiftForInsert(subgroups, edit.ranges[0], /* keepFirstAtZero */ false);
            } else if (edit.kind == PlaylistEdit::Remove) {
                shiftForRemove(groups, edit, /* toNextSurvivor */ true);
                shiftForRemove(subgroups, edit, /* toNextSurvivor */ false);
            }
        }
        if (groups.empty()) return appliedToNothing(count);
        if (!window) shifted.detectedEnd = count;
        shifted.groupStarts = boxedStarts(groups, groupsBefore, old.groupStarts);
        shifted.groupHeaders = keptFrom(old.groupHeaders, groups);
        shifted.subgroupStarts = boxedStarts(subgroups, subgroupsBefore, old.subgroupStarts);
        shifted.subgroupHeaders = keptFrom(old.subgroupHeaders, subgroups);
        shifted.groupDurations = old.groupDurations.count == groupCount ? keptFrom(old.groupDurations, groups) : @[];
    }
    applied.shifted = std::make_shared<const GroupLayout>(std::move(shifted));
    return applied;
}

std::optional<TrackPatch> trackPatchFor(const std::vector<const PlaylistDelta *> &deltas, size_t oldCount) {
    PatchRuns runs(oldCount);
    size_t count = oldCount;
    std::vector<PatchRuns::Cut> cuts;
    // In the list, and sorted and apart from the cut before it.
    const auto fits = [&](const IndexRange &range) {
        return range.begin <= range.end && range.end <= count && (cuts.empty() || cuts.back().end <= range.begin);
    };
    for (const PlaylistDelta *delta : deltas) {
        if (delta->replaceAll || delta->emptied) return std::nullopt;
        for (const PlaylistEdit &edit : delta->edits) {
            if (edit.oldCount != count) return std::nullopt;
            cuts.clear();
            switch (edit.kind) {
                case PlaylistEdit::Insert:
                    if (edit.ranges.size() != 1 || edit.ranges[0].begin > count ||
                        edit.newCount != count + lengthOf(edit.ranges[0])) {
                        return std::nullopt;
                    }
                    cuts.push_back({edit.ranges[0].begin, edit.ranges[0].begin, lengthOf(edit.ranges[0])});
                    break;
                case PlaylistEdit::Remove: {
                    size_t removed = 0;
                    for (const IndexRange &range : edit.ranges) {
                        if (!fits(range)) return std::nullopt;
                        cuts.push_back({range.begin, range.end, 0});
                        removed += lengthOf(range);
                    }
                    if (edit.newCount != count - removed) return std::nullopt;
                    break;
                }
                case PlaylistEdit::Modify:
                case PlaylistEdit::Reorder:
                    // Other tracks in the same places, or the same ones in another order: read them again.
                    if (edit.newCount != count) return std::nullopt;
                    for (const IndexRange &range : edit.ranges) {
                        if (!fits(range)) return std::nullopt;
                        cuts.push_back({range.begin, range.end, lengthOf(range)});
                    }
                    break;
            }
            runs.replace(cuts);
            count = edit.newCount;
        }
        // A delta with no edits says nothing of its count.
        if (!delta->edits.empty() && delta->newCount != count) return std::nullopt;
    }
    TrackPatch patch;
    patch.oldCount = oldCount;
    patch.newCount = count;
    patch.runs = runs.runs();
    return patch;
}

std::vector<PatchCheck> patchCheckPlaces(const TrackPatch &patch) {
    std::vector<PatchCheck> checks;
    if (patch.runs.empty() || patch.newCount == 0) return checks;
    // Where each run starts in the list after.
    std::vector<size_t> starts;
    starts.reserve(patch.runs.size());
    size_t at = 0;
    for (const TrackPatch::Run &run : patch.runs) {
        starts.push_back(at);
        at += run.count;
    }
    if (at != patch.newCount) return checks;  // not a patch for this list: nothing to vouch for
    const auto add = [&](size_t run, size_t now) {
        const TrackPatch::Run &r = patch.runs[run];
        if (r.kept && now >= starts[run] && now < starts[run] + r.count) checks.push_back({now, r.from + (now - starts[run])});
    };
    // A place the edits changed is where one run meets the next: something taken, or a removal between two kept runs.
    const size_t edges = patch.runs.size() - 1;
    const size_t looked = std::min(edges, kPatchCheckEdges);
    for (size_t k = 0; k < looked; k++) {
        const size_t edge = looked == edges ? k + 1 : 1 + (looked > 1 ? k * (edges - 1) / (looked - 1) : 0);
        for (size_t n = 1; n <= kPatchCheckNeighbours; n++) {
            if (starts[edge] >= n) add(edge - 1, starts[edge] - n);
            add(edge, starts[edge] + n - 1);
        }
    }
    // Across the list, by its runs.
    size_t run = 0;
    for (size_t k = 0; k < kPatchCheckSpread; k++) {
        const size_t now = (patch.newCount - 1) * k / (kPatchCheckSpread - 1);
        while (run + 1 < patch.runs.size() && starts[run + 1] <= now) run++;
        add(run, now);
    }
    std::sort(checks.begin(), checks.end(), [](const PatchCheck &a, const PatchCheck &b) { return a.now < b.now; });
    checks.erase(std::unique(checks.begin(), checks.end(), [](const PatchCheck &a, const PatchCheck &b) { return a.now == b.now; }),
                 checks.end());
    return checks;
}

bool reaches(const IndexRange &dirty, size_t begin, size_t end) {
    if (begin >= end) return true;
    const size_t widenedBegin = dirty.begin > 0 ? dirty.begin - 1 : 0;
    return dirty.end + 1 > begin && widenedBegin < end;
}

size_t translateIndex(const std::vector<const PlaylistDelta *> &deltas, size_t index) {
    for (const PlaylistDelta *delta : deltas) index = delta->translateIndex(index);
    return index;
}

RefreshPlan planRefresh(const GroupLayout &shown, const std::optional<IndexRange> &shownDirty,
                        const std::vector<const PlaylistDelta *> &deltas) {
    if (shown.groupStarts.count == 0) return RefreshPlan();

    bool edited = false;
    GroupLayoutPtr layout = std::make_shared<const GroupLayout>(shown);
    std::optional<IndexRange> dirty = shownDirty;
    for (const PlaylistDelta *delta : deltas) {
        AppliedDelta applied = applyDelta(*layout, *delta, dirty);
        if (!applied.shifted) return RefreshPlan();
        edited = edited || !delta->edits.empty();
        layout = std::move(applied.shifted);
        dirty = applied.dirty;
    }
    if (layout->groupStarts.count == 0) return RefreshPlan();

    RefreshPlan plan;
    plan.shifted = layout;
    if (!edited) {
        plan.kind = RefreshPlan::Unchanged;
        plan.dirty = dirty;
    } else if (!shown.isFull()) {
        plan.kind = RefreshPlan::ShiftWindow;
    } else {
        plan.kind = RefreshPlan::Span;
        plan.dirty = dirty;
        plan.reads = dirty ? spanReadBound(*layout, *dirty) : 0;
    }
    return plan;
}

}  // namespace simplaylist
