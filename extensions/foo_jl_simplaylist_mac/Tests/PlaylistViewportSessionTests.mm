//
//  PlaylistViewportSessionTests.mm
//  foo_simplaylist_mac
//
//  The M2 sequence tables: lists of host operations, and where the viewport ends, what got
//  persisted and how often things ran. Each table is a block below, and its rows are in the
//  file's order. Speed design 8 names them a to x; a to k and v's first load are here so far.
//
//  Rig stands in for the controller until S18 and S22 move the open path and the commit into the
//  session. Rig does the work and the session decides, so these tables test the decisions, and
//  Rig's paths are today's: a layout the cache has, up at once with validation behind it; no
//  position, flat rows and then the groups; a saved position, a sync prefix and then the rest. An
//  open is one call here, so what it leaves on screen is what the first draw after it shows. Three
//  things in Rig are the M2 intent rather than what the controller does yet, and each is said where
//  it happens: the prefix reaches the intent's target (S18), a first visit always has an intent
//  (D9, S18), and an anchor is applied once. The controller sets its marker again after the inline
//  restore and runs the restore a second time on the next turn, on every path but a center, so a
//  count of applies below is Rig's, and "spent" is the session's intent and not the controller's
//  marker. secondRun() is that run, for table v, the one place it changes where a list lands.
//
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/GroupLayout.mm src/Core/PlaylistLayoutModel.mm

#import <Foundation/Foundation.h>
#include "../src/Core/PlaylistViewportSession.h"
#include "FakePlaylistHost.h"
#import "TestHarness.h"

#include <algorithm>
#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

using namespace simplaylist;
using namespace simplaylist_test;

namespace {

// Art 154 at 22 pt rows needs 8 rows, so a group of 5 has 3 padding rows: 28 + 8 * 22 = 204 pt.
// Flat rows and grouped rows differ a lot, and padding rows map to no track.
const size_t kTracks = 2000;
const size_t kGroupSize = 5;
const double kRow = 22;
const double kHeader = 28;
const double kViewport = 300;
const double kCentered = (kViewport - kRow) / 2;
const size_t kPrefixBuffer = 200;  // kSyncDetectAnchorBuffer in the controller

DisplayPolicy testPolicy() {
    DisplayPolicy policy;
    policy.albumArtSize = 154;
    policy.rowHeight = kRow;
    return policy;
}

// Writes wait in a queue while holdWrites is on, like the cache's async save, so a read can come
// back older than what was last saved.
class FakeAnchorStore final : public AnchorStore {
public:
    bool holdWrites = false;
    std::unordered_map<PlaylistRef, ScrollAnchor, PlaylistRefHash> landed;

    std::optional<ScrollAnchor> load(const PlaylistRef &ref) override {
        loads++;
        const auto it = landed.find(ref);
        return it == landed.end() ? std::nullopt : std::optional<ScrollAnchor>(it->second);
    }
    void save(const PlaylistRef &ref, const ScrollAnchor &anchor) override {
        saves[ref]++;
        totalSaves++;
        if (holdWrites) {
            m_pending.push_back({ref, anchor});
        } else {
            landed[ref] = anchor;
        }
    }
    void landWrites() {
        for (const auto &write : m_pending) landed[write.first] = write.second;
        m_pending.clear();
    }
    int savesFor(const PlaylistRef &ref) const {
        const auto it = saves.find(ref);
        return it == saves.end() ? 0 : it->second;
    }

    int loads = 0;
    int totalSaves = 0;
    std::unordered_map<PlaylistRef, int, PlaylistRefHash> saves;

private:
    std::vector<std::pair<PlaylistRef, ScrollAnchor>> m_pending;
};

class Rig {
public:
    FakePlaylistHost host;
    FakeAnchorStore store;
    PlaylistViewportSession session{host, store};
    FakeProbe probe{testPolicy(), kViewport, kHeader};
    FakeDetector detector;
    bool dragging = false;
    int opens = 0;
    int applied = 0;  // detection results that got on screen
    int dropped = 0;  // and those that didn't
    std::unordered_map<PlaylistRef, GroupLayout, PlaylistRefHash> layouts;  // what the layout cache holds

    Rig() {
        detector.spec.headerPattern = "%album%";
        detector.deliver = [this](uint64_t token, const GroupLayout &layout) { onDetected(token, layout); };
    }

    PlaylistRef add(const std::string &name, size_t tracks = kTracks) {
        return host.createPlaylist(name, fakeAlbumTracks(tracks, kGroupSize, name));
    }

    // The hop to main: each event goes where PlaylistCallbacks.mm sends it.
    void pump() {
        host.pump([this](FakeEvent event) {
            switch (event) {
                case FakeEvent::PlaylistCreated:
                case FakeEvent::PlaylistsRemoved:
                case FakeEvent::PlaylistsReordered:
                case FakeEvent::PlaylistSwitched:
                    // -handlePlaylistSetChanged and -handlePlaylistSwitched: only a different
                    // playlist is a switch, and whichever event comes first takes it.
                    if (host.activePlaylist() != session.current()) open();
                    break;
                case FakeEvent::ItemsAdded:
                case FakeEvent::ItemsRemoved:
                case FakeEvent::ItemsReordered:
                case FakeEvent::ItemsModified:
                    open();
                    break;
                case FakeEvent::PlaylistRenamed:
                    break;  // nothing subscribes to it
            }
        });
    }

    void settle() {
        pump();
        detector.completeAll();
    }

    void openSettled(const PlaylistRef &ref) {
        host.activate(ref);
        settle();
    }

    // As if a full detection had finished in an earlier session.
    void cacheLayout(const PlaylistRef &ref) {
        const auto tracks = host.fakeSnapshot(ref);
        const int headerCalls = detector.headerCalls;
        layouts[ref] = detector.detect(*tracks, tracks->count());
        detector.headerCalls = headerCalls;
    }

