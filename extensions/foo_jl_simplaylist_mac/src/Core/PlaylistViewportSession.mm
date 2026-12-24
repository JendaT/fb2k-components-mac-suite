//
//  PlaylistViewportSession.mm
//  foo_simplaylist_mac
//
//  See PlaylistViewportSession.h. Moved from SimPlaylistController.mm in S22 with its timers, which keep
//  their names and what they time.
//

#include "PlaylistViewportSession.h"

#include "OpenPathTimers.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "CoreNames.h"

#include <algorithm>
#include <cmath>
#include <utility>

namespace simplaylist {

#if SIMPLAYLIST_PROBE
static_assert((int32_t)Correction::Window == spl_probe::correction_window &&
                  (int32_t)Correction::Validation == spl_probe::correction_validation &&
                  (int32_t)Correction::Span == spl_probe::correction_span &&
                  (int32_t)Correction::InlineSpan == spl_probe::correction_span_inline,
              "anchor_drift's b is the session's Correction");
#endif

std::optional<RestoreIntent> restoreIntentFor(const PlaylistRef &ref, size_t count, std::optional<size_t> center,
                                              const std::optional<ScrollAnchor> &anchor, std::optional<size_t> focus) {
    if (count == 0) return std::nullopt;

    RestoreIntent intent;
    intent.ref = ref;
    if (center) {
        intent.kind = RestoreIntent::Center;
        intent.index = std::min(*center, count - 1);
        return intent;
    }
    if (anchor) {
        intent.kind = RestoreIntent::Anchor;
        // Tracks may have gone since it was saved. The offset belonged to a row that isn't there.
        if (anchor->index >= count) {
            intent.index = count - 1;
        } else {
            intent.index = anchor->index;
            intent.offset = anchor->offset;
        }
        return intent;
    }
    intent.kind = RestoreIntent::FocusFallback;
    intent.index = (focus && *focus < count) ? *focus : 0;
    return intent;
}

size_t windowTracksAfter(double viewportHeight, double screenHeight, double rowHeight) {
    if (!(rowHeight > 0)) rowHeight = 1;
    const double points = std::max({viewportHeight * 2, screenHeight, kWindowFloorPoints});
    return (size_t)std::ceil(points / rowHeight);
}

bool openNeedsSecondRun(bool switching, bool centered, bool frameIsReal) {
    return switching && !centered && !frameIsReal;
}

OpenTransition classifyOpen(const std::optional<PlaylistRef> &current, const std::optional<PlaylistRef> &active,
                            bool currentExists, bool dragSession) {
    OpenTransition transition;
    transition.firstLoad = !current.has_value();
    transition.switching = active.has_value() && active != current;
    const bool dragSwitch = transition.switching && dragSession;
    transition.keepOutgoing = !transition.firstLoad && currentExists && !dragSwitch;
    return transition;
}

PlaylistViewportSession::PlaylistViewportSession(PlaylistHost &host, AnchorStore &anchors, LayoutStore &layouts,
                                                 LayoutDetector &detector, ViewportProbe &probe, LayoutSink &sink,
                                                 PanelHooks &hooks)
    : m_host(host),
      m_anchors(anchors),
      m_layouts(layouts),
      m_detector(detector),
      m_probe(probe),
      m_sink(sink),
      m_hooks(hooks),
      m_raw(std::make_shared<const GroupLayout>()),
      m_alive(std::make_shared<char>(0)) {}

// =============================================================================
// OPENING
// =============================================================================

std::optional<PlaylistRef> PlaylistViewportSession::target() {
    return m_target ? m_target->resolve() : m_host.activePlaylist();
}

void PlaylistViewportSession::open(bool captureAnchor) {
    m_hooks.openWillBegin();
    SPL_SCOPE(rebuild);
    m_counts.opens++;
    // The panel's own reorder (P9-8): this open takes the mark, whatever path it goes, a switch's included.
    const std::optional<PlaylistRef> ownReorder = std::exchange(m_ownReorder, std::nullopt);
    const std::optional<ScrollAnchor> ownReorderAnchor = std::exchange(m_ownReorderAnchor, std::nullopt);
    // Whatever's on screen after this is read after every item event so far (openIfDifferent).
    m_heardMarks = m_layouts.markSequence();
    // The list held for the playlist on screen, kept if this is a switch away from it.
    TrackListPtr leaving = m_tracks;
    const uint64_t leavingMarks = m_tracksMarks;
    // Whatever path follows takes the list again if it reads it, and reads the metadb after any change a
    // lookup still out was asked about.
    setTracks(nullptr);
    m_openGeneration++;
    m_findNext.reset();
    // What goes up from here isn't known right at any epoch, or past any mark, until the path it takes says so.
    m_rawEpoch = kNoMetadbEpoch;
    m_rawMarks = 0;
    // The active playlist, or the one the target names (D205).
    const std::optional<PlaylistRef> targetRef = target();
    // Every change to a playlist comes through here or applyEdits, and a correction through neither, as it
    // changes no track.
    m_hooks.openBegan(targetRef);

    // A switch or a refresh of the same playlist. Numbers can't tell: a removal can give the next playlist the
    // same one. A hover's switch is the active playlist's: a bound panel keeps its outgoing position through a drag.
    const bool currentExists = m_current && m_host.exists(*m_current);
    const OpenTransition transition =
        classifyOpen(m_current, targetRef, currentExists, m_probe.isDragSession() && followsActive());
    const bool switching = transition.switching;

    // Gone for good: a restored or duplicated playlist gets a new GUID.
    if (m_current && !currentExists) {
        m_held.erase(*m_current);
        m_parked.erase(std::remove_if(m_parked.begin(), m_parked.end(), [&](const Parked &p) { return p.ref == *m_current; }),
                       m_parked.end());
    }
    // Its list, whatever the viewport is: a clean switch back takes it again (takeParked).
    if (switching && currentExists && leaving) park(*m_current, std::move(leaving), leavingMarks);

    // The outgoing anchor, for a switch and for a same-playlist refresh alike, so a refresh doesn't jump.
    //
    // During a drag it's skipped only on a switch: hovering over another playlist mid-drag makes it active,
    // and the outgoing viewport may hold a mid-drag autoscroll, which isn't a position. A same-playlist refresh
    // during a drag is the drop landing: the drag session is still on then, as AppKit ends it after
    // performDragOperation, with the reorder's callbacks already queued on main. The viewport at the drop is
    // the position to keep, and without it a window's restore would jump back to the one from before the drag.
    //
    // Skipped too when the playlist on screen has been removed: its viewport is nobody's position now.
    if (transition.keepOutgoing) {
        SPL_BEGIN(out_save);
        // Only a viewport that's the user's position, never one before its restore.
        if (m_established && captureAnchor) {
            if (const std::optional<ScrollAnchor> anchor = m_probe.capture()) m_held[*m_current] = *anchor;
        }
        // The outgoing position and layout, whatever the gate above said. The layout goes off main, if it has
        // changed since its last save.
        if (switching) {
            persistPosition(*m_current);
            m_layouts.saveIfNeeded(*m_current);
        }
        SPL_END(out_save, (int32_t)m_sink.groupCount());
    }

    // A same-playlist refresh keeps the established flag: the viewport is untouched, so it's still the user's.
    if (switching) {
        m_established = false;
        // A restore still waiting on the outgoing playlist dies with it, and so does a center aimed elsewhere.
        m_restoreRef.reset();
        if (m_pendingCenter && m_pendingCenter->ref != *targetRef) m_pendingCenter.reset();
        m_hooks.leftPlaylist();
    }

    // Without this, a switch to an ungrouped or empty playlist, which starts nothing of its own, would let a
    // stale answer put old groups up over it.
    cancelDetection();
    m_hooks.rowsMayHaveMoved();

    if (!targetRef) {
        applyRawLayout(flatLayout(0));
        m_current.reset();
        m_hooks.showing(std::nullopt, switching);
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    m_current = targetRef;
    m_hooks.showing(targetRef, switching);
    const size_t itemCount = m_host.itemCount(*targetRef);
    // The list kept from when it was left, for a clean open to take back. Out of what's kept whatever the path, so on
    // any other it goes as this open ends (E1).
    std::optional<Parked> arriving = switching ? unpark(*targetRef) : std::nullopt;

    // Cold start or first visit this session: the anchor is seeded from its own row, which ungrouped playlists
    // have too and a deleted layout file doesn't take. What's held wins.
    if (!heldAnchor(*targetRef)) {
        SPL_BEGIN(anchor_load);
        const std::optional<ScrollAnchor> persisted = m_anchors.load(*targetRef);
        SPL_END(anchor_load);
        if (persisted) m_held[*targetRef] = *persisted;
    }

    if (itemCount == 0) {
        // Nothing to restore, so the viewport is the user's from here on. Otherwise only a restore sets this, and an
        // ungrouped list filled while on screen never has one: it would keep no position when it's left (D57).
        m_established = true;
        applyRawLayout(flatLayout(0));
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    const GroupSpec spec = m_hooks.groupSpec();
    // Read before anything lands: a landing spends it.
    const bool wantsPendingCenter = m_pendingCenter && m_pendingCenter->ref == *targetRef;

    if (spec.grouped()) {
        // The cache is for opening a playlist, cold start included. A refresh of the one on screen never goes
        // near it: what's on screen is at least as new as the file, and sorts, reorders and tag edits keep the
        // item count, so an entry would pass its checks and put the pre-change layout back.
        bool cacheHit = false;
        if (switching) {
            int32_t freshness = 0;
            SPL_BEGIN(cache);
            cacheHit = openCached(*targetRef, itemCount, spec, &freshness, arriving);
            SPL_END(cache, cacheHit ? 1 : 0, freshness);
        }

        // The panel's own reorder of this playlist (P9-8, P9-D15), armed by the controller for this flush.
        const bool ownReorderHere = !switching && ownReorder && *ownReorder == *targetRef;
        if (cacheHit) {
            // Usable now, and validation is on its way.
            restoreBeforeFirstDraw(*targetRef);
        } else if (!switching && showsFullLayout(itemCount, spec) && !ownReorderHere) {
            // Same list length, same spec, with the whole list's groups up. They stay until validation says
            // otherwise, so no window and nothing detected on main. Since S20 only an edit applyDelta can't build
            // on gets here, a sort or another replaceAll that kept the count, and shows the old groups until then.
            // They're all still to read meanwhile: an edit's span built on them would pass the fingerprint for
            // the list as it is, so nothing is cached.
            m_rawDirty = IndexRange{0, itemCount};
            validate();
        } else {
            // The panel's own sort, or its undo, where the old groups would have stayed: a window instead, so the first draw
            // has the new groups around where it lands (Map 2 option c).
            const bool ownWindow = ownReorderHere && showsFullLayout(itemCount, spec);
            // With the count kept: the panel's own reorder, a window already up or not, or any edit while a window one
            // opened is up, which stands for the groups P9-7 kept until its correction lands. What opens here does too.
            const bool inPlaceOfKeptGroups = !switching && m_raw->itemCount == itemCount &&
                                             m_raw->specKey == spec.key() && (ownReorderHere || ownWindowUp());
            if (ownWindow) m_counts.ownWindows++;
            // It lands on the row that was on top before the edit, at its offset, as the kept groups would have shown it:
            // the same tracks in another order keep their places' count, and an undo's or a redo's clear-and-add would
            // otherwise send it to the first track (M4). holdPositionThrough keeps that row only for the own reorder
            // and for a replaceAll; any other edit lands where it moved the row, as on the kept groups' span.
            if (inPlaceOfKeptGroups && ownReorderAnchor) m_held[*targetRef] = *ownReorderAnchor;
            openWindow(*targetRef, itemCount, spec);
            if (inPlaceOfKeptGroups) {
                m_ownWindow = m_raw;
            } else {
                m_ownWindow.reset();
            }
        }
    } else {
        applyRawLayout(flatLayout(itemCount));
        SPL_DETECTED_UPTO(itemCount);
        SPL_MARK(groups_complete, spl_probe::complete_ungrouped);
        if (switching) restoreBeforeFirstDraw(*targetRef);
    }

    m_hooks.landed();
    SPL_BEGIN(reload);
    m_sink.reload();
    SPL_END(reload);

    // Every path above has landed, so a draw from here on is at the right rows. A panel still to get its real
    // frame goes once more on the next turn. Until then a draw there asks for no art, which that run does. A
    // refresh keeps its viewport.
    if (openNeedsSecondRun(switching, wantsPendingCenter, m_probe.frameIsReal())) {
        m_restoreRef = targetRef;
        m_hooks.scheduleSecondRun(*targetRef);
    }
}

bool PlaylistViewportSession::openIfDifferent() {
    // A set change comes here, a removal among them, whichever playlist is on screen: what's kept for one that's gone goes
    // now, not at quit. The open below drops the one on screen's if it went.
    dropParkedOfRemoved();
    if (target() == m_current) {
        // The playlist on screen, marked since the session last heard every change to it: an item event no flush brought.
        // Every item event on the active playlist is noted as well as marked, and the handler's flush came first, so this
        // one was made while the host had another playlist active, and it switched back before this handler ran: nothing
        // here saw it go. The list held and the groups up are from before that event, and with the count kept nothing else
        // would see it (FX5). So the list is opened again as a refresh, as for an edit that can't be built on: taken again
        // and validated with the groups kept, or a window if the count moved. The host's undo and redo of the active
        // playlist come this way: two switches, and the clear and add heard by no item callback of the panels' (D303).
        if (!m_current || !m_layouts.markedSince(*m_current, m_heardMarks)) return false;
        open();
        return true;
    }
    const std::optional<PlaylistRef> left = m_current;
    open();
    if (followsActive()) m_hooks.activeOpened(left);
    return true;
}

void PlaylistViewportSession::secondRun(const PlaylistRef &target) {
    // Only if it's still the same playlist and it still needs it.
    if (m_restoreRef != target || m_current != target) return;
    SPL_BEGIN(restore_deferred);
    performRestore();
    SPL_END(restore_deferred);
}

bool PlaylistViewportSession::requestCenter(const PlaylistRef &ref, size_t index) {
    if (m_current != ref) {
        // Once that playlist has opened, ahead of its saved anchor.
        m_pendingCenter = PendingCenter{ref, index};
        return true;
    }
    m_probe.center(index);
    return false;
}

std::optional<ScrollAnchor> PlaylistViewportSession::heldAnchor(const PlaylistRef &ref) const {
    const auto held = m_held.find(ref);
    return held == m_held.end() ? std::nullopt : std::optional<ScrollAnchor>(held->second);
}

std::optional<ScrollAnchor> PlaylistViewportSession::anchorFor(const PlaylistRef &ref) {
    if (const std::optional<ScrollAnchor> held = heldAnchor(ref)) return held;
    return m_anchors.load(ref);
}

// Where this playlist lands, going by what's held for it now. The focus is the host's, as the view doesn't
// have this playlist's yet on the way in.
std::optional<RestoreIntent> PlaylistViewportSession::landingFor(const PlaylistRef &ref, size_t count) {
    std::optional<size_t> center;
    if (m_pendingCenter && m_pendingCenter->ref == ref) center = m_pendingCenter->index;
    return restoreIntentFor(ref, count, center, heldAnchor(ref), m_host.focusItem(ref));
}

// The layout is up, so no draw has to see the list anywhere but where it lands.
void PlaylistViewportSession::restoreBeforeFirstDraw(const PlaylistRef &ref) {
    m_restoreRef = ref;
    SPL_BEGIN(open_restore);
    performRestore();
    SPL_END(open_restore);
}

void PlaylistViewportSession::performRestore() {
    if (!m_restoreRef) return;

    // Focus Playing Now takes priority over the anchor, and a center is used once. One aimed elsewhere (the
    // user switched elsewhere first) goes too.
    const std::optional<RestoreIntent> landing = landingFor(*m_restoreRef, m_raw->itemCount);
    m_pendingCenter.reset();
    if (landing && landing->kind == RestoreIntent::Anchor) {
        m_probe.apply(ScrollAnchor{landing->index, landing->offset});
    } else if (landing) {
        // A center, or a first visit: the focus, or with none the first track, which is the top.
        m_probe.center(landing->index);
    }

    // The viewport now reflects the user's position, so anchors may be taken from it.
    m_restoreRef.reset();
    m_established = true;
    m_hooks.restoreEnded();
}

std::optional<ScrollAnchor> PlaylistViewportSession::beginSettingsChange() {
    // Row heights and padding are about to move under the viewport, and its pixel offset read through new
    // geometry names the wrong track.
    return m_probe.capture();
}

void PlaylistViewportSession::endSettingsChange(const std::optional<ScrollAnchor> &anchor, unsigned classes,
                                                bool viewportResized) {
    if (classes & kGrouping) {
        redetectKeeping(anchor);
        return;
    }
    // Raw hasn't changed, so what's detecting or waiting to restore carries on: it lands through the new policy.
    if (classes & kLayout) m_sink.push(*m_raw, m_estimatedK, false);
    if (anchor && ((classes & kLayout) || viewportResized)) m_probe.apply(*anchor);
}

// The groups themselves change, so this is the one settings path with detection in it.
void PlaylistViewportSession::redetectKeeping(const std::optional<ScrollAnchor> &anchor) {
    // The anchor is the playlist's, and a restore lands on it after the open.
    const std::optional<PlaylistRef> anchoredRef = m_current;
    if (anchor && anchoredRef) {
        m_held[*anchoredRef] = *anchor;
        m_restoreRef = anchoredRef;
    }

    // It would capture its own anchor from the moved viewport, over this one.
    open(!anchor);

    // A window has restored it. The ungrouped path leaves a same-playlist refresh's viewport where it is, at a
    // pixel offset that now shows other tracks. If the open switched playlists, it has landed on its own.
    if (anchor && anchoredRef && m_current == anchoredRef && m_restoreRef == anchoredRef) performRestore();
}

void PlaylistViewportSession::cancelDetection() {
    m_detector.cancelAll();
    m_job = Job::None;
    // A job's answer waiting for the knob goes, as one still out would.
    m_waiting.erase(std::remove_if(m_waiting.begin(), m_waiting.end(), [](const Waiting &w) { return w.job; }), m_waiting.end());
}

void PlaylistViewportSession::releaseForQuit() {
    setTracks(nullptr);
    m_parked.clear();
    m_findOut.reset();
    m_findNext.reset();
    // A lookup's answer waiting for the knob: with nothing out it has nothing to go by. A job's went with the cancel
    // before this, as one still out would at quit (table w), so the position stored is the live viewport's.
    m_waiting.clear();
}

// =============================================================================
// THE KNOB (S23)
// =============================================================================

// An answer, taken now unless the knob is held. Every answer comes through here, a job's from GroupDetectionService's
// hop and a lookup's from findTracksAsync's, after the flush that hop takes first.
void PlaylistViewportSession::takeOrWait(bool job, std::function<void()> take) {
    if (!m_probe.isKnobHeld()) {
        take();
        return;
    }
    m_counts.knobWaits++;
    SPL_MARK(knob_wait, job ? 1 : 2);
    const bool first = m_waiting.empty();
    m_waiting.push_back(Waiting{job, std::move(take)});
    // The release is looked for without relying on the live scroll's end coming (knobMayHaveBeenReleased).
    if (first) m_hooks.watchKnobRelease();
}

// In the order they came. One can cancel the other: a lookup that reaches a window opens it again, which drops a job's
// answer still waiting, as it would one still out. Each runs its own routine, which captures the viewport now.
void PlaylistViewportSession::liveScrollEnded() {
    if (m_waiting.empty()) return;
    // The flush-first rule (S19), as an answer's hop has it: what waited is about the list as it was when it was asked,
    // and an edit the host has made since may have its flush still queued. Without this the live scroll's end was the
    // one place an answer landed ahead of it. The flush applies the edit, which cancels a job's answer waiting here,
    // and a lookup's then finds the list taken again and is asked again.
    m_hooks.flushNoted();
    struct Taking {
        bool &flag;
        explicit Taking(bool &f) : flag(f) { flag = true; }
        ~Taking() { flag = false; }
    } taking(m_takingWaiting);
    while (!m_waiting.empty()) {
        const std::function<void()> take = std::move(m_waiting.front().take);
        m_waiting.erase(m_waiting.begin());
        take();
    }
}

// A live scroll whose end never comes leaves the knob test reading held whenever the button is down: a row's click or
// drag would then hold answers back until some later live scroll on this panel ended. The panel's watch comes here
// while anything waits, and once the knob doesn't read held, what waited is taken, once, as at the live scroll's end.
void PlaylistViewportSession::knobMayHaveBeenReleased() {
    if (m_waiting.empty() || m_probe.isKnobHeld()) return;
    liveScrollEnded();
}

bool PlaylistViewportSession::idleForBackgroundBuild() const {
    return m_job == Job::None && !m_findOut && !m_findNext && m_estimatedK == 0;
}

bool PlaylistViewportSession::workPending() const {
    return m_job != Job::None || m_findOut || m_findNext;
}

// Every time the list is taken again, so a lookup about the one before is asked again. The store is made here
// if it isn't yet, so every mark from this read on is kept.
void PlaylistViewportSession::setTracks(TrackListPtr tracks) {
    m_tracksMarks = tracks ? m_layouts.markSequence() : 0;
    m_tracks = std::move(tracks);
    m_tracksGeneration++;
}

// The mark sequence a job or a span reading this list goes by: m_tracks's, which every one of them reads, or 0,
// which clears no mark, for any other.
uint64_t PlaylistViewportSession::marksOf(const TrackListPtr &tracks) const {
    return tracks && tracks == m_tracks ? m_tracksMarks : 0;
}

// The list of a playlist switched away from, kept newest first, and the oldest let go of past kParkedLists (E1).
void PlaylistViewportSession::park(const PlaylistRef &ref, TrackListPtr tracks, uint64_t marks) {
    m_parked.erase(std::remove_if(m_parked.begin(), m_parked.end(), [&](const Parked &p) { return p.ref == ref; }),
                   m_parked.end());
    m_parked.insert(m_parked.begin(), Parked{ref, std::move(tracks), marks});
    if (m_parked.size() > kParkedLists) m_parked.pop_back();
}

// The lists kept for playlists that are gone, by GUID: a removed or a restored playlist has a new one, so it never comes
// back to take its list again, and the handles it holds would otherwise stay alive until quit (E1).
void PlaylistViewportSession::dropParkedOfRemoved() {
    m_parked.erase(std::remove_if(m_parked.begin(), m_parked.end(), [&](const Parked &p) { return !m_host.exists(p.ref); }),
                   m_parked.end());
}

// What's kept for this playlist, out of what's kept.
std::optional<PlaylistViewportSession::Parked> PlaylistViewportSession::unpark(const PlaylistRef &ref) {
    const auto parked = std::find_if(m_parked.begin(), m_parked.end(), [&](const Parked &p) { return p.ref == ref; });
    if (parked == m_parked.end()) return std::nullopt;
    Parked taken = std::move(*parked);
    m_parked.erase(parked);
    return taken;
}

// A clean switch back: the list it was left with is the playlist's still if nothing has marked it since that list was
// taken, as every item event marks it, so it's held again, and the first edit patches it (E1).
void PlaylistViewportSession::takeParked(Parked parked, size_t itemCount) {
    if (!parked.tracks || parked.tracks->count() != itemCount || m_layouts.markedSince(parked.ref, parked.marks)) return;
    setTracks(std::move(parked.tracks));
}

// The list as it is now, for what an edit or a lookup reads.
TrackListPtr PlaylistViewportSession::takeTracks() {
    SPL_BEGIN(delta_handles);
    setTracks(m_host.snapshot(*m_current));
    SPL_END(delta_handles, 0);
    return m_tracks;
}

// The list as it is now, for an edit, made from the one held, which is the list as it was before these deltas (E1):
// every flush with an edit to the list on screen takes it again here, lets go of it for flat rows, or opens the list
// again, which lets go of it too. The host moves what's kept over and reads only what the edits put in or changed,
// where it can. With none held, one it can't build on, or one that doesn't match the playlist where the host looks,
// the whole list, as takeTracks.
TrackListPtr PlaylistViewportSession::takeTracksAfter(const std::vector<const PlaylistDelta *> &deltas) {
    SPL_BEGIN(delta_handles);
    TrackListPtr previous = std::move(m_tracks);
    const std::optional<TrackPatch> patch = previous ? trackPatchFor(deltas, previous->count()) : std::nullopt;
    PatchOutcome outcome = PatchOutcome::Copied;
    TrackListPtr now = patch ? m_host.snapshotPatched(*m_current, std::move(previous), *patch, &outcome)
                             : m_host.snapshot(*m_current);
    setTracks(std::move(now));
    SPL_END(delta_handles, (int32_t)outcome);
    return m_tracks;
}

// The one way the groups change. What detection found becomes the model of record, and the view takes what the
// settings make of it. Group badges go by group index, which can now mean another group.
// dirty: the layout is one applyDelta shifted, with this still to read, and isn't to be cached.
// A full layout has nothing to estimate, whatever K it came with: a window that read the whole list, or one an edit
// shifted until it covers the list, has none, so m_estimatedK is 0 with every full layout up, and the paths that only
// swap in the same groups (validation's, a span's) keep it so.
void PlaylistViewportSession::applyRawLayout(const GroupLayout &layout, size_t estimatedK,
                                             std::optional<IndexRange> dirty) {
    m_raw = std::make_shared<const GroupLayout>(layout);
    m_estimatedK = layout.isFull() ? 0 : estimatedK;
    m_rawDirty = dirty;
    m_sink.push(*m_raw, m_estimatedK, true);
}

// A refresh can keep what's on screen only if it's what detection would be checking.
bool PlaylistViewportSession::showsFullLayout(size_t itemCount, const GroupSpec &spec) const {
    return m_raw->isFull() && m_raw->itemCount == itemCount && m_raw->specKey == spec.key();
}

// The window up is one open() put up where P9-7 kept the whole list's groups (P9-8), and its correction hasn't landed:
// any other layout since, that correction's included, is another object.
bool PlaylistViewportSession::ownWindowUp() const {
    return !m_raw->isFull() && m_ownWindow.lock() == m_raw;
}

// A hit: the file or the LRU has this spec and item count. It's up with its durations at once, with no detection
// on main. A clean one (S21) was put at the metadb epoch now and nothing has marked it since, so it goes up as it
// is: no list taken from the host, no fingerprint, no validation. It takes back the list it was left with, arriving,
// if that's still the playlist's (E1). Any other needs the tracks at its group starts where they were, and
// validation goes on off main for what the fingerprint can't see.
// *outFreshness: GroupCacheStore::Freshness, for the probe, left at 0 with no entry for this spec and count.
bool PlaylistViewportSession::openCached(const PlaylistRef &ref, size_t itemCount, const GroupSpec &spec,
                                         int32_t *outFreshness, std::optional<Parked> &arriving) {
    const uint64_t epoch = m_layouts.metadbEpoch();
    const std::optional<GroupCacheStore::Hit> hit = m_layouts.lookup(ref, spec.key(), itemCount, epoch);
    if (!hit) return false;
    *outFreshness = (int32_t)hit->freshness;

    if (hit->clean()) {
        SPL_BEGIN(cache_apply);
        applyRawLayout(*hit->layout);
        SPL_END(cache_apply);
        if (arriving) takeParked(std::move(*arriving), itemCount);
        m_rawEpoch = epoch;
        // Clean: nothing has marked it since the read its put went by, so it's right past every mark so far.
        m_rawMarks = m_layouts.markSequence();
        SPL_DETECTED_UPTO(itemCount);
        m_sink.pushDurations(*m_raw);
        m_restoreRef = ref;
        SPL_MARK(groups_complete, spl_probe::complete_clean);
        return true;
    }

    SPL_BEGIN(val_handles);
    TrackListPtr tracks = m_host.snapshot(ref);
    SPL_END(val_handles);
    setTracks(tracks);

    SPL_BEGIN(cache_valid);
    const uint64_t fingerprint = layoutFingerprint(hit->layout->groupStarts, itemCount, *tracks);
    SPL_END(cache_valid);
    if (fingerprint != hit->layout->fingerprint) return false;

    SPL_BEGIN(cache_apply);
    applyRawLayout(*hit->layout);
    SPL_END(cache_apply);
    SPL_DETECTED_UPTO(itemCount);

    m_sink.pushDurations(*m_raw);
    m_restoreRef = ref;
    validateWith(std::move(tracks), ref, false);
    return true;
}

// A miss: nothing saved fits this list. The groups around where it lands go up now, at a cost that doesn't depend
// on how deep that is, with estimated groups around them, and it lands there before its first draw, by the frame
// it has: see openNeedsSecondRun for a panel with no window yet. The whole list is detected off main, and
// continuationDidFinish takes that with the viewport held.
void PlaylistViewportSession::openWindow(const PlaylistRef &ref, size_t itemCount, const GroupSpec &spec) {
    SPL_BEGIN(sync);
    SPL_BEGIN(sync_handles);
    TrackListPtr tracks = m_host.snapshot(ref);
    SPL_END(sync_handles);
    setTracks(tracks);
    m_windowsRead++;

    const std::optional<RestoreIntent> landing = landingFor(ref, itemCount);
    const size_t after = windowTracksAfter(m_probe.viewportHeight(), m_probe.screenHeight(), m_probe.rowHeight());
    // With its compile and its read timed inside.
    const GroupLayoutPtr window =
        m_detector.detectWindowNow(tracks, spec, landing ? landing->index : 0, kWindowTracksBefore, after);
    const size_t estimatedK = estimateGroupSize(m_layouts.staleAverageGroupSize(ref), *window);

    SPL_BEGIN(sync_apply);
    applyRawLayout(*window, estimatedK);
    SPL_END(sync_apply);
    SPL_DETECTED_UPTO(window->detectedEnd);

    SPL_BEGIN(sync_restore);
    m_restoreRef = ref;
    performRestore();
    SPL_END(sync_restore);

    SPL_BEGIN(sync_dur);
    m_sink.pushDurations(*m_raw);
    SPL_END(sync_dur);
    m_sink.redraw();

    if (window->isFull()) {
        // Every group is up with its durations. What's left for the cache is what comes off main, and
        // validation does that on its way.
        validateWith(std::move(tracks), ref, true);
    } else {
        startContinuation(std::move(tracks), ref, itemCount);
    }
    SPL_END(sync, (int32_t)window->detectedEnd, (int32_t)window->groupStarts.count, (int32_t)itemCount);
}

// The whole list off main, to correct the window that's up.
void PlaylistViewportSession::startContinuation(TrackListPtr tracks, const PlaylistRef &ref, size_t itemCount) {
    LayoutDetector::Job job;
    job.path = LayoutDetector::Path::Continuation;
    job.spec = m_hooks.groupSpec();
    job.tracks = std::move(tracks);
    m_job = Job::Continuation;
    m_jobsStarted++;
    const uint64_t epoch = m_layouts.metadbEpoch();  // as validation's
    const uint64_t marks = marksOf(job.tracks);
    m_detector.detectAsync(std::move(job), [this, alive = std::weak_ptr<char>(m_alive), ref, itemCount, epoch,
                                            marks](GroupLayoutPtr full) {
        SPL_END(cont_hop);
        if (alive.expired()) return;
        takeOrWait(true, [this, full, ref, itemCount, epoch, marks] {
            continuationDidFinish(full, ref, itemCount, epoch, marks);
        });
    }, jobFailure());
}

void PlaylistViewportSession::continuationDidFinish(const GroupLayoutPtr &full, const PlaylistRef &ref,
                                                    size_t itemCount, uint64_t epoch, uint64_t marks) {
    m_job = Job::None;
    m_counts.corrections++;
    SPL_BEGIN(cont_merge);
    // What's in view now, against the estimated groups: wherever the user has gone, it's the same track at the
    // same pixels after this. What's above it and the knob are what move.
    const std::optional<ScrollAnchor> mergeAnchor = m_probe.capture();

    applyRawLayout(*full);
    m_rawEpoch = epoch;
    m_rawMarks = marks;
    SPL_END(cont_merge);
    SPL_DETECTED_UPTO(itemCount);

    SPL_BEGIN(cont_anchor);
    if (mergeAnchor) m_probe.apply(*mergeAnchor);
    SPL_END(cont_anchor);

    SPL_BEGIN(cont_save);
    storeFullLayout(ref);
    SPL_END(cont_save);

    SPL_BEGIN(cont_dur);
    m_sink.pushDurations(*m_raw);
    SPL_END(cont_dur);
    SPL_BEGIN(cont_reload);
    m_sink.reload();
    SPL_END(cont_reload);
    SPL_MARK(groups_complete, spl_probe::complete_sync_merge);
    if (mergeAnchor) markDrift(*mergeAnchor, Correction::Window);
}

void PlaylistViewportSession::validate() {
    SPL_BEGIN(val_handles);
    TrackListPtr tracks = m_host.snapshot(*m_current);
    SPL_END(val_handles);
    setTracks(tracks);
    validateWith(std::move(tracks), *m_current, false);
}

// Detects the whole list off main and compares it with what's up, which stays up meanwhile. By ref, where its
// answer saves: by then a number may name another playlist. finishingSync: a window had already covered the
// whole list, and this is its completion.
void PlaylistViewportSession::validateWith(TrackListPtr tracks, const PlaylistRef &ref, bool finishingSync) {
    LayoutDetector::Job job;
    job.path = LayoutDetector::Path::Validation;
    job.spec = m_hooks.groupSpec();
    job.tracks = std::move(tracks);

    // The epoch it's asked for at, on main: what it reads is right at that one, and a metadb change since leaves
    // its put unclean.
    m_job = Job::Validation;
    m_jobsStarted++;
    const uint64_t epoch = m_layouts.metadbEpoch();
    const uint64_t marks = marksOf(job.tracks);
    m_detector.detectAsync(std::move(job), [this, alive = std::weak_ptr<char>(m_alive), ref, finishingSync, epoch,
                                            marks](GroupLayoutPtr detected) {
        if (alive.expired()) return;
        takeOrWait(true, [this, detected, ref, finishingSync, epoch, marks] {
            validationDidFinish(detected, ref, finishingSync, epoch, marks);
        });
    }, jobFailure());
}

void PlaylistViewportSession::validationDidFinish(const GroupLayoutPtr &detected, const PlaylistRef &ref,
                                                  bool finishingSync, uint64_t epoch, uint64_t marks) {
    m_job = Job::None;
    // Raw against raw. The view's arrays are filtered under hideSingle, so comparing those forced a reapply and a
    // cache rewrite on every switch-in, on any playlist with a single-subgroup group.
    const bool groupsChanged = !equalRaw(*m_raw, *detected);
    // Nothing to move on screen: a length that changed under a header, or a list that reads the same but no
    // longer has the tracks the fingerprint sampled.
    const bool detailsChanged = m_raw->fingerprint != detected->fingerprint ||
                                ![m_raw->groupDurations isEqualToArray:detected->groupDurations];
    SPL_END(val_main, groupsChanged ? 1 : 0);

    if (groupsChanged) {
        // A tag edit the fingerprint can't see, say. The viewport against the old layout first, so it's
        // re-established pixel-exactly in the new one.
        const std::optional<ScrollAnchor> applyAnchor = m_probe.capture();
        applyRawLayout(*detected);
        if (applyAnchor) m_probe.apply(*applyAnchor);
        m_sink.pushDurations(*m_raw);
        m_sink.reload();
        if (applyAnchor) markDrift(*applyAnchor, Correction::Validation);
    } else if (detailsChanged) {
        // Also how a shifted layout whose span came out the same is let go of: it had no fingerprint.
        m_raw = detected;
        m_sink.pushDurations(*m_raw);
        m_sink.redraw();
    }
    // The whole list's answer, so nothing up is left to read, groups a refresh kept included, and it's right at
    // the epoch it was asked for at, and past the marks before its list was taken, whatever it found. Here and not
    // in a branch above: a lookup's span too long for main, put up with validation started again to read it,
    // often finds nothing changed, and the list is put below only once this is clear. This answer always started
    // after the span it ends, as everything that sets m_rawDirty cancels what's out first and starts any
    // validation again after it.
    m_rawDirty.reset();
    m_rawEpoch = epoch;
    m_rawMarks = marks;

    if (groupsChanged || detailsChanged) {
        m_counts.corrections++;
        storeFullLayout(ref);
    } else {
        // Contents the store holds already, as a rule: the put stamps the epoch, clears the marks from before its
        // list was taken, and writes nothing (S21). No position is written, as before.
        putLayout(ref);
    }
    SPL_MARK(groups_complete, finishingSync ? spl_probe::complete_sync_full : spl_probe::complete_validate);
}

// =============================================================================
// LAYOUT CACHE AND SAVED POSITIONS
// =============================================================================

// For the playlist on screen the live viewport wins over what's held, which dates from the last switch away
// and would drop any scrolling done since (the "gap after restart" bug). A playlist that's gone has nothing to
// save. What's held isn't changed.
void PlaylistViewportSession::persistPosition(const PlaylistRef &ref) {
    if (!m_host.exists(ref)) return;
    std::optional<ScrollAnchor> anchor;
    if (m_current == ref && m_established) anchor = m_probe.capture();
    if (!anchor) anchor = heldAnchor(ref);
    if (anchor) m_anchors.save(ref, *anchor);
}

void PlaylistViewportSession::persistForQuit() {
    if (m_current) persistPosition(*m_current);
}

// Detection has finished, and the groups for the whole list are the model of record. With the position.
void PlaylistViewportSession::storeFullLayout(const PlaylistRef &ref) {
    m_counts.layoutWrites++;
    putLayout(ref);
    persistPosition(ref);
}

// What's up goes in the store, stamped with the epoch it's known right at and the mark sequence of the read it
// went by, which clears the entry's marks from before that read: an open takes it as clean while that's the epoch
// and nothing marks it again (S21). Contents the entry already has are no write. Never a layout applyDelta shifted
// whose span is still out, nor groups a refresh kept before validation's answer: what's dirty in them is from
// before the change.
void PlaylistViewportSession::putLayout(const PlaylistRef &ref) {
    if (m_host.exists(ref) && !m_rawDirty) m_layouts.put(ref, m_raw, m_rawEpoch, m_rawMarks);
}

// =============================================================================
// EDITS (S20)
// =============================================================================

void PlaylistViewportSession::applyChanges(const PlaylistChanges &changes, const ChangedTracksPtr &changedTracks) {
    // The panel's own reorder (P9-8) lasts this flush at most, whatever it does: an open takes it on the way, and it goes
    // here otherwise, so a narrow reorder's span, or a flush that held none of it, leaves nothing for a later reorder.
    struct OwnReorderEnds {
        PlaylistViewportSession &session;
        ~OwnReorderEnds() { session.clearOwnReorder(); }
    } ownReorderEnds{*this};
    if (!changes.touchesPlaylist() && !changedTracks) return;
    const std::optional<PlaylistRef> targetRef = target();
    // A target that names no playlist, with nothing on screen: nothing to open, and opening it on every flush would be
    // the "Playlist not found" panel reopening for every other playlist's edit (K9). A panel that follows the active
    // playlist opens as it did, as one with nothing active always has.
    if (!followsActive() && !targetRef && !m_current) return;
    if (targetRef != m_current) {
        openIfDifferent();
        return;
    }
    if (!m_current) {
        open();
        return;
    }
    // As things stood when the tracks changed, for the lookup's answer to go by.
    PendingFind find;
    find.openGeneration = m_openGeneration;
    find.jobsBefore = m_jobsStarted;
    find.windowsBefore = m_windowsRead;
    find.editsBefore = m_editRefreshes;
    if (changes.touchesPlaylist()) {
        std::vector<const PlaylistDelta *> mine;
        for (const PlaylistDelta &delta : changes.deltas) {
            if (delta.ref == *m_current) mine.push_back(&delta);
        }
        if (!mine.empty()) {
            applyEdits(mine, changedTracks != nullptr);
        } else if (followsActive() && std::any_of(changes.deltas.begin(), changes.deltas.end(),
                                                  [](const PlaylistDelta &delta) { return !delta.bound; })) {
            // Notes that name another list, which the flush-first rule should have kept from happening: as a
            // refresh did before. Not for a bound delta, which names a playlist another panel watches, nor in a bound
            // panel, whose playlist's notes this flush would have if it had any (D207).
            open();
        }
        // With no delta at all the events changed nothing: a reorder that moved nothing, an add of none.
        //
        // Every item event on the playlist on screen while it was active (or, for a bound panel, watched by the
        // bound callback: D207) is in this flush, so every mark on it so far has been heard. Not one made while
        // another playlist was active, if the host switched back before this: it's marked as this flush's are, and
        // the marks can't tell the two apart. What's left to catch that one is the host's check of a patched list
        // (SdkPlaylistHost::snapshotPatched), which can miss it.
        //
        // In a panel that follows the active playlist, only a flush with an event on its playlist or with the panels'
        // own callback's notes says so. One with nothing but the bound callback's notes for another list doesn't:
        // that one can come ahead of the switch handler while an edit nobody heard is the only mark there, and
        // openIfDifferent needs that mark (FX5).
        if (!followsActive() || !mine.empty() || changes.touchesActivePlaylist()) {
            m_heardMarks = m_layouts.markSequence();
        }
    }
    // Unless that opened the list again, which read it after the change and dropped every decoration.
    if (changedTracks && find.openGeneration == m_openGeneration) {
        find.changed = changedTracks;
        findChangedTracks(std::move(find));
    }
}

// What the deltas do to what's up, by planRefresh, with what's on screen held through them. A window that no edit
// reaches moves as a whole and its correction starts again. A full layout reads the span the edits touched,
// inline within kInlineSpanTracks, otherwise off main with the shifted layout up meanwhile. What none of that can
// build on, replaceAll or a window an edit reaches, opens the list again where it lands: a window if the count
// changed, the full layout kept and checked if it didn't.
//
// waitingForTracks: the metadb's tracks came in the same flush, as a tag edit's note and modify do. A span then
// waits for their lookup, which reads it with whatever else it finds, as one span: one tag edit, one detection.
void PlaylistViewportSession::applyEdits(const std::vector<const PlaylistDelta *> &deltas, bool waitingForTracks) {
    SPL_BEGIN(delta);
    m_counts.edits++;
    const bool exists = m_host.exists(*m_current);
    const size_t count = exists ? m_host.itemCount(*m_current) : 0;
    const std::optional<ScrollAnchor> held = holdPositionThrough(deltas);
    const GroupSpec spec = m_hooks.groupSpec();

    if (exists && (!spec.grouped() || count == 0)) {
        cancelDetection();
        // Flat rows read nothing, so the list isn't taken here. The one held is from before the edit, and a lookup
        // would use it whenever the count is the same, as after a reorder: let go of it, for the next to take.
        setTracks(nullptr);
        commitEditedLayout(flatLayout(count), 0, std::nullopt, held);
        finishEdit();
        SPL_END(delta, spl_probe::delta_flat, 0, (int32_t)count);
        return;
    }
    // A layout from another spec is the open's to replace, and detectSpan would read the whole list for it.
    const bool sameSpec = m_raw->groupStarts.count == 0 || m_raw->specKey == spec.key();
    SPL_BEGIN(delta_plan);
    const RefreshPlan plan = exists && sameSpec ? planRefresh(*m_raw, m_rawDirty, deltas) : RefreshPlan();
    SPL_END(delta_plan, (int32_t)plan.kind);
    m_counts.lastPlan = plan.kind;
    switch (plan.kind) {
        case RefreshPlan::Redetect:
            // It keeps the anchor held above, which a window lands on.
            open(false);
            SPL_END(delta, spl_probe::delta_redetect, 0, (int32_t)count);
            return;
        case RefreshPlan::Unchanged:
            SPL_END(delta, spl_probe::delta_unchanged, 0, (int32_t)count);
            return;
        case RefreshPlan::ShiftWindow: {
            TrackListPtr tracks = takeTracksAfter(deltas);
            // A window in place of the kept groups still is, moved (P9-8): they'd have taken this edit as a span.
            const bool ownWindow = ownWindowUp();
            cancelDetection();
            commitEditedLayout(*plan.shifted, m_estimatedK, std::nullopt, held);
            if (ownWindow) m_ownWindow = m_raw;
            startContinuation(std::move(tracks), *m_current, count);
            finishEdit();
            SPL_END(delta, spl_probe::delta_shift_window, 0, (int32_t)count);
            return;
        }
        case RefreshPlan::Span: {
            TrackListPtr tracks = takeTracksAfter(deltas);
            if (waitingForTracks) {
                const bool validating = m_job == Job::Validation;
                cancelDetection();
                commitEditedLayout(*plan.shifted, 0, plan.dirty, held);
                if (validating) validateWith(std::move(tracks), *m_current, false);
                finishEdit();
                SPL_END(delta, spl_probe::delta_span_waits, (int32_t)plan.reads, (int32_t)count);
                return;
            }
            detectSpanOver(plan.shifted, *plan.dirty, std::move(tracks), held);
            finishEdit();
            SPL_END(delta, plan.readsInline() ? spl_probe::delta_span_inline : spl_probe::delta_span_async,
                    (int32_t)plan.reads, (int32_t)count);
            return;
        }
    }
}

// Before the layout changes: the viewport's first track if it's a position, else what's held for this list, moved
// to where that track now is (D8). A track on screen stays still when tracks come or go above it, and a removed
// one gives its next survivor at the same offset. It's kept as the list's anchor, so a restore still to come lands
// on it too, and handed back only if the viewport is a position to move. A center on its way here moves with its
// track.
std::optional<ScrollAnchor> PlaylistViewportSession::holdPositionThrough(const std::vector<const PlaylistDelta *> &deltas) {
    if (m_pendingCenter && m_pendingCenter->ref == *m_current) {
        m_pendingCenter->index = translateIndex(deltas, m_pendingCenter->index);
    }
    std::optional<ScrollAnchor> anchor = m_established ? m_probe.capture() : std::nullopt;
    if (!anchor) anchor = heldAnchor(*m_current);
    if (!anchor) return std::nullopt;
    // The panel's own reorder (P9-8): where it was, for open() to land on if it opens a window where the groups would have
    // stayed. The same for a replaceAll while a window it opened is up, a second Cmd+Z or a Redo among them, which P9-7's
    // kept groups took with the viewport where it was. Nothing else reads it.
    const bool replaces =
        std::any_of(deltas.begin(), deltas.end(), [](const PlaylistDelta *delta) { return delta->replaceAll; });
    if ((m_ownReorder && *m_ownReorder == *m_current) || (replaces && ownWindowUp())) m_ownReorderAnchor = *anchor;
    const ScrollAnchor moved{translateIndex(deltas, anchor->index), anchor->offset};
    m_held[*m_current] = moved;
    return m_established ? std::optional<ScrollAnchor>(moved) : std::nullopt;
}

// An edit's layout, with held, the position moved through the edit, where it now is.
void PlaylistViewportSession::commitEditedLayout(const GroupLayout &layout, size_t estimatedK,
                                                 std::optional<IndexRange> dirty,
                                                 const std::optional<ScrollAnchor> &held) {
    applyRawLayout(layout, estimatedK, dirty);
    SPL_DETECTED_UPTO(layout.detectedEnd);
    if (held) m_probe.apply(*held);
    m_sink.pushDurations(*m_raw);
}

// The tracks a span over shifted reads in a list of count tracks. detectSpan reads the whole list for a layout from
// another spec or of another count, which mustn't be on main.
size_t PlaylistViewportSession::spanReadsOver(const GroupLayout &shifted, IndexRange dirty, size_t count) {
    if (shifted.specKey != m_hooks.groupSpec().key() || shifted.itemCount != count) return count;
    return spanReadBound(shifted, dirty);
}

// The span an edit touched in a layout applyDelta shifted. Inline within kInlineSpanTracks, and what it gives is
// cached; otherwise off main with the shifted layout up, which isn't, until spanDidFinish. A validation it stops,
// a hit's or a refresh's look behind what's up, starts again on the list as it is. True when it was read inline and
// put up other groups, with held applied.
bool PlaylistViewportSession::detectSpanOver(const GroupLayoutPtr &shifted, IndexRange dirty, TrackListPtr tracks,
                                             const std::optional<ScrollAnchor> &held) {
    const bool validating = m_job == Job::Validation;
    LayoutDetector::Job job;
    job.path = LayoutDetector::Path::Span;
    job.spec = m_hooks.groupSpec();
    const size_t reads = spanReadsOver(*shifted, dirty, tracks ? tracks->count() : shifted->itemCount);
    cancelDetection();

    job.tracks = tracks;
    job.base = shifted;
    job.dirty = dirty;
    const PlaylistRef ref = *m_current;

    if (reads <= kInlineSpanTracks) {
        m_counts.inlineSpans++;
        SPL_BEGIN(span_sync);
        const GroupLayoutPtr result = m_detector.detectSpanNow(job);
        SPL_END(span_sync, (int32_t)reads);
        const bool groupsChanged = !equalRaw(*result, *m_raw);
        if (groupsChanged) {
            commitEditedLayout(*result, 0, std::nullopt, held);
        } else {
            // The same groups: the durations and fingerprint are what's new.
            m_raw = result;
            m_rawDirty.reset();
            m_sink.pushDurations(*m_raw);
        }
        // The base's epoch, as a span reads only what it touched, and its own read's marks.
        m_rawMarks = marksOf(tracks);
        SPL_BEGIN(delta_store);
        storeFullLayout(ref);
        SPL_END(delta_store);
        if (validating) validateWith(std::move(tracks), ref, false);
        return groupsChanged;
    }

    m_counts.asyncSpans++;
    commitEditedLayout(*shifted, 0, dirty, held);
    if (validating) {
        // The whole list, which takes in the span.
        validateWith(std::move(tracks), ref, false);
        return false;
    }
    m_job = Job::Span;
    m_jobsStarted++;
    const uint64_t marks = marksOf(job.tracks);
    m_detector.detectAsync(std::move(job), [this, alive = std::weak_ptr<char>(m_alive), ref, marks](GroupLayoutPtr result) {
        if (alive.expired()) return;
        takeOrWait(true, [this, result, ref, marks] { spanDidFinish(result, ref, marks); });
    }, jobFailure());
    return false;
}

// An edit's span off main has landed: the layout of record, with what's in view held to the pixel.
void PlaylistViewportSession::spanDidFinish(const GroupLayoutPtr &result, const PlaylistRef &ref, uint64_t marks) {
    m_job = Job::None;
    m_counts.corrections++;
    const std::optional<ScrollAnchor> anchor = m_probe.capture();
    const bool groupsChanged = !equalRaw(*result, *m_raw);
    if (groupsChanged) {
        applyRawLayout(*result);
        if (anchor) m_probe.apply(*anchor);
    } else {
        m_raw = result;
        m_rawDirty.reset();
    }
    m_rawMarks = marks;
    m_sink.pushDurations(*m_raw);
    storeFullLayout(ref);
    m_sink.reload();
    SPL_END(span_hop, groupsChanged ? 1 : 0);
    if (groupsChanged && anchor) markDrift(*anchor, Correction::Span);
}

// What a job's worker throwing comes to, for detectAsync: jobFailed, if the panel is still there.
LayoutDetector::Failed PlaylistViewportSession::jobFailure() {
    return [this, alive = std::weak_ptr<char>(m_alive)] {
        if (alive.expired()) return;
        jobFailed();
    };
}

// The job out has no answer coming: its worker threw (FX5). What's up stays as it is, and so does what it still has to
// read: a window with its estimated groups, groups a refresh kept or a shifted layout with m_rawDirty set, none of it
// cached. Only the job's own state goes, so the panel's work no longer reads as pending, and the next edit, lookup or
// open reads that again as it would have. Nothing is tried again from here, so a failure that repeats can't loop. Not
// taken as an answer: no correction, no put. Taken at once, knob or not, as it changes nothing on screen.
void PlaylistViewportSession::jobFailed() {
    m_job = Job::None;
    m_counts.jobsFailed++;
}

// D21: how far the anchor's track moved on screen across a correction, as the last thing the correction does, with which
// correction it was and whether it waited for the knob: in Counts, and as anchor_drift in an armed probe build.
void PlaylistViewportSession::markDrift(const ScrollAnchor &anchor, Correction kind) {
    const int32_t drift = anchorDriftCentipixels(anchor.offset, m_probe.offsetOf(anchor.index));
    m_counts.drifts++;
    m_counts.lastDrift = drift;
    m_counts.lastDriftKind = kind;
    m_counts.lastDriftWaited = m_takingWaiting;
    SPL_MARK(anchor_drift, drift, (int32_t)kind, m_takingWaiting ? 1 : 0);
}

// What every edit's refresh does after its layout, as an open's tail does: rows may name other tracks, so what's
// kept by row or by index goes.
void PlaylistViewportSession::finishEdit() {
    m_editRefreshes++;
    SPL_BEGIN(delta_finish);
    m_hooks.editFinished();
    SPL_END(delta_finish);
}

// =============================================================================
// CHANGED TRACKS (S20)
// =============================================================================

// Where the metadb's changed tracks are in the list on screen, off main (speed design 8.5, M11). In the list as it
// is now, taken here if the panel has none. One out at a time: while one is, these tracks join what goes next.
void PlaylistViewportSession::findChangedTracks(PendingFind find) {
    if (!m_current || !m_host.exists(*m_current) || !find.changed) return;
    if (m_findOut) {
        // How things stood at this note, the newest, with every waiting note's tracks: an open, a job, a window or
        // an edit since this one came after them all too. The waiting set goes first, held by m_findNext alone, so
        // the host adds these to it in place: a stream of flushes while an answer waits for the knob costs what each
        // brings, not the whole set copied again at every flush (FX5).
        if (m_findNext) find.changed = m_host.mergeChangedTracks(m_findNext->changed, find.changed);
        m_findNext = std::move(find);
        return;
    }
    if (!m_tracks || m_tracks->count() != m_host.itemCount(*m_current)) takeTracks();
    find.tracksGeneration = m_tracksGeneration;
    const uint64_t request = ++m_findRequest;
    const ChangedTracksPtr changed = find.changed;
    m_findOut = std::move(find);
    m_detector.findTracksAsync(m_tracks, changed,
                               [this, alive = std::weak_ptr<char>(m_alive), request](std::vector<IndexRange> positions) {
                                   if (alive.expired()) return;
                                   takeOrWait(false, [this, positions = std::move(positions), request] {
                                       changedTracksFound(positions, request);
                                   });
                               },
                               [this, alive = std::weak_ptr<char>(m_alive), request] {
                                   if (alive.expired()) return;
                                   changedTracksFailed(request);
                               });
}

// A lookup's answer, after the flush the detector's hop takes first. An open since read the list after the change,
// and a list taken again since is asked about again, with what waited. Then the tracks found, and what waited goes
// out.
void PlaylistViewportSession::changedTracksFound(const std::vector<IndexRange> &positions, uint64_t request) {
    if (!m_findOut || request != m_findRequest) return;
    PendingFind find = std::move(*m_findOut);
    m_findOut.reset();
    if (find.openGeneration != m_openGeneration || !m_tracks) {
        m_counts.findsDropped++;
        sendWaitingFind();
        return;
    }
    if (find.tracksGeneration != m_tracksGeneration) {
        if (m_findNext) {
            // Into the waiting set, which only m_findNext holds, as above: the one that was out has been with a worker.
            m_findNext->changed = m_host.mergeChangedTracks(m_findNext->changed, find.changed);
            find = std::move(*m_findNext);
            m_findNext.reset();
        }
        findChangedTracks(std::move(find));
        return;
    }
    tracksFoundAt(positions, find);
    sendWaitingFind();
}

// The lookup out has no answer coming: its worker threw (FX5). Nothing is done for its tracks, which an empty answer
// would say are in no list: their rows keep what they have, and their groups what's up, until the next note about them,
// an edit's refresh or an open reads them. What waited goes out, as after any answer: those are later notes. The failed
// one isn't asked again, whatever has happened to the list since, so a failure that repeats can't loop.
void PlaylistViewportSession::changedTracksFailed(uint64_t request) {
    if (!m_findOut || request != m_findRequest) return;
    m_findOut.reset();
    m_counts.findsFailed++;
    sendWaitingFind();
}

void PlaylistViewportSession::sendWaitingFind() {
    if (!m_findNext) return;
    PendingFind next = std::move(*m_findNext);
    m_findNext.reset();
    findChangedTracks(std::move(next));
}

// Decorations go for the tracks found, and only those, unless an edit's refresh has dropped them all since (M11,
// L10, D42). Then what the tracks change in the groups.
void PlaylistViewportSession::tracksFoundAt(const std::vector<IndexRange> &positions, const PendingFind &find) {
    if (!positions.empty()) m_hooks.tracksChanged(*m_tracks, positions, find.editsBefore == m_editRefreshes);
    groupsChangedAt(positions, find);
}

// What the changed tracks do to what's up. A full layout reads them in a span, with what an edit left to read joined
// in. A window is read again if they're in it and it's from before they changed, and a correction from before then
// starts again.
void PlaylistViewportSession::groupsChangedAt(const std::vector<IndexRange> &positions, const PendingFind &find) {
    if (!m_hooks.groupSpec().grouped() || m_raw->groupStarts.count == 0 || !m_current) return;
    // The list the lookup went by has another count than the groups up: it's the playlist's as it is now, taken because
    // the count had moved (findChangedTracks), so an edit no flush brought changed it, as in the host's switch away and
    // back before the panel's switch block runs. Nothing can be built on those groups: detectSpan would read the whole
    // list for them, and on main that has no cancel. So the list is opened again where it is, as for an edit whose counts
    // don't follow on: a window read on main, and its correction off main.
    if (m_tracks->count() != m_raw->itemCount) {
        open();
        return;
    }
    std::optional<IndexRange> found;
    if (!positions.empty()) found = IndexRange{positions.front().begin, positions.back().end};
    std::optional<IndexRange> dirty = m_rawDirty;
    if (found) {
        dirty = dirty ? IndexRange{std::min(dirty->begin, found->begin), std::max(dirty->end, found->end)} : *found;
    }

    if (m_raw->isFull()) {
        if (!dirty) return;
        // What an edit or a refresh left to read is already on its way: a span, or validation, which reads the
        // whole list and started after it, over groups a refresh kept, all of them dirty, or over a span too long
        // for main. Starting it again here would only cancel it, at each note for tracks this list hasn't got. A
        // span within kInlineSpanTracks left with a validation out, an edit's that waited for this lookup, is read
        // here as any other, inline, and put at the epoch what's up is known right at: none for a hit still to be
        // validated, so that's never taken as clean.
        const bool allDirty = m_rawDirty && m_rawDirty->begin == 0 && m_rawDirty->end >= m_raw->itemCount;
        if (!found && (m_job == Job::Span ||
                       (m_job == Job::Validation &&
                        (allDirty || spanReadsOver(*m_raw, *dirty, m_tracks->count()) > kInlineSpanTracks)))) {
            return;
        }
        const std::optional<ScrollAnchor> held = m_established ? m_probe.capture() : std::nullopt;
        const bool correctedInline = detectSpanOver(m_raw, *dirty, m_tracks, held);
        m_sink.reload();
        // A correction like the others, re-anchored on main in answer to the lookup off it: its drift too. One off main
        // marks its own at its answer (spanDidFinish).
        if (correctedInline && held) markDrift(*held, Correction::InlineSpan);
        return;
    }
    if (!found) return;
    if (m_windowsRead == find.windowsBefore && reaches(*found, m_raw->detectedBegin, m_raw->detectedEnd)) {
        open();
        return;
    }
    if (m_job == Job::Continuation && m_jobsStarted == find.jobsBefore) {
        cancelDetection();
        startContinuation(m_tracks, *m_current, m_tracks->count());
    }
}

}  // namespace simplaylist
