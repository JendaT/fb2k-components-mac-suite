//
//  PlaylistViewportSession.h
//  foo_simplaylist_mac
//
//  A panel's list: which playlist it shows, the groups up for it, and where its viewport lands. It opens
//  the panel's playlist (first load, switch, a change of identity in set-changed), commits a window and its
//  correction, applies a flush's deltas and the metadb's changed tracks (S20), and decides what's captured
//  and re-anchored around each commit (speed design, step 9). Where a list lands is decided before
//  detection starts, so the order detection finishes in can't change it (M2).
//
//  The panel's playlist is target(): the active one, unless a PlaylistTarget is set (p7-design 3.1, D205),
//  which names the playlist whichever one is active. With none set every read is the host's activePlaylist(),
//  as before the seam.
//
//  While the scroller's knob is held, what detection sends back waits for the live scroll's end, and is taken
//  then with the viewport captured then (S23, speed design 5, "While the knob is held"): a knob maps where it
//  is to an absolute y, and a correction under it would throw the viewport. What's waiting counts as still on
//  its way, so whatever would cancel it out cancels it waiting, and the release flushes what the callbacks noted
//  before taking it, as an answer's hop does (S19). An edit isn't held back: every row is read from
//  the host by its index, so the rows can't lag its list (the flush-first rule, S19), and what the edit starts
//  waits like any other answer. A switch, a settings change and Focus Playing Now are the user's, and go at once.
//
//  It works through what the panel gives it: the host (PlaylistHost), detection (LayoutDetector), the
//  stores for positions and layouts, and the controller's side, which keeps the clip view, the view and
//  the SDK calls: ViewportProbe, LayoutSink and PanelHooks. Tests/PlaylistViewportSessionTests.mm drives
//  this class with fakes for all of them.
//
//  No SDK here. Main thread only.
//

#pragma once

#include "simplaylist/DetectionCore.h"
#include "GroupCacheStore.h"
#include "simplaylist/GroupLayout.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "simplaylist/PlaylistDelta.h"
#include "simplaylist/PlaylistHost.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/PlaylistTarget.h"
#include "CoreNames.h"
#include "simplaylist/ScrollAnchorCodec.h"

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace simplaylist {

// Where a list lands once it opens. "Established" means there is none waiting: the viewport then shows
// the user's position, and only then may an anchor be taken from it.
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

// Lists of playlists switched away from that a session keeps, newest first (E1): a clean switch back to one takes it again,
// so the first edit there patches it rather than copying the whole list.
inline constexpr size_t kParkedLists = 4;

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

// What the panel's playlist being looked at again means for the one on screen.
struct OpenTransition {
    bool firstLoad = false;     // nothing was on screen
    bool switching = false;     // the panel's playlist is another one
    bool keepOutgoing = false;  // the one on screen may still have its position kept
};

// A switch during a drag is the drag hovering a tab: the viewport may hold a mid-drag autoscroll,
// which isn't a position. A refresh during a drag is the drop landing, and that viewport is the
// one to keep. A playlist that's gone has nothing to keep. dragSession is a panel that follows the
// active playlist's: a bound panel doesn't switch when a hover activates a tab.
OpenTransition classifyOpen(const std::optional<PlaylistRef> &current, const std::optional<PlaylistRef> &active,
                            bool currentExists, bool dragSession);

// How far a correction moved its anchor's track on screen (D21): from offsetBefore, the anchor's offset as captured
// against the layout before, to offsetAfter, that track's offset after it (ViewportProbe::offsetOf). In 1/100 px,
// positive downwards: a row whose top was 5 px below the viewport's top (offset -5) and is now 7 px below it (offset -7)
// moved 200. 0 when it held. kAnchorDriftNoRow if the track has no row after.
//
// Which correction it was: anchor_drift's b, OpenPathTimers.h's CorrectionKind, which has the same numbers.
enum class Correction : int32_t {
    Window = 1,      // the whole list corrected a window
    Validation = 2,  // validation found other groups than those up
    Span = 3,        // an edit's or a tag change's span, off main
    InlineSpan = 4,  // a tag change's span read on main, in answer to its lookup
};
inline constexpr int32_t kAnchorDriftNoRow = INT32_MIN;
inline int32_t anchorDriftCentipixels(double offsetBefore, std::optional<double> offsetAfter) {
    if (!offsetAfter) return kAnchorDriftNoRow;
    return (int32_t)std::lround((offsetBefore - *offsetAfter) * 100);
}

// Positions that outlast the session. Writes may land later than they're made, so what this
// answers can be older than what the session holds.
class AnchorStore {
public:
    virtual ~AnchorStore() = default;
    virtual std::optional<ScrollAnchor> load(const PlaylistRef &ref) = 0;
    virtual void save(const PlaylistRef &ref, const ScrollAnchor &anchor) = 0;
};

// The process's layout cache (Integration/LayoutCache.h): GroupCacheStore's calls an open makes, and the
// metadb epoch they go by. Shared by every panel.
class LayoutStore {
public:
    virtual ~LayoutStore() = default;
    virtual std::optional<GroupCacheStore::Hit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount,
                                                       uint64_t epoch) = 0;
    virtual std::optional<double> staleAverageGroupSize(const PlaylistRef &ref) = 0;
    virtual void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) = 0;
    virtual void saveIfNeeded(const PlaylistRef &ref) = 0;
    virtual uint64_t markSequence() = 0;
    // GroupCacheStore::markedSince: an item event has changed the playlist's list since markSequence() said sequence.
    virtual bool markedSince(const PlaylistRef &ref, uint64_t sequence) = 0;
    virtual uint64_t metadbEpoch() = 0;
};