    // The controller's run after the inline restore: -rebuildFromPlaylist sets the marker again and
    // -performScrollRestore goes to the anchor once more, on the next turn. Not part of an open here.
    void secondRun() {
        const std::optional<PlaylistRef> current = session.current();
        if (!current) return;
        if (const std::optional<ScrollAnchor> anchor = session.anchorFor(*current)) probe.apply(*anchor);
    }

    void resetCounts() {
        probe.anchorsApplied = 0;
        probe.centersApplied = 0;
        opens = 0;
        applied = 0;
        dropped = 0;
    }

private:
    // -rebuildFromPlaylist.
    void open() {
        opens++;
        const OpenPlan plan = session.planOpen(dragging);
        if (plan.captureViewport) {
            if (const auto viewport = probe.capture()) session.keepAnchor(*plan.outgoing, *viewport);
        }
        if (plan.persistOutgoing) session.persistAnchor(*plan.outgoing);

        if (!plan.incoming) {
            commit(flatLayout(0));
            return;
        }
        const size_t count = host.itemCount(*plan.incoming);
        if (count == 0) {
            commit(flatLayout(0));
            return;
        }
        if (!detector.spec.grouped()) {
            commit(flatLayout(count));
            return;
        }

        const auto tracks = host.fakeSnapshot(*plan.incoming);
        // -openCachedLayoutForRef:, and the restore after it. Only on opening a playlist: a refresh of
        // the one on screen never goes near the cache.
        const auto cached = layouts.find(*plan.incoming);
        if (plan.transition.switching && cached != layouts.end() && cached->second.itemCount == count) {
            commit(cached->second);
            detector.start(session.beginDetection(), tracks);
            return;
        }
        if (const auto saved = session.anchorFor(*plan.incoming)) {
            // The sync prefix. The controller's reaches the saved anchor plus a buffer, whatever
            // the target is, so a Focus Playing Now past it drifts at the merge. The M2 intent is
            // that the target picks it.
            const size_t target = session.intent() ? session.intent()->index : saved->index;
            const size_t upTo = std::min(count, target + kPrefixBuffer);
            commit(detector.detect(*tracks, upTo));
            if (upTo == count) {
                session.persistCurrent(probe.capture());
            } else {
                detector.start(session.beginDetection(), tracks);
            }
        } else {
            // The flat rows are no geometry to keep an intent's result on, so it's applied again
            // when the groups come.
            commit(flatLayout(count), /* provisional */ true);
            detector.start(session.beginDetection(), tracks);
        }
    }

    void onDetected(uint64_t token, const GroupLayout &layout) {
        if (!session.detectionIsCurrent(token)) {
            dropped++;
            return;
        }
        applied++;
        commit(layout);
        session.persistCurrent(probe.capture());
    }

    // Speed design 3.4, as far as it applies yet. An established viewport is the truth, so it's
    // held across the push, except at the very top: there a flat anchor is track 0, and holding it
    // would push the first header off screen (M2 b).
    void commit(const GroupLayout &layout, bool provisional = false) {
        std::optional<ScrollAnchor> held;
        if (session.established() && probe.y() > 0) held = probe.capture();
        probe.push(layout);
        if (const std::optional<RestoreIntent> intent = session.intent()) {
            if (intent->kind == RestoreIntent::Anchor) {
                probe.apply({intent->index, intent->offset});
            } else {
                probe.center(intent->index);
            }
            // Spent on the first apply, the M2 intent. The controller's marker comes back: secondRun().
            if (!provisional) session.intentApplied();
        } else if (held) {
            probe.apply(*held);
        }
    }
};

void checkTopAt(const Rig &rig, size_t index, double offset, const char *what, const char *file, int line) {
    g_checks++;
    const auto top = rig.probe.capture();
    if (!top) {
        FAIL_AT(file, line, "%s: nothing on screen", what);
    } else if (top->index != index || fabs(top->offset - offset) > 0.001) {
        FAIL_AT(file, line, "%s: top is track %zu at %.3f, expected track %zu at %.3f", what, top->index, top->offset,
                index, offset);
    }
}
#define CHECK_TOP(rig, index, offset, what) checkTopAt(rig, index, offset, what, __FILE__, __LINE__)

void checkCenteredAt(const Rig &rig, size_t index, const char *what, const char *file, int line) {
    g_checks++;
    const double offset = rig.probe.screenOffset(index);
    if (fabs(offset - kCentered) > 0.001) {
        FAIL_AT(file, line, "%s: track %zu is %.3f below the top, expected %.3f", what, index, offset, kCentered);
    }
}
#define CHECK_CENTERED(rig, index, what) checkCenteredAt(rig, index, what, __FILE__, __LINE__)

void checkAnchorAt(const std::optional<ScrollAnchor> &anchor, size_t index, double offset, const char *what,
                   const char *file, int line) {
    g_checks++;
    if (!anchor) {
        FAIL_AT(file, line, "%s: no anchor", what);
    } else if (anchor->index != index || fabs(anchor->offset - offset) > 0.001) {
        FAIL_AT(file, line, "%s: anchor is track %zu at %.3f, expected track %zu at %.3f", what, anchor->index,
                anchor->offset, index, offset);
    }
}
#define CHECK_ANCHOR(anchor, index, offset, what) checkAnchorAt(anchor, index, offset, what, __FILE__, __LINE__)

std::optional<ScrollAnchor> landedFor(const Rig &rig, const PlaylistRef &ref) {
    const auto it = rig.store.landed.find(ref);
    return it == rig.store.landed.end() ? std::nullopt : std::optional<ScrollAnchor>(it->second);
}

bool isCurrent(const Rig &rig, const PlaylistRef &ref) {
    return rig.session.current() == std::optional<PlaylistRef>(ref);
}

// --- The tables ---

void tableA() {
    g_context = "a: miss, saved anchor, Focus Playing Now into it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {500, 0};
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, 900);
        r.host.activate(b);
        r.pump();
        CHECK(isCurrent(r, b), "B is on screen");
        CHECK(r.session.established(), "the prefix was real geometry, so the intent is spent");
        CHECK_EQ(r.probe.centersApplied, 1, "centered");
        CHECK_EQ(r.probe.anchorsApplied, 0, "the saved anchor wasn't applied");
        CHECK_CENTERED(r, 900, "on the target");
        CHECK_EQ(r.detector.pendingJobs(), 1, "the rest of the list is still detecting");

        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "the rest came in");
        CHECK_EQ(r.probe.centersApplied, 1, "not centered again");
        CHECK_EQ(r.probe.anchorsApplied, 1, "only the merge holding the viewport");
        CHECK_CENTERED(r, 900, "no later jump, no drift");

        const auto stored = landedFor(r, b);
        const auto top = r.probe.capture();
        CHECK_ANCHOR(stored, top->index, top->offset, "what's stored is where it ended, not 500");
    }
    {
        // A target so near the end the prefix is the whole list: no job at all.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {500, 0};
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, kTracks - 100);
        r.host.activate(b);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 0, "nothing left to detect");
        CHECK_EQ(r.probe.centersApplied, 1, "centered once");
        CHECK_EQ(r.probe.anchorsApplied, 0, "no anchor");
        CHECK_CENTERED(r, kTracks - 100, "on the target");
    }
}

