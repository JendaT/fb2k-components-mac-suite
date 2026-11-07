//
//  PlaylistViewportSession.h
//  foo_simplaylist_mac
//
//  What opening a playlist means for the viewport: is it a switch, what becomes of the outgoing
//  position, and where the incoming playlist lands. All of that is decided before detection
//  starts, so the order detection finishes in can't change the answer (M2).
//
//  A skeleton so far. It decides and keeps state, and whoever holds it does the work: S22 moves the
//  commit and the controller's state in here. Until then only the tables hold one
//  (Tests/PlaylistViewportSessionTests.mm), and the controller shares what's outside the class:
//  classifyOpen, restoreIntentFor, what a window reads and the second run's rule.
//
//  No SDK here. Main thread only.
//

#pragma once

#include "PlaylistHost.h"
#include "PlaylistRef.h"
#include "ScrollAnchorCodec.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <unordered_map>

namespace simplaylist {

// Where a playlist lands once it opens. Consumed once. "Established" means there is none: the
// viewport then shows the user's position, and only then may an anchor be taken from it.
struct RestoreIntent {
    enum Kind {
        Center,         // Focus Playing Now
        Anchor,         // the saved position: index and offset
        FocusFallback,  // first visit: center the focus, or the first track if there's none
    };
    PlaylistRef ref;
    Kind kind = FocusFallback;
    size_t index = 0;
    double offset = 0;
};

// Where a list lands. A center beats an anchor, which beats the focus, which beats the first track. All
// of them are clamped to what the list has now, and an anchor past the end has lost its offset with its
// row. A list with no items has nowhere to land.
std::optional<RestoreIntent> restoreIntentFor(const PlaylistRef &ref, size_t count, std::optional<size_t> center,
                                              const std::optional<ScrollAnchor> &anchor, std::optional<size_t> focus);

// What a window reads around the track a list lands on (DetectionCore.h). Back far enough that when the
// target is the first of its group, the group before it comes in: its padding and art can show above.
inline constexpr size_t kWindowTracksBefore = 64;
// A first load runs at the placeholder's 300 pt, before the host has sized the panel, so what's below the
// target is at least this, or the screen's height, whichever is taller.
inline constexpr double kWindowFloorPoints = 1200;
size_t windowTracksAfter(double viewportHeight, double screenHeight, double rowHeight);

// Whether an open needs its landing applied once more on the next turn, by the frame it then has. An open
// lands before its first draw, so that's only for a panel still to get its real frame: it has no window yet.
// A first frame taller than the real one stops short of an anchor near the end, and the real frame keeps
// that top (speed design 8, table v). A center has been spent, and it would fall back to the saved anchor.
// That panel's first draw comes before this run. So in that corner, and on a cold start with no saved position
// and a focus, which centres on the placeholder's clip height until then, what's first drawn isn't where it stays.
bool openNeedsSecondRun(bool switching, bool centered, bool frameIsReal);

// What the active playlist being looked at again means for the one on screen.
struct OpenTransition {
    bool firstLoad = false;     // nothing was on screen
    bool switching = false;     // another playlist is active
    bool keepOutgoing = false;  // the one on screen may still have its position kept
};

// A switch during a drag is the drag hovering a tab: the viewport may hold a mid-drag autoscroll,
// which isn't a position. A refresh during a drag is the drop landing, and that viewport is the
// one to keep. A playlist that's gone has nothing to keep.
OpenTransition classifyOpen(const std::optional<PlaylistRef> &current, const std::optional<PlaylistRef> &active,
                            bool currentExists, bool dragSession);

// Positions that outlast the session. Writes may land later than they're made, so what this
// answers can be older than what the session holds.
class AnchorStore {
public:
    virtual ~AnchorStore() = default;
    virtual std::optional<ScrollAnchor> load(const PlaylistRef &ref) = 0;
    virtual void save(const PlaylistRef &ref, const ScrollAnchor &anchor) = 0;
};

struct OpenPlan {
    OpenTransition transition;
    std::optional<PlaylistRef> outgoing;
    std::optional<PlaylistRef> incoming;
    bool captureViewport = false;  // the outgoing viewport is a position: keepAnchor what it shows
    bool persistOutgoing = false;  // then persistAnchor the outgoing one
};

class PlaylistViewportSession {
public:
    PlaylistViewportSession(PlaylistHost &host, AnchorStore &anchors) : m_host(host), m_anchors(anchors) {}

    const std::optional<PlaylistRef> &current() const { return m_current; }
    const std::optional<RestoreIntent> &intent() const { return m_intent; }
    bool established() const { return !m_intent.has_value(); }

    // Takes the active playlist as current and decides its intent. A pending center beats a saved
    // anchor, which beats the focus. Any pending intent for the outgoing playlist dies with it. A
    // same-playlist refresh keeps an intent still waiting. A playlist with no items has nothing to
    // land on, so no intent. Any detection in flight is stale from here on.
    OpenPlan planOpen(bool dragSession);

    // Focus Playing Now: at once if it's the current playlist, otherwise when that one opens.
    void requestCenter(const PlaylistRef &ref, size_t index);

    // The intent has been applied to geometry that will last.
    void intentApplied() { m_intent.reset(); }

    // The position held for a playlist. In memory wins, because a write to the store can still be
    // on its way; the store only seeds a playlist not seen yet.
    std::optional<ScrollAnchor> anchorFor(const PlaylistRef &ref);
    void keepAnchor(const PlaylistRef &ref, const ScrollAnchor &anchor);

    // Writes through what's held for this playlist, if anything is.
    void persistAnchor(const PlaylistRef &ref);
    // For the one on screen: what the viewport shows, unless an intent is still waiting and the
    // viewport isn't a position yet. Then what's held stands.
    void persistCurrent(const std::optional<ScrollAnchor> &viewport);

    // A detection run answers for what was current when it began, and for nothing after the next
    // planOpen or the next run.
    uint64_t beginDetection() { return ++m_detection; }
    bool detectionIsCurrent(uint64_t token) const { return token == m_detection; }

private:
    struct PendingCenter {
        PlaylistRef ref;
        size_t index;
    };

    std::optional<RestoreIntent> makeIntent(const PlaylistRef &ref);

    PlaylistHost &m_host;
    AnchorStore &m_anchors;
    std::optional<PlaylistRef> m_current;
    std::optional<RestoreIntent> m_intent;
    std::optional<PendingCenter> m_pendingCenter;
    std::unordered_map<PlaylistRef, ScrollAnchor, PlaylistRefHash> m_held;
    uint64_t m_detection = 0;
};

}  // namespace simplaylist