// The scroll view, through the controller's clip view.
class ViewportProbe {
public:
    virtual ~ViewportProbe() = default;
    // The first track in view, and the pixels from the viewport's top down to its row's top: negative with a
    // header or padding above it in view. None with nothing to anchor to.
    virtual std::optional<ScrollAnchor> capture() = 0;
    // That track's row top that many pixels below the viewport's top, clamped to the document.
    virtual void apply(const ScrollAnchor &anchor) = 0;
    // That track's row in the middle of the viewport, clamped. Its own call and not an anchor, so the
    // arithmetic stays the row rect's.
    virtual void center(size_t index) = 0;
    // What a window's reach goes by.
    virtual double viewportHeight() = 0;
    virtual double screenHeight() = 0;
    virtual double rowHeight() = 0;
    // A drag session from or over this panel is under way, read as an open starts.
    virtual bool isDragSession() = 0;
    // The view has a window, so its frame is the host's and not the placeholder's.
    virtual bool frameIsReal() = 0;
    // The scroller's knob is held (S23). A knob maps where it is to an absolute y, so a layout that changed under it
    // would throw the viewport at its next drag event. A gesture or a wheel scrolls by deltas, and isn't this.
    virtual bool isKnobHeld() = 0;
    // That track's offset as capture() would give it if it were the first in view: the pixels from the viewport's top
    // down to its row's top. None with no row for it. Asked once at each correction, for its drift (D21): the probe's
    // anchor_drift and the session's Counts.
    virtual std::optional<double> offsetOf(size_t index) = 0;
};

// The rows, through the view.
class LayoutSink {
public:
    virtual ~LayoutSink() = default;
    // The rows raw makes under the panel's settings, with estimatedK tracks to an estimated group, once: the
    // frame is right when this returns. groupsChanged: other groups, not the same ones under other settings,
    // so what goes by group index goes.
    virtual void push(const GroupLayout &raw, size_t estimatedK, bool groupsChanged) = 0;
    // The headers' durations, from raw. After the push of its groups, as the view numbers its groups with any
    // estimated ones in.
    virtual void pushDurations(const GroupLayout &raw) = 0;
    virtual void reload() = 0;
    virtual void redraw() = 0;
    // The view's groups, estimated ones included. Only for timers.
    virtual size_t groupCount() = 0;
};