void tableB() {
    g_context = "b: no anchor, pending center, full detection completes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, 900);
        r.host.activate(b);
        r.pump();
        CHECK(!r.session.established(), "flat rows don't spend the intent");
        CHECK_EQ(r.probe.centersApplied, 1, "centered on the flat rows meanwhile");
        CHECK_CENTERED(r, 900, "on the target, flat");

        r.detector.completeAll();
        CHECK(r.session.established(), "the groups do");
        CHECK_EQ(r.probe.centersApplied, 2, "centered again on them");
        CHECK_EQ(r.probe.anchorsApplied, 0, "nothing held across that");
        CHECK_CENTERED(r, 900, "stays centered");
    }

    g_context = "b: a target near the top, where centering clamps";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1500, 0);

        r.session.requestCenter(b, 1);
        r.host.activate(b);
        r.settle();
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "at the very top");
        CHECK_TOP(r, 0, -kHeader, "the first header shows");
    }

    g_context = "b: leaving before detection completes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, 900);
        r.host.activate(b);
        r.pump();
        r.host.activate(c);
        r.pump();
        CHECK(!r.session.anchorFor(b).has_value(), "a viewport that isn't a position isn't kept");
        CHECK_EQ(r.store.savesFor(b), 0, "and isn't stored");

        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "B's job is dropped");
        CHECK_EQ(r.applied, 1, "C's isn't");

        r.host.activate(b);
        r.settle();
        CHECK_TOP(r, 0, -kHeader, "the center died with the switch: no anchor, no focus, the top");
    }

    g_context = "b: first visit, nothing aimed at it";
    {
        // Against the controller until S18, which leaves the viewport at the outgoing playlist's
        // pixel offset: a first-visit miss schedules no restore (D9).
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1500, 0);
        r.host.activate(b);
        r.pump();
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "the top of the flat rows");
        r.detector.completeAll();
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "and of the groups");
        CHECK_TOP(r, 0, -kHeader, "the first header isn't pushed off screen");
    }

    g_context = "b: first visit, with a focus";
    {
        // D9: one fallback everywhere. The controller's miss path doesn't center until S18.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.host.setFocus(b, 900);
        r.openSettled(a);
        r.host.activate(b);
        r.settle();
        CHECK_CENTERED(r, 900, "the focused track");
    }
}

void tableC() {
    g_context = "c: remove the active playlist, removal then switch";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {300, 5};
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        const int savesBefore = r.store.totalSaves;
        const int savesOfABefore = r.store.savesFor(a);
        r.resetCounts();

        r.host.removePlaylistSwitch(a);
        r.pump();
        CHECK(isCurrent(r, b), "B took over");
        CHECK_EQ(r.opens, 1, "one open for removed, switched and switched");
        CHECK_EQ(r.probe.anchorsApplied, 1, "B's anchor, once");
        CHECK_TOP(r, 300, 5, "at B's position");
        CHECK_EQ(r.store.totalSaves, savesBefore, "nothing written so far: not A's viewport under B");
        CHECK_ANCHOR(r.session.anchorFor(b), 300, 5, "and B holds its own");

        r.detector.completeAll();
        CHECK_TOP(r, 300, 5, "held through the groups");
        CHECK_ANCHOR(landedFor(r, b), 300, 5, "what's stored for B is B's");
        CHECK_EQ(r.store.savesFor(a), savesOfABefore, "nothing new stored for a playlist that's gone");
    }

    g_context = "c: the neighbour was visited, so memory has it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(b);
        r.probe.userScrollToTrack(1200, 3);
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);

        r.host.removePlaylistSwitch(a);
        r.settle();
        CHECK(isCurrent(r, b), "B took over");
        CHECK_TOP(r, 1200, 3, "where B was left");
    }

    g_context = "c: remove another playlist";
    {
        Rig r;
        const PlaylistRef above = r.add("Above");
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        const int savesBefore = r.store.totalSaves;
        r.resetCounts();
        CHECK_EQ(r.host.indexOf(a), 1, "A is second");

        r.host.removePlaylistSwitch(above);
        r.settle();
        CHECK_EQ(r.host.indexOf(a), 0, "its number moved");
        CHECK(isCurrent(r, a), "it's still A");
        CHECK_EQ(r.opens, 0, "no open");
        CHECK_EQ(r.store.totalSaves, savesBefore, "no save");
        CHECK_TOP(r, 1503, 7, "no movement");
    }

    g_context = "c: remove_playlist, which leaves nothing active";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {300, 5};
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        const int savesOfABefore = r.store.savesFor(a);

        r.host.removePlaylist(a);
        r.pump();
        CHECK(!r.session.current().has_value(), "nothing is current");
        CHECK_EQ(r.probe.itemCount(), 0, "nothing on screen");
        CHECK(r.session.established(), "nothing is waiting");

        r.host.activate(b);
        r.pump();
        CHECK_TOP(r, 300, 5, "the next one opens at its own position");
        CHECK_ANCHOR(r.session.anchorFor(b), 300, 5, "with A's viewport nowhere near it");
        CHECK_EQ(r.store.savesFor(a), savesOfABefore, "and nothing new stored for A");
    }
}

