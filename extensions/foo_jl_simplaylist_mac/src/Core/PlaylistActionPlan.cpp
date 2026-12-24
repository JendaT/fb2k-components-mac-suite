//
//  PlaylistActionPlan.cpp
//  foo_simplaylist_mac
//
//  See PlaylistActionPlan.h, whose top says where each rule comes from and
//  what asks it. planRemoval, lockAllows, decideQueueReplay, planLocalDrop
//  and resolveInsertion are the rules the code had; planImportInsert is B4c's
//  new rule. All are wired.
//

#include "PlaylistActionPlan.h"

#include <algorithm>

namespace simplaylist {

RemovalPlan planRemoval(size_t itemCount, const std::vector<size_t> &sortedIndices) {
    RemovalPlan plan;

    // The removal mask, from the selection's in-range entries only.
    std::vector<char> mask(itemCount, 0);
    for (size_t index : sortedIndices) {
        if (index < itemCount && !mask[index]) {
            mask[index] = 1;
            plan.removed++;
        }
    }

    // The selection can be stale relative to the playlist: out-of-range entries
    // are dropped above, so every count comes from what is in the mask.
    if (plan.removed == 0) return plan;

    for (size_t i = 0; i < itemCount;) {
        if (!mask[i]) {
            i++;
            continue;
        }
        size_t end = i + 1;
        while (end < itemCount && mask[end]) end++;
        plan.runs.push_back(IndexRange{i, end});
        i = end;
    }

    // Focus goes to the item after the last selected one, or the one before the
    // first selected one if there is nothing after. The last selected entry is
    // taken from the whole selection, stale entries included, then clamped.
    const auto [firstIt, lastIt] = std::minmax_element(sortedIndices.begin(), sortedIndices.end());
    size_t lastSelected = *lastIt;
    const size_t firstSelected = *firstIt;
    if (lastSelected >= itemCount) lastSelected = itemCount - 1;
    const size_t newItemCount = itemCount - plan.removed;

    if (newItemCount > 0) {
        // After the removal the item after lastSelected moves down by the number of
        // items removed before it.
        size_t removedBeforeLast = 0;
        for (size_t i = 0; i < lastSelected; i++) {
            if (mask[i]) removedBeforeLast++;
        }
        size_t newFocus;
        if (lastSelected + 1 < itemCount) {
            // There is an item after: it moves to this position.
            newFocus = lastSelected - removedBeforeLast;
        } else if (firstSelected > 0) {
            // No item after: the item before the first selected one. Nothing before
            // it is removed, so its position stays.
            newFocus = firstSelected - 1;
        } else {
            // The selection starts at the first item: the first remaining item.
            newFocus = 0;
        }
        // Clamp to the valid range.
        if (newFocus >= newItemCount) newFocus = newItemCount - 1;
        plan.focus = newFocus;
    }
    return plan;
}

bool lockAllows(uint32_t mask, LockFilter filter) {
    return (mask & static_cast<uint32_t>(filter)) == 0;
}

LocalDropAction planLocalDrop(bool wantsMove, bool samePlaylist, uint32_t destMask, bool sourceProtected,
                              bool destinationProtected) {
    if (!wantsMove) return LocalDropAction::Insert;
    if (!samePlaylist) {
        return sourceProtected || destinationProtected ? LocalDropAction::Insert : LocalDropAction::InsertThenRemove;
    }
    return lockAllows(destMask, LockFilter::Reorder) ? LocalDropAction::Reorder : LocalDropAction::Nothing;
}

QueueReplay decideQueueReplay(bool playlistValid, bool itemValid, bool sameTrack) {
    return (playlistValid && itemValid && sameTrack) ? QueueReplay::AtSavedPlace : QueueReplay::ByTrack;
}

size_t resolveInsertion(InsertionPoint at, size_t countNow) {
    return (at && *at < countNow) ? *at : countNow;
}

std::optional<size_t> planImportInsert(InsertionPoint at, size_t countNow, uint32_t lockMask) {
    if (!lockAllows(lockMask, LockFilter::Add)) return std::nullopt;
    return resolveInsertion(at, countNow);
}

}  // namespace simplaylist