// What the panel does on its side of an open or an edit, in the order the session calls them: the view's
// caches by row, the host's selection, focus and playing row, the art plan, the background builder.
class PanelHooks {
public:
    virtual ~PanelHooks() = default;
    // The spec the panel's settings give now.
    virtual GroupSpec groupSpec() = 0;
    // An open is about to begin, before anything reads a position (D19).
    virtual void openWillBegin() = 0;
    // An open has begun, for the panel's playlist (the active one, unless a target names another): rows may name
    // other tracks from here on.
    virtual void openBegan(const std::optional<PlaylistRef> &active) = 0;
    // The open is a switch: what was asked for the outgoing playlist is no use now.
    virtual void leftPlaylist() = 0;
    // Anything kept by row or playlist index may name other tracks now.
    virtual void rowsMayHaveMoved() = 0;
    // The playlist on screen from here on, none included, before the open reads the group spec or anything derives.
    // switching: the open is a switch (classifyOpen), a panel's first open included; false for a refresh of the playlist
    // on screen and for none. A switch is where the panel adopts the incoming playlist's display style (display-profiles
    // design A.4 case b); a refresh keeps what it shows.
    virtual void showing(const std::optional<PlaylistRef> &ref, bool switching) = 0;
    // The open has its rows and has landed: selection, focus and the playing row from the host.
    virtual void landed() = 0;
    // A restore has run: the position is final, so art can be asked for.
    virtual void restoreEnded() = 0;
    // On the next turn, secondRun(target).
    virtual void scheduleSecondRun(const PlaylistRef &target) = 0;
    // Another playlist was active and has been opened, from a host event or a flush: a focus pushed in left, the
    // playlist on screen before, or in the one opened means nothing now, and selection tracking follows. Only for a
    // panel that follows the active playlist.
    virtual void activeOpened(const std::optional<PlaylistRef> &left) = 0;
    // An edit's layout is up: what every edit's refresh does after it, as an open's tail does.
    virtual void editFinished() = 0;
    // Changed tracks are at these positions in tracks, none empty. byTrack: no edit has dropped every
    // decoration since they changed, so only theirs need to go.
    virtual void tracksChanged(const TrackList &tracks, const std::vector<IndexRange> &positions, bool byTrack) = 0;
    // What the host's callbacks have noted and not flushed yet goes to every panel now, this one among them
    // (SimPlaylistCallbackManager::flushPendingNow): the flush-first rule (S19), before what waited for the knob.
    virtual void flushNoted() = 0;
    // An answer has begun waiting for the knob (S23). The live scroll's end may never come, as when a gesture's ended or
    // momentum events don't reach the scroll view, so the panel watches for itself while anything waits and calls
    // knobMayHaveBeenReleased. Asked again only after what waited has been taken.
    virtual void watchKnobRelease() = 0;
};

class PlaylistViewportSession {
public:
    // What's out off main for the panel, one at a time: a new job cancels the one before it.
    enum class Job {
        None,
        Continuation,  // the whole list, to correct a window
        Validation,    // the whole list, to check what's up
        Span,          // what an edit touched, with a shifted layout up (S20)
    };