void tableD() {
    g_context = "d: create and activate, created then switch";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.resetCounts();

        const PlaylistRef c = r.host.createPlaylist("C", fakeAlbumTracks(kTracks, kGroupSize, "C"), 0);
        r.host.activate(c);
        r.pump();
        CHECK(isCurrent(r, c), "C is on screen");
        CHECK_EQ(r.opens, 1, "one open for created and switched");
        CHECK_ANCHOR(r.session.anchorFor(a), 1503, 7, "A's viewport went to A");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "and is stored for A");
        CHECK(!landedFor(r, c).has_value(), "nothing stored for C yet");
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "C opens at its own top, not at A's offset");

        r.detector.completeAll();
        CHECK_TOP(r, 0, -kHeader, "still");

        CHECK_EQ(r.host.indexOf(a), 1, "A's number moved under it");
        r.host.activate(a);
        r.settle();
        CHECK_TOP(r, 1503, 7, "back in A");
    }

    g_context = "d: created and not activated";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.resetCounts();

        r.host.createPlaylist("C", fakeAlbumTracks(10, kGroupSize, "C"), 0);
        r.settle();
        CHECK(isCurrent(r, a), "still A");
        CHECK_EQ(r.opens, 0, "no open");
        CHECK_TOP(r, 1503, 7, "no movement");
    }
}

void tableE() {
    g_context = "e: detect A, switch to B, A's job completes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {300, 5};
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 1, "A is detecting");

        r.host.activate(b);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 2, "and so is B");
        const NSInteger rows = r.probe.rowCount();

        r.detector.complete(0);
        CHECK_EQ(r.dropped, 1, "A's result dropped");
        CHECK_EQ(r.applied, 0, "nothing applied");
        CHECK_EQ(r.probe.rowCount(), rows, "B's rows untouched");
        CHECK_TOP(r, 300, 5, "B's viewport untouched");
        CHECK_EQ(r.store.savesFor(a), 0, "nothing stored for A");

        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "B's result applied");
        CHECK_TOP(r, 300, 5, "held");
    }

    const struct {
        const char *what;
        size_t tracks;
        bool grouped;
    } kNoJob[] = {
        {"e: B is empty, so it starts no job of its own", 0, true},
        {"e: B is ungrouped, so it starts no job of its own", 50, false},
    };
    for (const auto &row : kNoJob) {
        g_context = row.what;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B", row.tracks);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 1, "A is detecting");

        r.detector.spec.headerPattern = row.grouped ? "%album%" : "";
        r.host.activate(b);
        r.pump();
        const size_t itemsBefore = r.probe.itemCount();
        const size_t groupsBefore = r.probe.groupCount();
        CHECK_EQ(r.detector.pendingJobs(), 1, "only A's");

        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "still dropped, though B began nothing");
        CHECK_EQ(r.probe.itemCount(), itemsBefore, "B's rows untouched");
        CHECK_EQ(r.probe.groupCount(), groupsBefore, "no groups from A");
    }

    g_context = "e: A, B, A: the first job for A is no good either";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.host.activate(a);
        r.pump();
        r.host.activate(b);
        r.pump();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 3, "three jobs out");
        r.detector.completeAll();
        CHECK_EQ(r.dropped, 2, "A's first and B's");
        CHECK_EQ(r.applied, 1, "A's second");
    }

    g_context = "e: a refresh supersedes the job before it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.host.activate(a);
        r.pump();
        r.host.insertTracks(a, 0, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 2, "two jobs out");
        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "the older");
        CHECK_EQ(r.applied, 1, "the newer");
        CHECK_EQ(r.probe.itemCount(), kTracks + 5, "with the new count");
    }
}

void tableF() {
    g_context = "f: tab reorder and rename";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        r.openSettled(b);
        r.probe.userScrollToTrack(1200, 3);
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        const int savesBefore = r.store.totalSaves;
        const int loadsBefore = r.store.loads;
        r.resetCounts();

        r.host.movePlaylist(a, 2);
        r.host.renamePlaylist(a, "A renamed");
        r.host.movePlaylist(c, 0);
        r.settle();
        CHECK(isCurrent(r, a), "still A, at another number");
        CHECK_EQ(r.opens, 0, "no open");
        CHECK_EQ(r.store.totalSaves, savesBefore, "no save");
        CHECK_EQ(r.probe.anchorsApplied + r.probe.centersApplied, 0, "nothing moved the viewport");
        CHECK_TOP(r, 1503, 7, "position unchanged");

        // Before S9 the controller wiped its anchors here, because numbers had gone stale.
        CHECK_ANCHOR(r.session.anchorFor(b), 1200, 3, "B's position is still held");
        CHECK_EQ(r.store.loads, loadsBefore, "and needed no read");
    }

    g_context = "f: a reorder while A is detecting";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.host.activate(a);
        r.pump();
        r.host.movePlaylist(a, 1);
        r.host.movePlaylist(b, 1);
        r.pump();
        CHECK_EQ(r.opens, 1, "only the first open");
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "the job is still good: A is still A");
        CHECK_EQ(r.probe.groupCount(), kTracks / kGroupSize, "and the groups are on screen");
        CHECK(r.session.established(), "and A is established");
    }

    g_context = "f: a reorder with a Focus Playing Now on its way";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.session.requestCenter(b, 900);
        r.host.movePlaylist(a, 1);
        r.pump();
        r.host.activate(b);
        r.settle();
        CHECK_CENTERED(r, 900, "the reorder didn't cost it");
    }
}

