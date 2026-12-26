//
//  BrowserHistory.h
//  foo_simplaylist_mac
//
//  What Back in the Browser goes back to (unified-search design S52): the screens the Browser held before, newest last, at
//  most kBrowserHistoryMax of them. A screen is the tracks themselves with the router's origin, so going back asks no source
//  and no network, and a sorted or edited list comes back as it was left.
//
//  - Before a Show, keepsCurrent says whether the screen it replaces becomes an entry. Not a fill while typing (S43) that
//    another fill replaces within kTypedScreenStandsMs, nor a screen shown again as it is, nor an empty Browser.
//  - After the Show was written, push takes that screen and shown notes the new one. A Show the router refused calls neither.
//  - target is where Back goes: the newest entry. After the host's undo of a Show the Browser holds the newest entry's
//    tracks already, so an entry with the same set is then passed over, unless there is no other.
//  - wentTo, once the entry is written back: it and everything newer go. There is no Forward.
//
//  Not seen: a change of the Browser that isn't a Show of SimPlaylist's. An edit or a sort is part of its screen, and a
//  Finder open that replaces the tracks of an active Browser makes no entry: the next Show keeps what that left.
//
//  A set (ShowHold.h) is none where the list is too long to hash on main (fb2k/BrowsingVerbs.h's kInlineSetTracks), and then
//  counts as different from any other.
//
//  User: fb2k/BrowsingVerbs.cpp, which has the one history of the process. No SDK. Tested by tests/BrowserHistoryTests.cpp.
//

#pragma once

#include "ShowHold.h"
#include "common/PlayRouterCore.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Who asked for a Show: the user, or Instant's settle as they typed (S43).
enum class ShowBy { Asked, Typing };

inline constexpr size_t kBrowserHistoryMax = 20;
// A fill that stood this long was there to be read, so the next one keeps it.
inline constexpr uint64_t kTypedScreenStandsMs = 3000;

template <class Tracks>
struct BrowserScreen {
    Tracks tracks;                // in the order on screen
    std::optional<TrackSet> set;
    router::Origin origin;     // without its text fields when not intact, as they name another list
    bool intact = false;          // the Browser still held its Show's tracks, in any order
    std::optional<size_t> focus;  // the focused track's place
};

template <class Tracks>
class BrowserHistory {
public:
    // Whether the screen a Show is about to replace becomes an entry. incoming and incomingEntity: the Show's set and its
    // origin's entity. Reads of the Browser, each called only when its answer is needed, in this order:
    //   bool intact();                   as BrowserScreen's; for a typed screen first, before any other read
    //   size_t count();                  its tracks
    //   std::string entity();            its origin's; empty for none
    //   std::optional<TrackSet> set();   may read every track
    template <class Reads>
    bool keepsCurrent(ShowBy by, const std::optional<TrackSet> &incoming, const std::string &incomingEntity, uint64_t nowMs,
                      Reads &current) const {
        if (by == ShowBy::Typing && m_by == ShowBy::Typing && nowMs - m_shownAtMs < kTypedScreenStandsMs && current.intact()) {
            return false;
        }
        if (current.count() == 0) return false;
        if (!incoming || !current.intact() || current.entity() != incomingEntity) return true;
        const std::optional<TrackSet> set = current.set();
        return !set || !(*set == *incoming);
    }

    void push(BrowserScreen<Tracks> screen) {
        if (m_entries.size() == kBrowserHistoryMax) m_entries.erase(m_entries.begin());
        m_entries.push_back(std::move(screen));
    }
    void shown(ShowBy by, uint64_t nowMs) {
        m_by = by;
        m_shownAtMs = nowMs;
    }

    // Where Back goes; null with no entry. current is the Browser's set, read only when it isn't intact. The pointer holds
    // until the next change here.
    const BrowserScreen<Tracks> *target(const std::optional<TrackSet> &current, bool currentIntact) const {
        if (m_entries.empty()) return nullptr;
        if (!currentIntact && current) {
            for (size_t i = m_entries.size(); i > 0; i--) {
                const std::optional<TrackSet> &set = m_entries[i - 1].set;
                if (!set || !(*set == *current)) return &m_entries[i - 1];
            }
        }
        return &m_entries.back();
    }
    // entry is target's. The screen that is back was asked for, so a fill keeps it however soon it comes.
    void wentTo(const BrowserScreen<Tracks> *entry) {
        m_entries.erase(m_entries.begin() + (entry - m_entries.data()), m_entries.end());
        m_by = ShowBy::Asked;
    }

    bool empty() const { return m_entries.empty(); }
    size_t size() const { return m_entries.size(); }
    void clear() {
        m_entries.clear();
        m_by = ShowBy::Asked;
    }

private:
    std::vector<BrowserScreen<Tracks>> m_entries;
    ShowBy m_by = ShowBy::Asked;  // the screen the Browser has now
    uint64_t m_shownAtMs = 0;
};

JL_COMPONENT_END