    // What the session did, for the tables and for a look at a panel.
    struct Counts {
        int opens = 0;
        int edits = 0;          // flushes applied to the list on screen without opening it again (S20)
        int inlineSpans = 0;    // spans read on main
        int asyncSpans = 0;     // spans too long for that, the shifted layout up meanwhile
        int findsDropped = 0;   // lookups answered after an open, or after the list was let go of
        int corrections = 0;    // detection answers that changed what's up
        int layoutWrites = 0;   // full layouts put in the store with their position
        int knobWaits = 0;      // answers that came back while the knob was held, and waited for its release (S23)
        int jobsFailed = 0;     // jobs whose worker threw, with no answer (FX5)
        int findsFailed = 0;    // and lookups
        int ownWindows = 0;     // opens for the panel's own reorder that opened a window where the groups stayed (P9-8)
        RefreshPlan::Kind lastPlan = RefreshPlan::Redetect;  // what the last grouped edit came to
        // Corrections that held the viewport to an anchor, and the last one's drift, what anchor_drift marks (D21):
        // anchorDriftCentipixels, which correction, and whether it waited for the knob.
        int drifts = 0;
        int32_t lastDrift = 0;
        Correction lastDriftKind = Correction::Window;
        bool lastDriftWaited = false;
    };

    PlaylistViewportSession(PlaylistHost &host, AnchorStore &anchors, LayoutStore &layouts, LayoutDetector &detector,
                            ViewportProbe &probe, LayoutSink &sink, PanelHooks &hooks);
    PlaylistViewportSession(const PlaylistViewportSession &) = delete;
    PlaylistViewportSession &operator=(const PlaylistViewportSession &) = delete;

    // --- What the panel asks ---

    // The playlist this panel shows (D205): the target's, set before the first open and not owned, or with none, which
    // is the default, the active playlist. Main thread.
    void setTarget(PlaylistTarget *target) { m_target = target; }
    // What the panel's playlist is now: the target's resolve(), or the host's activePlaylist() with no target.
    std::optional<PlaylistRef> target();
    // No target: the panel shows the active playlist, as every panel did before the seam.
    bool followsActive() const { return m_target == nullptr; }
    // Whether the panel takes a selection or focus change the host reported in ref (D207, p7-design 3.2). bound: the
    // bound callback's, in a playlist a bound panel shows while another was active. Otherwise the panels' own
    // callback's, in the playlist active then, ref nullopt while no bound panel shows a playlist, as only a bound panel
    // reads it. A panel that follows the active playlist takes every one of its own callback's, as every panel did
    // before, and none of the bound callback's; a bound panel takes either only in the playlist on screen.
    bool takesChangeIn(const std::optional<PlaylistRef> &ref, bool bound) const {
        if (followsActive()) return !bound;
        return ref && ref == m_current;
    }