void tableG() {
    g_context = "g: A, B, A with a save still on its way";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {100, 1};  // an older save, the one that will still be read
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);

        r.store.holdWrites = true;
        const int savesOfABefore = r.store.savesFor(a);
        r.openSettled(b);
        CHECK_EQ(r.store.savesFor(a), savesOfABefore + 1, "A's position was saved");
        CHECK_ANCHOR(landedFor(r, a), 100, 1, "and hasn't landed");

        r.openSettled(a);
        CHECK_TOP(r, 1503, 7, "the in-memory anchor wins");

        r.store.landWrites();
        CHECK_ANCHOR(r.session.anchorFor(a), 1503, 7, "still, once the write lands");
    }

    g_context = "g: a new session reads what landed";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.openSettled(b);

        PlaylistViewportSession restarted{r.host, r.store};
        r.host.activate(a);
        r.host.pump([](FakeEvent) {});
        restarted.planOpen(false);
        CHECK(restarted.intent().has_value(), "cold start has somewhere to go");
        CHECK(restarted.intent()->kind == RestoreIntent::Anchor, "A's saved position");
        CHECK_EQ(restarted.intent()->index, 1503, "that track");
        CHECK_FLOAT_EQ(restarted.intent()->offset, 7, "that offset");
    }
}

void tableH() {
    g_context = "h: same-playlist refresh during a drag: the drop landing";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(100, 2);
        r.openSettled(b);
        r.openSettled(a);
        CHECK_TOP(r, 100, 2, "where the drag starts from");

        r.dragging = true;
        r.probe.userScrollToTrack(1503, 7);  // autoscroll, then the drop
        r.host.moveTracks(a, 0, 5, 50);
        r.pump();
        CHECK(r.opens > 0, "the drop opened A again");
        CHECK(isCurrent(r, a), "still A");
        CHECK_TOP(r, 1503, 7, "the viewport at the drop is kept");
        CHECK_ANCHOR(r.session.anchorFor(a), 1503, 7, "and is the anchor now, not where the drag started");

        r.detector.completeAll();
        r.dragging = false;
        CHECK_TOP(r, 1503, 7, "through the groups too");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "and it's saved");
    }
}

void tableI() {
    g_context = "i: switch during a drag: hovering a tab";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        r.store.landed[b] = {300, 5};
        r.openSettled(a);
        r.probe.userScrollToTrack(100, 2);
        r.openSettled(c);
        r.openSettled(a);
        const int savesOfABefore = r.store.savesFor(a);

        r.dragging = true;
        r.probe.userScrollToTrack(1503, 7);  // autoscroll
        r.host.activate(b);
        r.pump();
        CHECK(isCurrent(r, b), "the hover switched");
        CHECK_ANCHOR(r.session.anchorFor(a), 100, 2, "A keeps the position it had");
        CHECK_EQ(r.store.savesFor(a), savesOfABefore, "nothing new stored for A");
        CHECK_TOP(r, 300, 5, "B opens where it was");

        r.host.activate(a);
        r.settle();
        CHECK_TOP(r, 100, 2, "and back in A: the autoscroll isn't a position");
    }
}

void tableJ() {
    g_context = "j: no active playlist";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.pump();
        CHECK_EQ(r.opens, 0, "nothing active, and nothing was: no open");
        CHECK(r.session.established(), "and nothing waiting");

        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.resetCounts();
        r.host.activate(std::nullopt);
        r.settle();
        CHECK_EQ(r.opens, 1, "one open, to nothing");
        CHECK(!r.session.current().has_value(), "nothing current");
        CHECK_EQ(r.probe.itemCount(), 0, "flat and empty");
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "at the top");
        CHECK(r.session.established(), "established");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
        CHECK_ANCHOR(r.session.anchorFor(a), 1503, 7, "A's position kept, the playlist's still there");

        r.host.activate(a);
        r.settle();
        CHECK_TOP(r, 1503, 7, "and used when it's active again");
    }

    g_context = "j: an empty playlist";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef e = r.add("E", 0);
        r.store.landed[e] = {300, 5};  // from when it had tracks
        r.host.setFocus(e, 3);
        r.openSettled(a);
        r.resetCounts();

        r.host.activate(e);
        r.settle();
        CHECK_EQ(r.probe.itemCount(), 0, "flat and empty");
        CHECK(r.session.established(), "no intent: nothing to land on");
        CHECK_EQ(r.probe.anchorsApplied + r.probe.centersApplied, 0, "nothing applied");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
    }

    g_context = "j: empty on opening, filled while on screen, ungrouped";
    {
        // Against the controller until S22: its early return for an empty list leaves the position
        // unestablished, and only a detection completion or a restore sets it, so an ungrouped
        // playlist filled while open saves no position when it's left.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef e = r.add("E", 0);
        r.openSettled(a);
        r.detector.spec.headerPattern = "";
        r.host.activate(e);
        r.settle();
        CHECK(r.session.established(), "established while empty");

        r.host.insertTracks(e, 0, fakeAlbumTracks(kTracks, kGroupSize, "E"));
        r.settle();
        CHECK_EQ(r.probe.itemCount(), kTracks, "the rows came");
        r.probe.userScrollToTrack(1503, 7);

        r.host.activate(a);
        r.settle();
        CHECK_ANCHOR(r.session.anchorFor(e), 1503, 7, "its position is kept on leaving");
        CHECK_ANCHOR(landedFor(r, e), 1503, 7, "and stored");
    }

    g_context = "j: emptied while an intent waits";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.session.requestCenter(b, 900);
        r.host.activate(b);
        r.pump();
        CHECK(!r.session.established(), "waiting for the groups");

        r.host.removeTracks(b, 0, kTracks);
        r.settle();
        CHECK(r.session.established(), "nothing left to land on");
        CHECK_EQ(r.probe.itemCount(), 0, "flat and empty");
    }

    g_context = "j: ungrouped, with a saved position";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef u = r.add("U");
        r.store.landed[u] = {700, 4};
        r.openSettled(a);
        r.detector.spec.headerPattern = "";
        r.resetCounts();

        r.host.activate(u);
        r.pump();
        CHECK(r.session.established(), "established at once");
        CHECK_EQ(r.probe.groupCount(), 0, "flat");
        CHECK_EQ(r.probe.anchorsApplied, 1, "anchor applied once, in Rig");
        CHECK_TOP(r, 700, 4, "at its position");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
    }

    g_context = "j: ungrouped, first visit, with a focus";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef u = r.add("U");
        r.host.setFocus(u, 700);
        r.openSettled(a);
        r.detector.spec.headerPattern = "";
        r.resetCounts();

        r.host.activate(u);
        r.pump();
        CHECK(r.session.established(), "established at once");
        CHECK_EQ(r.probe.centersApplied, 1, "centered once");
        CHECK_CENTERED(r, 700, "on the focus");
    }

    g_context = "j: ungrouped, first visit, no focus";
    {
        // Against the controller until S18, which stays at the outgoing playlist's offset.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef u = r.add("U");
        r.openSettled(a);
        r.probe.userScrollToTrack(1500, 0);
        r.detector.spec.headerPattern = "";

        r.host.activate(u);
        r.pump();
        CHECK(r.session.established(), "established at once");
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "at the top");
        CHECK_TOP(r, 0, 0, "the first track");
    }
}

