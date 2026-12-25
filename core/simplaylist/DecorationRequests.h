//
//  DecorationRequests.h
//  foo_simplaylist_mac
//
//  What is being asked of the row decorator providers (shared/jl_decorator_api.h), and which answers still count.
//  DecorationCache.h holds the answers. Main thread, but for FirstAnswers.
//

#pragma once

#include "DecorationCache.h"

#include <unordered_set>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Answers are kept for at most this many distinct handles; beyond it the cache starts over, and the next draw asks for the
// visible screen again. Keeps it from growing without end across huge playlists.
inline constexpr size_t kMaxDecoratedHandles = 20000;

// A group's provider call gets at most this many of its tracks: they're looked up on main, so a huge group (a degenerate
// grouping scheme) must not stall the draw. The cut is part of the API's contract; the first track is always among them.
inline constexpr size_t kMaxGroupMembersAsked = 64;

class DecorationRequests {
public:
    // Bumped whenever answers on their way may be stale. A batch keeps the number from when it was asked and is dropped if it
    // has moved: it would otherwise store answers from before the change as settled, never asked again, and could key them by
    // handles nobody holds any more, whose addresses another track may have by then.
    uint64_t generation() const { return m_generation; }

    // False: it's being asked already.
    bool ask(uintptr_t handle) { return m_handles.insert(handle).second; }
    bool askGroup(int64_t group) { return m_groups.insert(group).second; }
    bool isAskingGroup(int64_t group) const { return m_groups.contains(group); }

    // An answer is back, or the batch is dropped. True: it still counts. Either way its rows may be asked again.
    bool answered(const std::vector<uintptr_t> &handles, uint64_t askedAt) {
        for (const uintptr_t handle : handles) m_handles.erase(handle);
        return askedAt == m_generation;
    }
    bool groupAnswered(int64_t group, uint64_t askedAt) {
        m_groups.erase(group);
        return askedAt == m_generation;
    }

    // Tags or a provider's state changed, or the cache started over.
    void answersChanged() { m_generation++; }
    // The playlist's content or its groups changed: a group's number may be another group's now. Handles out keep their
    // marks until their batch is back.
    void groupsChanged() {
        m_groups.clear();
        m_generation++;
    }

private:
    std::unordered_set<uintptr_t> m_handles;
    std::unordered_set<int64_t> m_groups;
    uint64_t m_generation = 0;
};

// Several providers' answers for one batch: for each track the first that has a visible effect and isn't pending, by a
// provider that will answer later. A track with none gets an empty decoration, so it isn't asked again.
class FirstAnswers {
public:
    explicit FirstAnswers(size_t count) : m_merged(count), m_taken(count, false) {}

    size_t count() const { return m_merged.size(); }
    void add(size_t track, bool pending, RowDecorationData answer) {
        if (m_taken[track] || pending || answer.isEmpty()) return;
        m_merged[track] = std::move(answer);
        m_taken[track] = true;
    }
    const std::vector<RowDecorationData> &merged() const { return m_merged; }

private:
    std::vector<RowDecorationData> m_merged;
    std::vector<bool> m_taken;
};

JL_COMPONENT_END