    // The panel's playlist, opened: a switch if it's another one, otherwise a refresh of the one on screen.
    // captureAnchor false keeps what's held for the playlist on screen: the caller took it before the viewport
    // stopped being the user's position.
    void open(bool captureAnchor = true);
    // The panel's playlist, opened if it isn't the one on screen: a switch, or a set change that made another one
    // active or took the target's away. Both events come here, so whichever comes first opens it and the other finds
    // nothing to do. Lists kept for playlists that are gone are let go of here too, whatever's on screen. The one on
    // screen is opened again, as a refresh, if the store has marked it since the session last heard every change to it:
    // the host switched away and back before this ran, with an edit to it in between that no callback noted
    // (m_heardMarks). activeOpened only for a panel that follows the active playlist. True when it opened, either way: the
    // host's undo and redo of the active playlist reach a panel on it like that, two switches and no item event (D303), so
    // the controller ends a header sort's mark on it (SortMarkKeeper::noteOpened).
    bool openIfDifferent();
    // One flush of the host's item and metadb callbacks (PlaylistCallbacks.mm). If the panel's playlist is another
    // one by now, this is that switch, so it doesn't matter whether this or the switch's own event comes first.
    // Otherwise the list's deltas are applied where they can be (S20), only what they can't build on opens the
    // list again, and the metadb's tracks are looked for off main. changedTracks is null with no metadb note. A panel
    // with a target that names no playlist and nothing on screen does nothing (K9). Notes that name only other lists
    // open the list again only in a panel that follows the active playlist, and only for unflagged ones: a bound
    // delta is another panel's (D207).
    void applyChanges(const PlaylistChanges &changes, const ChangedTracksPtr &changedTracks);
    // Focus Playing Now. True when that playlist isn't on screen: the caller makes it active, and it opens
    // centred there. Otherwise it's centred at once.
    bool requestCenter(const PlaylistRef &ref, size_t index);
    // An open's second landing, on the next turn, if it's still waiting for it.
    void secondRun(const PlaylistRef &target);
    // A settings change: the anchor before anything moves, then, once the view has the new settings, what the
    // change's classes (SimPlaylistSettings.h) need. viewportResized: the clip view's height changed with it.
    std::optional<ScrollAnchor> beginSettingsChange();
    void endSettingsChange(const std::optional<ScrollAnchor> &anchor, unsigned classes, bool viewportResized);
    // The panel's own reorder of ref is about to happen (p9-design P9-8, P9-D15): a header sort's reorder, or Cmd+Z or Undo
    // Sort while its mark is live and its sort made the undo point (N4). Armed by the controller right before the host call
    // and cleared by it right after the flush that follows, whatever that flush did. If that flush opens ref again with
    // the whole list's groups up and the count kept, which would keep the old groups up until validation, it opens a window
    // instead, landing where the row on top was before the edit, so the first draw shows the new groups (Map 2 option c).
    // Until that window's correction lands it stands for the groups P9-7 kept: a flush that opens ref again with the count
    // kept, armed or not (a second Cmd+Z, Redo), lands where the row on top was too, as the kept groups showed it. So does
    // an armed flush with any window already up. Every other path is today's: a narrow reorder's span, a count that
    // changed, a window no own reorder opened. Any open takes the mark, a switch among them, and so does the end of any
    // flush (applyChanges), so it never outlives one. Other panels on the same playlist, other components' sorts,
    // Randomize, Reverse, the Sort submenu and Redo are never armed.
    void expectOwnReorder(const PlaylistRef &ref) { m_ownReorder = ref; }
    void clearOwnReorder() {
        m_ownReorder.reset();
        m_ownReorderAnchor.reset();
    }
    bool ownReorderExpected() const { return m_ownReorder.has_value(); }
    // For on_quit: the position of the playlist on screen, stored.
    void persistForQuit();
    // A running job looks at this between chunks, and one still queued as it starts. Its answer is never
    // taken after it.
    void cancelDetection();
    // For on_quit, after the saves: the list and the lookups hold the host's handles. An answer still to come
    // finds nothing to go by, and one waiting for the knob goes.
    void releaseForQuit();
    // The live scroll has ended (NSScrollViewDidEndLiveScrollNotification): what came back while the knob was held
    // is taken now, in the order it came, each capturing the viewport then (S23). What the callbacks noted meanwhile
    // is flushed first, as at every other way in an answer has, so an edit lands before anything that waited and
    // cancels a job's answer as it would one still out. With nothing waiting, nothing.
    void liveScrollEnded();
    // The panel's watch while anything waits (watchKnobRelease): if the knob no longer reads as held, the live scroll's
    // end was lost or is late, and what waited is taken as at that end. With the knob held, or nothing waiting, nothing.
    void knobMayHaveBeenReleased();

    // --- What the panel reads ---