void tableK() {
    g_context = "k: a hit on the first open of a session";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);

        r.host.activate(a);
        r.pump();
        CHECK(r.session.established(), "a layout that's up is real geometry, so the session's intent is spent");
        CHECK_TOP(r, 1503, 7, "the first draw is at the anchor, not at the top");
        CHECK_EQ(r.probe.anchorsApplied, 1, "applied once, in Rig");
        CHECK_EQ(r.probe.groupCount(), kTracks / kGroupSize, "with all the groups");
        CHECK_EQ(r.detector.headerCalls, 0, "and no detection on main");
        CHECK_EQ(r.detector.pendingJobs(), 1, "validation is on its way");

        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "it came back");
        CHECK_TOP(r, 1503, 7, "and nothing moved");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "what's stored is what's on screen");
    }

    g_context = "k: a hit on a switch, first visit this session";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {300, 5};
        r.cacheLayout(b);
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.resetCounts();

        r.host.activate(b);
        r.pump();
        CHECK(isCurrent(r, b), "B is on screen");
        CHECK(r.session.established(), "and has landed");
        CHECK_TOP(r, 300, 5, "the first draw is at B's anchor, not at A's pixel offset");
        CHECK_EQ(r.probe.anchorsApplied, 1, "applied once, in Rig");
        CHECK_ANCHOR(r.session.anchorFor(a), 1503, 7, "A's viewport went to A");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "and is stored for A");

        r.detector.completeAll();
        CHECK_TOP(r, 300, 5, "held through validation");
    }

    g_context = "k: a hit on a revisit";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.openSettled(b);
        r.probe.userScrollToTrack(300, 5);
        r.cacheLayout(a);
        r.cacheLayout(b);
        r.resetCounts();

        r.host.activate(a);
        r.pump();
        CHECK_TOP(r, 1503, 7, "back where A was left, at once");
        r.detector.completeAll();
        r.host.activate(b);
        r.pump();
        CHECK_TOP(r, 300, 5, "and back where B was");
    }

    g_context = "k: Focus Playing Now into a hit";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {500, 0};
        r.cacheLayout(b);
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, 900);
        r.host.activate(b);
        r.pump();
        CHECK(r.session.established(), "the center is spent on the first apply");
        CHECK_EQ(r.probe.centersApplied, 1, "centered");
        CHECK_EQ(r.probe.anchorsApplied, 0, "the saved anchor wasn't applied");
        CHECK_CENTERED(r, 900, "on the target, at once");

        r.detector.completeAll();
        CHECK_EQ(r.probe.centersApplied, 1, "not centered again");
        CHECK_CENTERED(r, 900, "no later jump, no drift");
    }

    g_context = "k: a hit with no anchor";
    {
        // Against the controller until S18: it leaves this to the deferred run, so its first draw is
        // still at the outgoing pixel offset, though it asks for no art there (D9).
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.host.setFocus(b, 900);
        r.cacheLayout(b);
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);

        r.host.activate(b);
        r.pump();
        CHECK_CENTERED(r, 900, "the focused track");
    }

    g_context = "k: a layout that isn't for this list";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {300, 5};
        r.cacheLayout(b);
        r.host.insertTracks(b, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.openSettled(a);
        r.resetCounts();

        r.host.activate(b);
        r.pump();
        CHECK(r.probe.groupCount() < kTracks / kGroupSize, "the sync prefix, not the file");
        CHECK_TOP(r, 300, 5, "at the anchor all the same");
    }

    g_context = "k: a refresh keeps away from the cache";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.activate(a);
        r.settle();
        const int before = r.applied;

        r.host.moveTracks(a, 0, 5, 50);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 1, "it detects again");
        r.detector.completeAll();
        CHECK_EQ(r.applied, before + 1, "and that's what's on screen");
        CHECK_TOP(r, 1503, 7, "with the viewport held");
    }
}

void tableV() {
    g_context = "v: a hit before the panel has its real frame";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.probe.resizeViewport(kViewport / 3);

        r.host.activate(a);
        r.pump();
        CHECK(r.session.established(), "the session's intent is spent on the first frame, though the controller's marker comes back");
        CHECK_TOP(r, 1503, 7, "at the anchor");

        r.probe.resizeViewport(kViewport);
        CHECK_TOP(r, 1503, 7, "and the real frame keeps it there");

        r.secondRun();
        CHECK_TOP(r, 1503, 7, "as does the second run");
    }

    g_context = "v: an anchor the real frame can't reach";
    {
        const auto openAtTheEnd = [](Rig &r, double firstHeight) {
            const PlaylistRef a = r.add("A");
            r.store.landed[a] = {kTracks - 1, 0};
            r.cacheLayout(a);
            r.probe.resizeViewport(firstHeight);
            r.host.activate(a);
            r.pump();
            r.probe.resizeViewport(kViewport);
        };
        Rig placeholder;
        Rig real;
        openAtTheEnd(placeholder, kViewport / 3);
        openAtTheEnd(real, kViewport);
        CHECK_FLOAT_EQ(placeholder.probe.y(), real.probe.y(), "stops at the end, where the restore would have");

        // A first frame taller than the real one, as 300 pt is for a smaller panel, ends sooner, so the
        // restore clamps short and the real frame keeps that top. One apply, the M2 intent, stays there.
        // It's the second run that gets the controller to the end, if the real frame is there by then.
        Rig taller;
        openAtTheEnd(taller, kViewport * 3);
        CHECK(taller.probe.y() < real.probe.y(), "one apply on a taller frame stops short of the end");
        taller.secondRun();
        CHECK_FLOAT_EQ(taller.probe.y(), real.probe.y(), "and the second run, on the real frame, gets there");
    }

    g_context = "v: an anchor a taller first frame can reach";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.probe.resizeViewport(kViewport * 3);

        r.host.activate(a);
        r.pump();
        CHECK_TOP(r, 1503, 7, "at the anchor");

        r.probe.resizeViewport(kViewport);
        CHECK_TOP(r, 1503, 7, "and the real frame keeps it there");
    }
}

// --- The session's rules, one at a time ---

void testClassifyOpen() {
    g_context = "classifyOpen";
    FakePlaylistHost host;
    const PlaylistRef a = host.createPlaylist("A");
    const PlaylistRef b = host.createPlaylist("B");
    const std::optional<PlaylistRef> none;

    const struct {
        std::optional<PlaylistRef> current;
        std::optional<PlaylistRef> active;
        bool exists;
        bool drag;
        bool firstLoad;
        bool switching;
        bool keepOutgoing;
        const char *what;
    } kRows[] = {
        {none, none, false, false, true, false, false, "nothing at all"},
        {none, a, false, false, true, true, false, "first load"},
        {none, a, false, true, true, true, false, "first load during a drag"},
        {a, a, true, false, false, false, true, "refresh"},
        {a, a, true, true, false, false, true, "refresh during a drag: the drop"},
        {a, b, true, false, false, true, true, "switch"},
        {a, b, true, true, false, true, false, "switch during a drag: the hover"},
        {a, b, false, false, false, true, false, "the outgoing one was removed"},
        {a, b, false, true, false, true, false, "removed, during a drag"},
        {a, none, true, false, false, false, true, "nothing active now, the playlist's still there"},
        {a, none, false, false, false, false, false, "nothing active now, the playlist's gone"},
    };
    for (const auto &row : kRows) {
        const OpenTransition t = classifyOpen(row.current, row.active, row.exists, row.drag);
        CHECK_EQ(t.firstLoad, row.firstLoad, row.what);
        CHECK_EQ(t.switching, row.switching, row.what);
        CHECK_EQ(t.keepOutgoing, row.keepOutgoing, row.what);
    }
}

void testIntentPrecedence() {
    g_context = "intent: a center beats an anchor beats the focus beats the top";
    FakePlaylistHost host;
    FakeAnchorStore store;
    PlaylistViewportSession session{host, store};
    const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(100, kGroupSize));

    auto open = [&](const std::optional<PlaylistRef> &ref) {
        host.activate(ref);
        host.pump([](FakeEvent) {});
        return session.planOpen(false);
    };

    open(a);
    CHECK(session.intent()->kind == RestoreIntent::FocusFallback, "nothing else: the fallback");
    CHECK_EQ(session.intent()->index, 0, "with no focus, the first track");
    CHECK(session.intent()->ref == a, "for this playlist");
    CHECK(!session.established(), "not established until it's applied");
    session.intentApplied();
    CHECK(session.established(), "then it is");
    CHECK(!session.intent().has_value(), "and it's spent");

    open(std::nullopt);
    host.setFocus(a, 42);
    open(a);
    CHECK(session.intent()->kind == RestoreIntent::FocusFallback, "the fallback again");
    CHECK_EQ(session.intent()->index, 42, "on the focus");

    open(std::nullopt);
    store.landed[a] = {30, 1.5};
    open(a);
    CHECK(session.intent()->kind == RestoreIntent::Anchor, "the stored anchor beats the focus");
    CHECK_EQ(session.intent()->index, 30, "its track");
    CHECK_FLOAT_EQ(session.intent()->offset, 1.5, "its offset");

    open(std::nullopt);
    session.keepAnchor(a, {31, 2.5});
    session.requestCenter(a, 70);
    open(a);
    CHECK(session.intent()->kind == RestoreIntent::Center, "the center beats the anchor");
    CHECK_EQ(session.intent()->index, 70, "its track");

    open(std::nullopt);
    open(a);
    CHECK(session.intent()->kind == RestoreIntent::Anchor, "and is used once");
    CHECK_EQ(session.intent()->index, 31, "the held anchor, not the stored one");
}