    const std::optional<PlaylistRef> &current() const { return m_current; }
    // The groups as detection produced them, the model of record. The view holds what the settings make of
    // it, which can't stand in for it. Never null.
    const GroupLayout &raw() const { return *m_raw; }
    size_t estimatedK() const { return m_estimatedK; }
    const std::optional<IndexRange> &rawDirty() const { return m_rawDirty; }
    uint64_t rawEpoch() const { return m_rawEpoch; }
    uint64_t rawMarks() const { return m_rawMarks; }
    Job job() const { return m_job; }
    // The viewport reflects the user's position: a restore has run, or there was nothing to restore.
    bool established() const { return m_established; }
    // A restore is still to run, so this is the wrong place in the list, and its art isn't what's wanted.
    bool restorePending() const { return m_restoreRef.has_value(); }
    // The position this playlist would open at: the one held, else its stored one.
    std::optional<ScrollAnchor> anchorFor(const PlaylistRef &ref);
    // No job out, no window up and no lookup of changed tracks out (N1).
    bool idleForBackgroundBuild() const;
    // A job of the panel's is out, or a lookup of changed tracks. One whose answer waits for the knob counts.
    bool workPending() const;
    // An answer came back while the knob was held, and waits for liveScrollEnded.
    bool knobWaiting() const { return !m_waiting.empty(); }
    const Counts &counts() const { return m_counts; }
    // Lists kept for playlists switched away from (E1).
    size_t parkedLists() const { return m_parked.size(); }
    void resetCounts() { m_counts = Counts(); }

private:
    // A lookup of where the metadb's changed tracks are in the list on screen, kept on main while it's off it,
    // and how things stood when the tracks changed, which is when the flush that brought them began.
    struct PendingFind {
        ChangedTracksPtr changed;
        uint64_t tracksGeneration = 0;  // the list it looks in: an answer about another is asked again
        uint64_t openGeneration = 0;    // an open since then read the list after the change
        uint64_t jobsBefore = 0;        // a job started since then reads after it too
        uint64_t windowsBefore = 0;     // and so does a window read since then
        uint64_t editsBefore = 0;       // an edit's refresh since then has dropped every decoration by track
    };
    // A list kept for a playlist switched away from, with the store's mark sequence when it was taken (E1).
    struct Parked {
        PlaylistRef ref;
        TrackListPtr tracks;
        uint64_t marks = 0;
    };
    // Focus Playing Now across a switch.
    struct PendingCenter {
        PlaylistRef ref;
        size_t index;
    };
    // An answer that came back while the knob was held (S23), kept as if it were still on its way: a job's keeps its
    // job counted as out, and goes when that job would be cancelled; a lookup's keeps the lookup out, and goes
    // through its own checks when it's taken. take is the answer's routine, with what it came with.
    struct Waiting {
        bool job;
        std::function<void()> take;
    };

    std::optional<ScrollAnchor> heldAnchor(const PlaylistRef &ref) const;
    std::optional<RestoreIntent> landingFor(const PlaylistRef &ref, size_t count);
    void restoreBeforeFirstDraw(const PlaylistRef &ref);
    void performRestore();
    void redetectKeeping(const std::optional<ScrollAnchor> &anchor);

    void applyRawLayout(const GroupLayout &layout, size_t estimatedK = 0, std::optional<IndexRange> dirty = std::nullopt);
    void setTracks(TrackListPtr tracks);
    uint64_t marksOf(const TrackListPtr &tracks) const;
    TrackListPtr takeTracks();
    void park(const PlaylistRef &ref, TrackListPtr tracks, uint64_t marks);
    void dropParkedOfRemoved();
    std::optional<Parked> unpark(const PlaylistRef &ref);
    void takeParked(Parked parked, size_t itemCount);
    TrackListPtr takeTracksAfter(const std::vector<const PlaylistDelta *> &deltas);

    bool openCached(const PlaylistRef &ref, size_t itemCount, const GroupSpec &spec, int32_t *outFreshness,
                    std::optional<Parked> &arriving);
    bool showsFullLayout(size_t itemCount, const GroupSpec &spec) const;
    bool ownWindowUp() const;
    void openWindow(const PlaylistRef &ref, size_t itemCount, const GroupSpec &spec);
    void startContinuation(TrackListPtr tracks, const PlaylistRef &ref, size_t itemCount);
    void continuationDidFinish(const GroupLayoutPtr &full, const PlaylistRef &ref, size_t itemCount, uint64_t epoch,
                               uint64_t marks);
    void validate();
    void validateWith(TrackListPtr tracks, const PlaylistRef &ref, bool finishingSync);
    void validationDidFinish(const GroupLayoutPtr &detected, const PlaylistRef &ref, bool finishingSync, uint64_t epoch,
                             uint64_t marks);

    void persistPosition(const PlaylistRef &ref);
    void storeFullLayout(const PlaylistRef &ref);
    void putLayout(const PlaylistRef &ref);

    void applyEdits(const std::vector<const PlaylistDelta *> &deltas, bool waitingForTracks);
    std::optional<ScrollAnchor> holdPositionThrough(const std::vector<const PlaylistDelta *> &deltas);
    void commitEditedLayout(const GroupLayout &layout, size_t estimatedK, std::optional<IndexRange> dirty,
                            const std::optional<ScrollAnchor> &held);
    size_t spanReadsOver(const GroupLayout &shifted, IndexRange dirty, size_t count);
    bool detectSpanOver(const GroupLayoutPtr &shifted, IndexRange dirty, TrackListPtr tracks,
                        const std::optional<ScrollAnchor> &held);
    void markDrift(const ScrollAnchor &anchor, Correction kind);
    void spanDidFinish(const GroupLayoutPtr &result, const PlaylistRef &ref, uint64_t marks);
    LayoutDetector::Failed jobFailure();
    void jobFailed();
    void finishEdit();

    void takeOrWait(bool job, std::function<void()> take);

    void findChangedTracks(PendingFind find);
    void changedTracksFound(const std::vector<IndexRange> &positions, uint64_t request);
    void changedTracksFailed(uint64_t request);
    void sendWaitingFind();
    void tracksFoundAt(const std::vector<IndexRange> &positions, const PendingFind &find);
    void groupsChangedAt(const std::vector<IndexRange> &positions, const PendingFind &find);

    PlaylistHost &m_host;
    AnchorStore &m_anchors;
    LayoutStore &m_layouts;
    LayoutDetector &m_detector;
    ViewportProbe &m_probe;
    LayoutSink &m_sink;
    PanelHooks &m_hooks;
    // The playlist a bound panel shows, not owned; null for a panel that follows the active playlist (D205).
    PlaylistTarget *m_target = nullptr;

    // The playlist on screen, by identity. Its number can come to mean another playlist.
    std::optional<PlaylistRef> m_current;
    // Positions by playlist, pixel-exact so switching away and back lands on the identical position. What's
    // held wins over the store, whose writes can still be on their way; the store only seeds a playlist.
    std::unordered_map<PlaylistRef, ScrollAnchor, PlaylistRefHash> m_held;
    // The playlist with a restore still to run: an open sets it and its restore clears it, inline, or on the
    // next turn for the second run.
    std::optional<PlaylistRef> m_restoreRef;
    std::optional<PendingCenter> m_pendingCenter;
    // Gates what's taken from the viewport, so a viewport before its restore never overwrites a good anchor. A
    // panel with nothing open has nothing waiting: nothing reads this until an open, and a switch clears it.
    bool m_established = true;