void testIntentLifetime() {
    g_context = "intent lifetime";
    FakePlaylistHost host;
    FakeAnchorStore store;
    PlaylistViewportSession session{host, store};
    const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(100, kGroupSize));
    const PlaylistRef b = host.createPlaylist("B", fakeAlbumTracks(100, kGroupSize));
    const PlaylistRef c = host.createPlaylist("C", fakeAlbumTracks(100, kGroupSize));

    auto open = [&](const PlaylistRef &ref) {
        host.activate(ref);
        host.pump([](FakeEvent) {});
        return session.planOpen(false);
    };

    // A center for another playlist dies if something else opens first.
    open(a);
    session.requestCenter(b, 70);
    CHECK(session.intent()->kind == RestoreIntent::FocusFallback, "it isn't this playlist's");
    open(c);
    CHECK(session.intent()->kind == RestoreIntent::FocusFallback, "and isn't C's");
    open(b);
    CHECK(session.intent()->kind == RestoreIntent::FocusFallback, "and has gone by the time B opens");

    // For the current playlist it's the intent at once.
    session.intentApplied();
    session.requestCenter(b, 80);
    CHECK(session.intent()->kind == RestoreIntent::Center, "at once");
    CHECK_EQ(session.intent()->index, 80, "its track");
    session.intentApplied();

    // A refresh leaves a waiting intent alone, and an established viewport established.
    session.requestCenter(a, 70);
    open(a);
    CHECK(session.intent()->kind == RestoreIntent::Center, "for A");
    host.insertTracks(a, 0, fakeAlbumTracks(1, 1));
    host.pump([](FakeEvent) {});
    OpenPlan plan = session.planOpen(false);
    CHECK(!plan.captureViewport, "a viewport with an intent waiting isn't a position");
    CHECK_EQ(plan.transition.switching, false, "not a switch");
    CHECK(session.intent().has_value() && session.intent()->kind == RestoreIntent::Center, "still waiting");
    session.intentApplied();
    plan = session.planOpen(false);
    CHECK(session.established(), "no intent from a refresh");
    CHECK(plan.captureViewport, "and now the viewport is a position");
    CHECK(!plan.persistOutgoing, "a refresh writes nothing");

    // An emptied list has nothing for a waiting intent to land on. The session says so itself,
    // before anything is pushed.
    session.requestCenter(c, 70);
    open(c);
    CHECK(!session.established(), "waiting");
    host.removeTracks(c, 0, 100);
    host.pump([](FakeEvent) {});
    session.planOpen(false);
    CHECK(session.established(), "gone when the tracks went");
    open(a);
    session.intentApplied();
    plan = session.planOpen(false);

    // A switch does.
    host.activate(b);
    host.pump([](FakeEvent) {});
    plan = session.planOpen(false);
    CHECK(plan.outgoing == std::optional<PlaylistRef>(a), "what was current");
    CHECK(plan.incoming == std::optional<PlaylistRef>(b), "what is now");
    CHECK(plan.persistOutgoing, "the outgoing position gets written");
}

void testClamping() {
    g_context = "clamping";
    FakePlaylistHost host;
    FakeAnchorStore store;
    PlaylistViewportSession session{host, store};
    const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(10, kGroupSize));

    store.landed[a] = {50, 12};
    host.activate(a);
    session.planOpen(false);
    CHECK(session.intent()->kind == RestoreIntent::Anchor, "still the anchor");
    CHECK_EQ(session.intent()->index, 9, "on the last track");
    CHECK_FLOAT_EQ(session.intent()->offset, 0, "the offset was another row's");

    host.activate(std::nullopt);
    session.planOpen(false);
    session.requestCenter(a, 50);
    host.activate(a);
    session.planOpen(false);
    CHECK(session.intent()->kind == RestoreIntent::Center, "still the center");
    CHECK_EQ(session.intent()->index, 9, "on the last track");

    store.landed.clear();
    PlaylistViewportSession fresh{host, store};
    host.setFocus(a, 50);
    fresh.planOpen(false);
    CHECK(fresh.intent()->kind == RestoreIntent::FocusFallback, "still the fallback");
    CHECK_EQ(fresh.intent()->index, 0, "a focus past the end counts as none");
}

void testDetectionTokens() {
    g_context = "detection tokens";
    FakePlaylistHost host;
    FakeAnchorStore store;
    PlaylistViewportSession session{host, store};
    const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(10, kGroupSize));
    host.activate(a);
    session.planOpen(false);

    const uint64_t first = session.beginDetection();
    CHECK(session.detectionIsCurrent(first), "the latest is good");
    const uint64_t second = session.beginDetection();
    CHECK(!session.detectionIsCurrent(first), "a newer one retires it");
    CHECK(session.detectionIsCurrent(second), "the newer is good");
    session.planOpen(false);
    CHECK(!session.detectionIsCurrent(second), "an open retires it too");
}

void testPersisting() {
    g_context = "persisting";
    FakePlaylistHost host;
    FakeAnchorStore store;
    PlaylistViewportSession session{host, store};
    const PlaylistRef a = host.createPlaylist("A", fakeAlbumTracks(100, kGroupSize));
    host.activate(a);

    session.persistCurrent(ScrollAnchor{5, 1});
    CHECK_EQ(store.totalSaves, 0, "nothing's current yet");

    session.planOpen(false);
    CHECK(!session.established(), "an intent is waiting");
    session.persistCurrent(ScrollAnchor{5, 1});
    CHECK_EQ(store.totalSaves, 0, "nothing held, and this viewport isn't a position");
    CHECK(!session.anchorFor(a).has_value(), "and it wasn't kept");

    session.keepAnchor(a, {7, 2});
    session.persistCurrent(ScrollAnchor{5, 1});
    CHECK_ANCHOR(store.landed[a], 7, 2, "what's held, not the viewport");

    session.intentApplied();
    session.persistCurrent(ScrollAnchor{5, 1});
    CHECK_ANCHOR(store.landed[a], 5, 1, "established: the viewport");
    CHECK_ANCHOR(session.anchorFor(a), 5, 1, "and it's held too");

    session.persistCurrent(std::nullopt);
    CHECK_ANCHOR(store.landed[a], 5, 1, "no viewport to read: what's held");

    const PlaylistRef b = host.createPlaylist("B");
    const int before = store.totalSaves;
    session.persistAnchor(b);
    CHECK_EQ(store.totalSaves, before, "nothing held, nothing written");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        tableA();
        tableB();
        tableC();
        tableD();
        tableE();
        tableF();
        tableG();
        tableH();
        tableI();
        tableJ();
        tableK();
        tableV();
        testClassifyOpen();
        testIntentPrecedence();
        testIntentLifetime();
        testClamping();
        testDetectionTokens();
        testPersisting();
    }
    TEST_MAIN_END();
}