    GroupLayoutPtr m_raw;
    // Tracks to an estimated group while a window's up. It stays with the window, as a new K would renumber
    // the groups a badge and a duration go by. 0 with anything else up, a window that read the whole list among
    // them (applyRawLayout), which the background builder's idle test goes by.
    size_t m_estimatedK = 0;
    // What m_raw still has to read, in its positions, when it's a layout applyDelta shifted and its span is off
    // main (S20), or the whole list when a refresh kept the groups up for validation to check. Such a layout is
    // never cached: inside this its groups are what's left of the old ones.
    std::optional<IndexRange> m_rawDirty;
    // The metadb epoch m_raw is known right at (S21): the one a full detection or validation of it was asked
    // for at, or the one a clean hit was clean at, kept through the spans built on it, as they read only what
    // they touched. kNoMetadbEpoch for anything else. What a put stamps the store's entry with.
    uint64_t m_rawEpoch = kNoMetadbEpoch;
    // The store's mark sequence when the list m_raw went by was taken: a continuation's or a validation's, a
    // span's own, as every mark on the list on screen since its base came to it as an edit, or the sequence a
    // clean hit was opened at. 0 for anything else. What a put carries, so a mark after that read stays.
    uint64_t m_rawMarks = 0;
    // The list on screen as an open or a flush last took it, for what reads it next, or as a clean open took back the
    // one it was left with (E1). Null when nothing has needed one since the last open. An edit's flush makes the next
    // from it (takeTracksAfter), so it's always the list as it was before the flush's deltas. Let go of at quit, as it
    // holds the host's handles.
    TrackListPtr m_tracks;
    uint64_t m_tracksGeneration = 0;  // moves whenever m_tracks is taken again
    uint64_t m_tracksMarks = 0;       // the store's mark sequence when it was taken, 0 with none
    // The store's mark sequence when the session last heard every change to the playlist on screen: at an open, which
    // reads it after them all, and at each flush of item events it applies, as every item event on the active playlist is
    // noted as well as marked. A mark on it since then that no flush has brought is an edit made while the host had
    // another playlist active, which openIfDifferent opens the list again for (FX5).
    uint64_t m_heardMarks = 0;
    // The lists of playlists switched away from, newest first, at most kParkedLists: each is the list as it was when the
    // panel left it, as every edit while it was on screen took it again. A clean switch back takes its own again if
    // nothing has marked the playlist since it was taken, which is when an item event could have changed it, so an edit
    // there patches it (E1). They hold the host's handles, so they go at quit, and when the playlist is gone: at the
    // set change that removed it, whichever playlist is on screen (openIfDifferent). A fingerprinted one also holds its
    // location hashes, so 16 bytes a track.
    std::vector<Parked> m_parked;
    Job m_job = Job::None;
    // Counts a lookup's answer goes by: opens, jobs started, windows read, edits' refreshes.
    uint64_t m_openGeneration = 0;
    uint64_t m_jobsStarted = 0;
    uint64_t m_windowsRead = 0;
    uint64_t m_editRefreshes = 0;
    // The one lookup out, and its number: an answer with another is ignored. It holds the changed tracks, which
    // the worker's answer mustn't. Notes while it's out join m_findNext, one set with how things stood at the
    // newest of them, which goes when the one out comes back, or with it if it's sent back to a list taken again.
    // So a burst of flushes while one is out costs two lookups in all. The waiting set is m_findNext's alone, so each
    // note is merged into it in place (PlaylistHost::mergeChangedTracks). An open lets go of m_findNext, as it read
    // the list after every note so far.
    std::optional<PendingFind> m_findOut;
    uint64_t m_findRequest = 0;
    std::optional<PendingFind> m_findNext;
    // What came back while the knob was held, in the order it came: at most a job's answer, as each job starts after
    // the one before is cancelled, and a lookup's, as the next lookup goes only once the one out has answered.
    std::vector<Waiting> m_waiting;
    bool m_takingWaiting = false;  // liveScrollEnded is taking them: a correction's drift says it waited

    // The panel's own reorder on its way (expectOwnReorder), and the position the edit's flush took before moving it through
    // the deltas, which an undo's clear-and-add sends to the first track (M4): where its window lands, as the row on top
    // stays on top while the groups are kept. Kept too for a replaceAll while an own window is up (ownWindowUp). Both taken
    // by the next open and dropped at the end of every flush.
    std::optional<PlaylistRef> m_ownReorder;
    std::optional<ScrollAnchor> m_ownReorderAnchor;
    // The window open() put up where P9-7 kept the whole list's groups (ownWindowUp), which stands for them until its
    // correction lands. Weak: it's only compared with what's up.
    std::weak_ptr<const GroupLayout> m_ownWindow;

    Counts m_counts;
    // What an answer on its way checks before it reaches this object, which a closed panel has destroyed.
    std::shared_ptr<char> m_alive;
};

}  // namespace simplaylist
