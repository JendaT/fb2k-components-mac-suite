//
//  PlaylistViewportSessionTests.mm
//  foo_simplaylist_mac
//
//  The M2 sequence tables: lists of host operations, and where the viewport ends, what got
//  persisted and how often things ran. Each table is a block below, and its rows are in the
//  file's order. Speed design 8 names them a to x, all here, with the cases around q and r: the
//  flush-first rule, a flush while detection is out, two panels. And S20's: an edit while a window's
//  up, a full layout's spans, the counting budgets, and P2, P3 and P6 through the panel rather than on
//  Core alone. And P5: the anchor's screen y across a window's correction, with the knob held for it
//  now and then (S23), and p around it: an edit, a validation, a tag change, a switch, a settings
//  change and a quit while the knob is held.
//
//  Each Rig is a panel, and its session is the product's PlaylistViewportSession (S22): the open, the
//  commit and its correction, the edits, the lookups and every capture and re-anchor are the code the
//  controller runs, so a table failing means the product fails. Around it are only fakes: RigHost on the
//  fake host, RigDetection running FakeDetector as GroupDetectionService runs jobs, its hop flushing first,
//  RigLayouts for the layout cache, and RigViewport for the controller's clip view, rows and hooks, on
//  FakeProbe's real PlaylistLayoutModel. A window is the real detectWindow. An open is one call here, so
//  what it leaves on screen is what the first draw after it shows. The controller's second run is
//  secondRun(), only for a panel still to get its real frame. The fake host's lists read tags as they are
//  now, as the host's handles do.
//
//  Shared stands in for PlaylistCallbacks.mm, with the real PlaylistChangeFlush: item and metadb
//  callbacks note into it inside the mutation, its hop is a posted block, and every other event's
//  fan-out flushes first. A flush goes to each panel's session, which looks for the metadb's tracks off
//  main, a lookup the detector holds until a test completes it, as it does jobs.
//
//  Shared also stands in for the layout cache's part in S21 (speed design 8.5): GroupCacheStore's marks and
//  stamps beside what layouts holds, simplaylist_playlist_set_callback marking every playlist on its item
//  events, and LayoutCache's metadb epoch, which every on_changed_sorted moves. A switch back to an entry
//  that's clean takes no snapshot and starts no validation. Marks are in order, and a put clears only those
//  from before the read it went by, as the store's do.
//
//  Phase 7's binding seam (p7-design 3.1, D205): a panel given a FakeTarget shows the playlist it names whichever one
//  is active, and Shared notes a watched playlist's item events while another is active with the bound flag, as the
//  bound callback does (D207). The bound tables are the panel with a target; every other table has none. A selection
//  or focus change goes to every panel with where it was heard, and a panel acts on it only if its session takes it
//  (takesChangeIn), as the controller's handlers do; the panels' own callback's carries the active playlist only while
//  a playlist is watched, as PlaylistCallbacks.mm reads it only while the bound callback exists. One table drives W5's
//  GuidTarget (Integration/PanelTargets.h), the real class, on the fake host.
//
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/DetectionCore.mm src/Core/GroupLayout.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistDelta.mm
// TEST_DEPS: src/Core/PlaylistActionPlan.cpp

#import <Foundation/Foundation.h>
#include "simplaylist/ColumnSort.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/FinderOpenDetector.h"
#include "../src/Core/GroupCacheStore.h"
#include "../src/Core/PlaylistChangeFlush.h"
#include "../src/Core/PlaylistDelta.h"
#include "simplaylist/PlaylistTarget.h"
#include "../src/Core/PlaylistViewportSession.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "../src/Core/CoreNames.h"
#include "../src/Integration/PanelTargets.h"
#include "FakePlaylistHost.h"
#import "TestHarness.h"

#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <random>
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
const size_t kWindowAfter = windowTracksAfter(kViewport, 0, kRow);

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

class Rig;

// What every panel shares: the host, the store positions and layouts are kept in, and
// PlaylistCallbacks.mm's part, which is one flush and one list of changed tracks for all panels,
// handed out in its fan-out. The callbacks below are that file's, in the order initCallbacks
// registers them: the item callback, then the Finder-open policy, unless policyFirst.
struct Shared {
    FakePlaylistHost host;
    FakeAnchorStore store;
    std::unordered_map<PlaylistRef, GroupLayout, PlaylistRefHash> layouts;  // what the layout cache holds
    // GroupCacheStore's part in S21: the epoch an entry in layouts was put at, and the mark sequence when the
    // tracks that put went by were read. An entry with no stamp is one read from its file this session,
    // cacheLayout's, never clean.
    struct Stamp {
        uint64_t epoch = kNoMetadbEpoch;
        uint64_t readMarks = 0;
    };
    std::unordered_map<PlaylistRef, Stamp, PlaylistRefHash> stamps;
    uint64_t markSequence = 0;  // GroupCacheStore::markSequence
    std::unordered_map<PlaylistRef, uint64_t, PlaylistRefHash> lastMarks;  // each playlist's, held or not
    uint64_t metadbEpoch = 1;  // LayoutCache.mm's, which starts at 1, so kNoMetadbEpoch is never current
    std::vector<Rig *> panels;
    std::vector<std::string> log;  // what ran on main, in order: "flush", "open", and the handlers' own
    int flushes = 0;
    PlaylistChangesPtr lastFlush;
    // simplaylist_finder_open_policy, when a table has one. It hears every playlist.
    std::function<void(const FakeItemChange &)> policy;
    bool policyFirst = false;
    PlaylistChangeFlush changes{[this] {
        host.post([this] {
            changes.hopArrived();
            flushNow();
        });
    }};

    Shared() {
        // SimPlaylistCallbackManager::changesPending, which a list taken while it says yes is never patched by.
        host.notesPending = [this] { return changes.hasPending(); };
        host.onItemChange = [this](const FakeItemChange &change) {
            if (policyFirst && policy) policy(change);
            // simplaylist_playlist_set_callback (S21): every playlist, the active one too, panel or none.
            markFor(change);
            // simplaylist_playlist_callback: the active playlist only, and nothing with no panel.
            if (change.active && !panels.empty()) note(change);
            // simplaylist_bound_playlist_callback: a watched playlist that isn't active, flagged.
            // The playlists it watches are the fake host's (watched): empty but in the bound tables.
            if (!change.active && host.watches(change.ref)) note(change, true);
            if (!policyFirst && policy) policy(change);
        };
        host.onTracksChanged = [this](const std::vector<std::string> &paths) {
            // simplaylist_metadb_callback: the epoch first, whatever the tracks and whether or not a panel exists.
            metadbEpoch++;
            if (panels.empty()) return;
            m_changedTracks.insert(m_changedTracks.end(), paths.begin(), paths.end());
            changes.noteTracksChanged();
        };
    }

    // What the callbacks turn the host's payload into, while it's good. bound: the bound callback's note.
    void note(const FakeItemChange &change, bool bound = false) {
        switch (change.kind) {
            case FakeItemChange::Removing:
                break;  // not subscribed
            case FakeItemChange::Removed:
                changes.noteRemoved(change.ref, change.ranges, change.oldCount, change.newCount, bound);
                break;
            case FakeItemChange::Added:
                changes.noteInserted(change.ref, change.ranges[0].begin, change.ranges[0].end - change.ranges[0].begin,
                                     change.oldCount, bound);
                break;
            case FakeItemChange::Reordered:
                changes.noteReordered(change.ref, reorderedSpan(change.order.data(), change.order.size()),
                                      change.newCount, bound);
                break;
            case FakeItemChange::Modified:
            case FakeItemChange::Replaced:
                changes.noteModified(change.ref, change.ranges, change.newCount, bound);
                break;
        }
    }

    // markPlaylistDirty: by the number the callback is given, looked up at once while it's good, as
    // playlist_get_guid is. on_items_removing isn't subscribed: on_items_removed follows it.
    void markFor(const FakeItemChange &change) {
        if (change.kind == FakeItemChange::Removing) return;
        const std::optional<PlaylistRef> ref = host.refAt(change.playlist);
        if (!ref) return;
        lastMarks[*ref] = ++markSequence;
    }

    // Whether the playlist has a mark from after the read its entry's put went by.
    bool marked(const PlaylistRef &ref) const {
        const auto stamp = stamps.find(ref);
        const auto mark = lastMarks.find(ref);
        return stamp != stamps.end() && mark != lastMarks.end() && mark->second > stamp->second.readMarks;
    }

    // GroupCacheStore::lookup's freshness, for what layouts holds for this list.
    bool clean(const PlaylistRef &ref) const {
        const auto stamp = stamps.find(ref);
        return stamp != stamps.end() && !marked(ref) && stamp->second.epoch == metadbEpoch;
    }

    // GroupCacheStore::put: the layout, stamped at this epoch, with the marks from before readMarks cleared.
    void put(const PlaylistRef &ref, const GroupLayout &layout, uint64_t epoch, uint64_t readMarks) {
        layouts[ref] = layout;
        stamps[ref] = Stamp{epoch, readMarks};
    }

    // A later session: what's in memory goes, and what layouts holds is the files, never clean.
    void relaunch() {
        stamps.clear();
        lastMarks.clear();
        markSequence = 0;
        metadbEpoch = 1;
    }

    // flushPendingNow: what's waiting, to every panel, the same for each.
    void flushNow();

    // dispatchToControllers: the flush first, then the handler in each panel. Item events don't come
    // here: the flush has them, armed by the first note, the bound callback's too.
    void deliver(const FakeHeard &heard);

private:
    std::vector<std::string> m_changedTracks;
};

// The fakes a panel's session talks to, each for one panel, over what the panels share. The session in each Rig
// is the product's: these stand in for the controller's side of it, the host, detection and the layout cache.

// SdkPlaylistHost, on the shared fake host, counting the lists it takes for this panel: whole, and patched from the one
// before (E1).
class RigHost final : public PlaylistHost {
public:
    RigHost(FakePlaylistHost &host, int &snapshots, int &patches, int &mismatches)
        : m_host(host), m_snapshots(snapshots), m_patches(patches), m_mismatches(mismatches) {}
    std::optional<PlaylistRef> activePlaylist() override { return m_host.activePlaylist(); }
    bool exists(const PlaylistRef &ref) override { return m_host.exists(ref); }
    size_t itemCount(const PlaylistRef &ref) override { return m_host.itemCount(ref); }
    TrackListPtr snapshot(const PlaylistRef &ref) override {
        m_snapshots++;
        return handedOut(ref, m_host.snapshot(ref));
    }
    TrackListPtr snapshotPatched(const PlaylistRef &ref, TrackListPtr previous, const TrackPatch &patch,
                                 PatchOutcome *outcome) override {
        TrackListPtr now = m_host.snapshotPatched(ref, std::move(previous), patch, outcome);
        (*outcome == PatchOutcome::Patched ? m_patches : m_snapshots)++;
        if (*outcome == PatchOutcome::Mismatch) m_mismatches++;
        return handedOut(ref, std::move(now));
    }
    std::optional<size_t> focusItem(const PlaylistRef &ref) override { return m_host.focusItem(ref); }
    ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later) override {
        return m_host.mergeChangedTracks(earlier, later);
    }

    // How many of the lists handed out for this playlist are still held, by anyone: the host's handles they keep.
    size_t listsAlive(const PlaylistRef &ref) const {
        size_t alive = 0;
        for (const auto &[of, list] : m_lists) alive += (of == ref && !list.expired()) ? 1 : 0;
        return alive;
    }

private:
    TrackListPtr handedOut(const PlaylistRef &ref, TrackListPtr list) {
        if (list) m_lists.emplace_back(ref, list);
        return list;
    }

    FakePlaylistHost &m_host;
    int &m_snapshots;
    int &m_patches;
    int &m_mismatches;
    std::vector<std::pair<PlaylistRef, std::weak_ptr<const TrackList>>> m_lists;
};

// GroupDetectionService on FakeDetector: a window and a span read at once, a job and a lookup held until a test
// completes them. A job's answer takes the flush first, as the service's hop does, and is dropped if it was
// cancelled before or by that flush. A lookup's answer takes the flush first too. So does a failure, a job's or a
// lookup's whose worker threw, and a job's is dropped as its answer would be.
class RigDetection final : public LayoutDetector {
public:
    int applied = 0;   // job answers the session was given
    int dropped = 0;   // and those cancelled by then, which it never sees
    int finds = 0;     // lookups asked for
    int failures = 0;  // jobs and lookups whose worker threw, which the session was told of

    RigDetection(FakeDetector &fake, std::function<void()> flush) : m_fake(fake), m_flush(std::move(flush)) {
        m_fake.deliver = [this](uint64_t token, const GroupLayout &layout) { answered(token, layout); };
        m_fake.failed = [this](uint64_t token) { failedJob(token); };
    }

    GroupLayoutPtr detectWindowNow(const TrackListPtr &tracks, const GroupSpec &, size_t target, size_t before,
                                   size_t after) override {
        return m_fake.window(*fake(tracks), target, before, after);
    }
    GroupLayoutPtr detectSpanNow(const Job &job) override {
        return std::make_shared<const GroupLayout>(m_fake.spanNow(*fake(job.tracks), *job.base, *job.dirty));
    }
    void detectAsync(Job job, Done done, Failed failed) override {
        const uint64_t token = ++m_latest;
        m_done[token] = std::move(done);
        m_failed[token] = std::move(failed);
        m_fake.start(token, fake(job.tracks), job.base, job.dirty);
    }
    void cancelAll() override { m_latest++; }
    void findTracksAsync(TrackListPtr tracks, ChangedTracksPtr changed, Found found, Failed failed) override {
        finds++;
        m_fake.find(
            fake(tracks), std::move(changed),
            [this, found = std::move(found)](std::vector<IndexRange> positions) {
                m_flush();
                found(positions);
            },
            [this, failed = std::move(failed)] {
                m_flush();
                failures++;
                failed();
            });
    }

private:
    static std::shared_ptr<const FakeTrackList> fake(const TrackListPtr &tracks) {
        return std::dynamic_pointer_cast<const FakeTrackList>(tracks);
    }

    void answered(uint64_t token, const GroupLayout &layout) {
        const Done done = std::move(m_done[token]);
        m_done.erase(token);
        m_failed.erase(token);
        if (token == m_latest) m_flush();
        if (token != m_latest) {
            dropped++;
            return;
        }
        applied++;
        done(std::make_shared<const GroupLayout>(layout));
    }

    // The service's failure hop: nothing for a job cancelled by then, the flush first, and nothing for one that cancels.
    void failedJob(uint64_t token) {
        const Failed failed = std::move(m_failed[token]);
        m_failed.erase(token);
        m_done.erase(token);
        if (token == m_latest) m_flush();
        if (token != m_latest) {
            dropped++;
            return;
        }
        failures++;
        failed();
    }

    FakeDetector &m_fake;
    std::function<void()> m_flush;
    uint64_t m_latest = 0;
    std::unordered_map<uint64_t, Done> m_done;
    std::unordered_map<uint64_t, Failed> m_failed;
};

// The layout cache on what Shared holds: GroupCacheStore::lookup's freshness from its marks and stamps, and a put
// that ignores anything but a full layout. The stale average is this panel's to set, none by default.
class RigLayouts final : public LayoutStore {
public:
    std::optional<double> staleAverage;
    int cleanOpens = 0;  // lookups that found an entry clean, each of which goes up as it is

    explicit RigLayouts(Shared &shared) : m_shared(shared) {}

    std::optional<GroupCacheStore::Hit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount,
                                               uint64_t epoch) override {
        const auto entry = m_shared.layouts.find(ref);
        if (entry == m_shared.layouts.end() || entry->second.specKey != specKey || entry->second.itemCount != itemCount) {
            return std::nullopt;
        }
        GroupCacheStore::Hit hit;
        hit.layout = std::make_shared<const GroupLayout>(entry->second);
        const auto stamp = m_shared.stamps.find(ref);
        if (stamp == m_shared.stamps.end()) {
            hit.freshness = GroupCacheStore::Freshness::FromFile;
        } else if (m_shared.marked(ref)) {
            hit.freshness = GroupCacheStore::Freshness::Marked;
        } else {
            hit.freshness = stamp->second.epoch == epoch ? GroupCacheStore::Freshness::Clean
                                                         : GroupCacheStore::Freshness::OtherEpoch;
        }
        if (hit.clean()) cleanOpens++;
        return hit;
    }
    std::optional<double> staleAverageGroupSize(const PlaylistRef &) override { return staleAverage; }
    void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) override {
        if (full && full->isFull()) m_shared.put(ref, *full, validatedEpoch, readMarks);
    }
    void saveIfNeeded(const PlaylistRef &) override {}
    uint64_t markSequence() override { return m_shared.markSequence; }
    bool markedSince(const PlaylistRef &ref, uint64_t sequence) override {
        const auto mark = m_shared.lastMarks.find(ref);
        return mark != m_shared.lastMarks.end() && mark->second > sequence;
    }
    uint64_t metadbEpoch() override { return m_shared.metadbEpoch; }

private:
    Shared &m_shared;
};

// The controller's side: the clip view on FakeProbe, a push the probe derives, and its hooks as far as anything
// here reads them. The second run waits for Rig::secondRun, as the controller's waits for the next turn.
class RigViewport final : public ViewportProbe, public LayoutSink, public PanelHooks {
public:
    bool dragging = false;
    bool realFrame = true;  // -window of the view: false in loadView, when it has the placeholder's
    bool knobHeld = false;  // the scroller's knob, held: a live scroll with the button down
    int knobWatches = 0;    // the session asked the panel to watch for the knob's release (S23, FX4)
    int trackFilterHits = 0;  // lookups that found changed tracks in the list: decorations dropped for them
    std::vector<IndexRange> lastFound;  // where the last of them found them, the positions decorations go by
    std::vector<PlaylistRef> secondRuns;
    int landings = 0;       // opens that landed: where the controller reads the host's selection, focus and playing row
    size_t landedRows = 0;  // the rows up when the last of them landed, which those reads go by
    int activeOpens = 0;    // activeOpened: another active playlist opened, in a panel that follows it
    std::optional<PlaylistRef> lastLeft;  // the playlist the last of them left
    // The header sort category's mark (P9-7, D303), as the controller keeps it: showing() here, a flush and an open
    // from a host event in the Rig's handlers.
    SortMarkKeeper sortMark;
    // Each showing(): the playlist and whether the open switched to it, where the controller adopts a style (A.4).
    std::vector<std::pair<std::optional<PlaylistRef>, bool>> showings;

    RigViewport(FakeProbe &probe, FakeDetector &detector, Shared &shared)
        : m_probe(probe), m_detector(detector), m_shared(shared) {}

    // ViewportProbe
    std::optional<ScrollAnchor> capture() override { return m_probe.capture(); }
    void apply(const ScrollAnchor &anchor) override { m_probe.apply(anchor); }
    void center(size_t index) override { m_probe.center(index); }
    double viewportHeight() override { return m_probe.viewportHeight(); }
    double screenHeight() override { return 0; }
    double rowHeight() override { return m_probe.rowHeight(); }
    bool isDragSession() override { return dragging; }
    bool frameIsReal() override { return realFrame; }
    bool isKnobHeld() override { return knobHeld; }
    std::optional<double> offsetOf(size_t index) override {
        if (index >= m_probe.itemCount()) return std::nullopt;
        return -m_probe.screenOffset(index);
    }

    // LayoutSink
    void push(const GroupLayout &raw, size_t estimatedK, bool) override { m_probe.push(raw, estimatedK); }
    void pushDurations(const GroupLayout &) override {}
    void reload() override {}
    void redraw() override {}
    size_t groupCount() override { return m_probe.groupCount(); }

    // PanelHooks
    GroupSpec groupSpec() override { return m_detector.spec; }
    void openWillBegin() override { m_shared.log.push_back("open"); }
    void openBegan(const std::optional<PlaylistRef> &) override {}
    void leftPlaylist() override {}
    void rowsMayHaveMoved() override {}
    void showing(const std::optional<PlaylistRef> &ref, bool switching) override {
        sortMark.noteShowing(ref);
        showings.emplace_back(ref, switching);
    }
    void landed() override {
        landings++;
        landedRows = m_probe.itemCount();
    }
    void restoreEnded() override {}
    void scheduleSecondRun(const PlaylistRef &target) override { secondRuns.push_back(target); }
    void activeOpened(const std::optional<PlaylistRef> &left) override {
        activeOpens++;
        lastLeft = left;
    }
    void editFinished() override { m_shared.log.push_back("edit"); }
    void tracksChanged(const TrackList &, const std::vector<IndexRange> &positions, bool) override {
        trackFilterHits++;
        lastFound = positions;
    }
    // SimPlaylistCallbackManager::flushPendingNow, as the controller's side calls it.
    void flushNoted() override { m_shared.flushNow(); }
    void watchKnobRelease() override { knobWatches++; }

private:
    FakeProbe &m_probe;
    FakeDetector &m_detector;
    Shared &m_shared;
};

// A panel: the product's PlaylistViewportSession over the fakes above, with PlaylistCallbacks.mm's and the
// controller's wiring around it, which is Shared's fan-out and this class's handlers.
class Rig {
    std::unique_ptr<Shared> m_own;

public:
    Shared &shared;
    FakePlaylistHost &host;
    FakeAnchorStore &store;
    std::unordered_map<PlaylistRef, GroupLayout, PlaylistRefHash> &layouts;
    FakeProbe probe{testPolicy(), kViewport, kHeader};
    FakeDetector detector;
    int snapshots = 0;  // the list taken: handles copied on main
    int patches = 0;    // the list made from the one before and what the edits took from the playlist (E1)
    int patchMismatches = 0;  // of the whole copies, those where the list before wasn't the playlist's where it was looked at
    std::vector<size_t> rowsSeen;  // the item count a selection, focus, playback or queue handler read
    PlaylistChangesPtr lastFlush;  // what this panel was handed last

private:
    RigHost m_host{host, snapshots, patches, patchMismatches};
    RigDetection m_detection{detector, [this] { shared.flushNow(); }};
    RigLayouts m_layouts{shared};
    RigViewport m_viewport{probe, detector, shared};

public:
    PlaylistViewportSession session{m_host, store, m_layouts, m_detection, m_viewport, m_viewport, m_viewport};

    // The fakes' settings and what they counted, by the names the tables use.
    bool &dragging = m_viewport.dragging;
    bool &frameIsReal = m_viewport.realFrame;
    bool &knobHeld = m_viewport.knobHeld;
    std::optional<double> &staleAverage = m_layouts.staleAverage;  // staleAverageGroupSize: what the cache has
    const int &cleanOpens = m_layouts.cleanOpens;  // opens of a clean entry: no snapshot, fingerprint or validation
    const int &applied = m_detection.applied;      // detection results that came back and were taken
    const int &dropped = m_detection.dropped;      // and those that weren't
    const int &finds = m_detection.finds;          // lookups of where changed tracks are, asked off main
    const int &failures = m_detection.failures;    // jobs and lookups whose worker threw, told to the session
    const int &trackFilterHits = m_viewport.trackFilterHits;
    const std::vector<IndexRange> &lastFound = m_viewport.lastFound;
    const int &landings = m_viewport.landings;
    const size_t &landedRows = m_viewport.landedRows;
    const int &activeOpens = m_viewport.activeOpens;
    const std::optional<PlaylistRef> &lastLeft = m_viewport.lastLeft;
    std::vector<std::pair<std::optional<PlaylistRef>, bool>> &showings = m_viewport.showings;
    // And what the session counted.
    const int &opens = session.counts().opens;
    const int &edits = session.counts().edits;
    const int &inlineSpans = session.counts().inlineSpans;
    const int &asyncSpans = session.counts().asyncSpans;
    const int &findsDropped = session.counts().findsDropped;
    const int &corrections = session.counts().corrections;
    const int &layoutWrites = session.counts().layoutWrites;
    const int &knobWaits = session.counts().knobWaits;
    const int &knobWatches = m_viewport.knobWatches;
    const RefreshPlan::Kind &lastPlan = session.counts().lastPlan;
    SortMarkKeeper &sortMark = m_viewport.sortMark;

    Rig() : m_own(std::make_unique<Shared>()), shared(*m_own), host(shared.host), store(shared.store), layouts(shared.layouts) {
        start();
    }
    // Another panel, on the same host. Both are on the active playlist, as every panel is.
    explicit Rig(Shared &onSameHost)
        : shared(onSameHost), host(shared.host), store(shared.store), layouts(shared.layouts) {
        start();
    }
    ~Rig() { shared.panels.erase(std::remove(shared.panels.begin(), shared.panels.end(), this), shared.panels.end()); }
    Rig(const Rig &) = delete;
    Rig &operator=(const Rig &) = delete;

    PlaylistRef add(const std::string &name, size_t tracks = kTracks) {
        return host.createPlaylist(name, fakeAlbumTracks(tracks, kGroupSize, name));
    }

    // The hops to main, in order: each event goes where PlaylistCallbacks.mm sends it, and posted
    // blocks, the flush's among them, run in their places.
    void pump() {
        host.pumpHeard([this](const FakeHeard &heard) { shared.deliver(heard); });
    }

    // A handler's part for one event, in this panel. ref: where a selection or focus change was heard, as the fan-out
    // passes it (Shared::deliver).
    void handle(FakeEvent event, const std::optional<PlaylistRef> &ref = std::nullopt, bool bound = false) {
        switch (event) {
            case FakeEvent::PlaylistCreated:
            case FakeEvent::PlaylistsRemoved:
            case FakeEvent::PlaylistsReordered:
            case FakeEvent::PlaylistSwitched:
                // -handlePlaylistSetChanged and -handlePlaylistSwitched: an open there ends a header sort's mark.
                if (session.openIfDifferent()) sortMark.noteOpened();
                break;
            case FakeEvent::SelectionChanged:
            case FakeEvent::FocusChanged:
                // -handleSelectionChangedInPlaylist:bound: and -handleFocusChanged:to:inPlaylist:bound:, which act only
                // on a change the session takes (D207).
                if (!session.takesChangeIn(ref, bound)) break;
                [[fallthrough]];
            case FakeEvent::PlaybackNewTrack:
            case FakeEvent::PlaybackStopped:
            case FakeEvent::QueueChanged:
                // Each reads the rows: the selection's indexes, the focus row, the playing row, the
                // queue's numbers. Which rows they are is what's looked at.
                rowsSeen.push_back(probe.itemCount());
                shared.log.push_back(fakeEventName(event));
                break;
            case FakeEvent::ItemsAdded:
            case FakeEvent::ItemsRemoved:
            case FakeEvent::ItemsReordered:
            case FakeEvent::ItemsModified:
            case FakeEvent::PlaylistRenamed:
                break;
        }
    }

    // -applyPlaylistChanges:changedTracks:, a header sort's mark after the session's part (-headerSortNoteChanges:).
    void applyChanges(const PlaylistChangesPtr &changes, const std::vector<std::string> &changedTracks) {
        lastFlush = changes;
        session.applyChanges(*changes, changedTracks.empty() ? nullptr : std::make_shared<const FakeChangedTracks>(changedTracks));
        sortMark.noteFlush(changes->deltas);
    }

    // -undoWithHeaderSortMark with own_window on (P9-8, N4, P9-8b): restore is the host's undo as the commands make it.
    // What the callbacks noted is flushed first; with no live mark whose sort made the undo point, the undo alone.
    // Otherwise armed as the panel's own reorder, the undo, its flush at once, and, if that flush held nothing for the
    // panel (the arming still there: the active playlist's undo, D303), the list opened again right there through
    // openIfDifferent, the mark ended on true; then the arming cleared, whatever happened.
    void undoWithSortMark(const std::function<void()> &restore) {
        shared.flushNow();
        const std::optional<SortMark> &mark = sortMark.mark();
        if (!mark || !mark->madeUndoPoint) {
            restore();
            return;
        }
        session.expectOwnReorder(mark->ref);
        restore();
        shared.flushNow();
        if (session.ownReorderExpected() && session.openIfDifferent()) sortMark.noteOpened();
        session.clearOwnReorder();
    }

    // Lookups first, as their answers can start spans, then jobs, until nothing's left.
    void completeEverything() {
        while (detector.pendingFinds() > 0 || detector.pendingJobs() > 0) {
            detector.completeFinds();
            detector.completeAll();
        }
    }

    void settle() {
        pump();
        completeEverything();
    }

    void openSettled(const PlaylistRef &ref) {
        host.activate(ref);
        settle();
    }

    // -loadView's rebuild: a panel made while a playlist is active opens it.
    void loadView() { session.open(); }

    // As if a full detection had finished in an earlier session: a file, which is never clean.
    void cacheLayout(const PlaylistRef &ref) {
        const auto tracks = host.fakeSnapshot(ref);
        layouts[ref] = detector.detect(*tracks);
        shared.stamps.erase(ref);
    }

    // The controller's block on the next turn, for each open that asked for it since the last.
    void secondRun() {
        const std::vector<PlaylistRef> runs = std::move(m_viewport.secondRuns);
        m_viewport.secondRuns.clear();
        for (const PlaylistRef &target : runs) session.secondRun(target);
    }

    // -applySettings:classes:, with what the controller's view takes in between, apply.
    void changeSettings(unsigned classes, const std::function<void()> &apply, bool headerResized = false) {
        const std::optional<ScrollAnchor> anchor = session.beginSettingsChange();
        apply();
        session.endSettingsChange(anchor, classes, headerResized);
    }

    // -liveScrollDidEnd:, the knob let go: the flag first, then what waited for it.
    void releaseKnob() {
        knobHeld = false;
        session.liveScrollEnded();
    }

    // The controller's watch while anything waits, firing: the knob test as it reads now, whatever the live scroll's
    // end has done.
    void knobWatchFires() { session.knobMayHaveBeenReleased(); }

    // on_quit's part in a panel: -persistPositionForQuit, -cancelGroupDetection, -releaseTracksForQuit.
    void quit() {
        session.persistForQuit();
        session.cancelDetection();
        session.releaseForQuit();
    }

    void resetCounts() {
        probe.anchorsApplied = 0;
        probe.centersApplied = 0;
        session.resetCounts();
        m_layouts.cleanOpens = 0;
        snapshots = 0;
        patches = 0;
        patchMismatches = 0;
        m_detection.finds = 0;
        m_detection.applied = 0;
        m_detection.dropped = 0;
        m_detection.failures = 0;
        m_viewport.trackFilterHits = 0;
        m_viewport.landings = 0;
        m_viewport.landedRows = 0;
        m_viewport.activeOpens = 0;
        rowsSeen.clear();
        detector.headerCalls = 0;
        detector.windowReads = 0;
        detector.spanReads = 0;
        shared.log.clear();
        shared.flushes = 0;
    }

    // What's up, as the session holds it, and what it still has to read.
    const GroupLayout &shown() const { return session.raw(); }
    // Lists of that playlist's handed out by the host and held by anyone still.
    size_t listsAlive(const PlaylistRef &ref) const { return m_host.listsAlive(ref); }
    const std::optional<IndexRange> &shownDirty() const { return session.rawDirty(); }
    size_t estimatedK() const { return session.estimatedK(); }
    bool spanOut() const { return session.job() == PlaylistViewportSession::Job::Span; }
    bool continuationOut() const { return session.job() == PlaylistViewportSession::Job::Continuation; }
    bool validationOut() const { return session.job() == PlaylistViewportSession::Job::Validation; }
    uint64_t shownEpoch() const { return session.rawEpoch(); }
    uint64_t shownMarks() const { return session.rawMarks(); }

private:
    void start() {
        shared.panels.push_back(this);
        detector.spec.headerPattern = "%album%";
    }
};

void Shared::flushNow() {
    changes.flushPendingNow([this](const PlaylistChangesPtr &flushed) {
        flushes++;
        lastFlush = flushed;
        log.push_back("flush");
        const std::vector<std::string> changedTracks = std::move(m_changedTracks);
        m_changedTracks.clear();
        for (Rig *panel : std::vector<Rig *>(panels)) panel->applyChanges(flushed, changedTracks);
    });
}

void checkDriftAt(const Rig &rig, int count, int32_t drift, Correction kind, bool waited, const char *what,
                  const char *file, int line) {
    g_checks++;
    const PlaylistViewportSession::Counts &counts = rig.session.counts();
    if (counts.drifts != count || counts.lastDrift != drift || counts.lastDriftKind != kind ||
        counts.lastDriftWaited != waited) {
        FAIL_AT(file, line, "%s: %d drifts, the last %d at correction %d, waited %d; expected %d, %d at %d, waited %d", what,
                counts.drifts, counts.lastDrift, (int)counts.lastDriftKind, counts.lastDriftWaited ? 1 : 0, count, drift,
                (int)kind, waited ? 1 : 0);
    }
}

void Shared::deliver(const FakeHeard &heard) {
    switch (heard.event) {
        case FakeEvent::ItemsAdded:
        case FakeEvent::ItemsRemoved:
        case FakeEvent::ItemsReordered:
        case FakeEvent::ItemsModified:
        case FakeEvent::PlaylistRenamed:  // nothing subscribes to it
            return;
        default:
            break;
    }
    if (panels.empty()) return;
    // The bound callback's carries its playlist; the panels' own callback's the active one only while the bound
    // callback exists (activeRefForBoundPanels), which it does while a playlist is watched.
    const std::optional<PlaylistRef> ref = heard.bound || !host.watched.empty() ? heard.ref : std::nullopt;
    flushNow();
    for (Rig *panel : std::vector<Rig *>(panels)) panel->handle(heard.event, ref, heard.bound);
}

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

// D21's drift as the session worked it out for the probe's anchor_drift: how many corrections marked one, and the last
// one's size in 1/100 px, its correction and whether it waited for the knob.
void checkDriftAt(const Rig &rig, int count, int32_t drift, Correction kind, bool waited, const char *what,
                  const char *file, int line);
#define CHECK_DRIFT(rig, count, drift, kind, waited, what) \
    checkDriftAt(rig, count, drift, kind, waited, what, __FILE__, __LINE__)

std::optional<ScrollAnchor> landedFor(const Rig &rig, const PlaylistRef &ref) {
    const auto it = rig.store.landed.find(ref);
    return it == rig.store.landed.end() ? std::nullopt : std::optional<ScrollAnchor>(it->second);
}

bool isCurrent(const Rig &rig, const PlaylistRef &ref) {
    return rig.session.current() == std::optional<PlaylistRef>(ref);
}

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

// What ran on main, in order, leaving out anything not named.
std::string logOf(const Shared &shared, const std::vector<std::string> &names) {
    std::string out;
    for (const std::string &entry : shared.log) {
        if (std::find(names.begin(), names.end(), entry) == names.end()) continue;
        if (!out.empty()) out += " ";
        out += entry;
    }
    return out;
}

std::vector<FakeTrack> tracksOf(Rig &rig, const PlaylistRef &ref) {
    std::vector<FakeTrack> tracks;
    const auto snapshot = rig.host.fakeSnapshot(ref);
    for (size_t i = 0; i < snapshot->count(); i++) tracks.push_back(snapshot->track(i));
    return tracks;
}

// How many groups the whole list has now, as detection would find them.
size_t groupsNow(Rig &rig, const PlaylistRef &ref) {
    const int headerCalls = rig.detector.headerCalls;
    const size_t groups = rig.detector.detect(*rig.host.fakeSnapshot(ref)).groupStarts.count;
    rig.detector.headerCalls = headerCalls;
    return groups;
}

// simplaylist_finder_open_policy and runFinderOpenOverride on the fake: the real detector, its blocks
// posted where that code dispatches them, and the override's edits made the way the host makes them.
// playlist_undo_restore is a clear and then the old tracks added at 0, as the M4 probe saw.
class FinderPolicy {
public:
    int behavior = 1;        // 1 appends to the active playlist, 2 sends to another
    bool redoAfter = false;  // playlist_is_redo_available after the add: true for an undo
    int overrides = 0;
    std::optional<PlaylistRef> target;

    FinderPolicy(Shared &shared, std::vector<FakeTrack> previous) : m_shared(shared), m_previous(std::move(previous)) {
        shared.policy = [this](const FakeItemChange &change) { heard(change); };
    }
    ~FinderPolicy() { m_shared.policy = nullptr; }
    FinderPolicy(const FinderPolicy &) = delete;
    FinderPolicy &operator=(const FinderPolicy &) = delete;

private:
    void heard(const FakeItemChange &change) {
        FakePlaylistHost &host = m_shared.host;
        switch (change.kind) {
            case FakeItemChange::Removing:
                if (change.newCount != 0 || !change.active || behavior == 0) return;
                m_detector.noteRemoving(change.playlist, false);
                break;
            case FakeItemChange::Removed:
                if (change.newCount != 0 || !change.active) return;
                m_detector.noteCleared(change.playlist);
                host.post([this] {
                    m_shared.log.push_back("disarm");
                    m_detector.disarm();
                });
                break;
            case FakeItemChange::Added: {
                if (!m_detector.isArmedFor(change.playlist)) return;
                const IndexRange added = change.ranges[0];
                if (!m_detector.noteAdded(change.playlist, added.begin, added.end - added.begin, redoAfter)) return;
                if (behavior == 0) return;
                const auto snapshot = host.fakeSnapshot(change.ref);
                std::vector<FakeTrack> handles;
                for (size_t i = added.begin; i < added.end; i++) handles.push_back(snapshot->track(i));
                const PlaylistRef ref = change.ref;
                host.post([this, ref, handles] { run(ref, handles); });
                break;
            }
            default:
                break;
        }
    }

    void run(const PlaylistRef &ref, const std::vector<FakeTrack> &handles) {
        FakePlaylistHost &host = m_shared.host;
        m_shared.log.push_back("override");
        overrides++;
        m_detector.setSuppressed(true);
        if (host.activePlaylist() == std::optional<PlaylistRef>(ref) && holdsExactly(ref, handles)) {
            // Behavior 2 finds or makes its playlist before it touches the active one.
            if (behavior == 2 && !target) target = host.createPlaylist("Finder", {});
            host.removeTracks(ref, 0, host.itemCount(ref));
            host.insertTracks(ref, 0, m_previous);
            host.insertTracks(behavior == 2 ? *target : ref, FakePlaylistHost::kAtEnd, handles);
        }
        host.post([this] {
            m_shared.log.push_back("unsuppress");
            m_detector.setSuppressed(false);
        });
    }

    bool holdsExactly(const PlaylistRef &ref, const std::vector<FakeTrack> &handles) {
        const auto snapshot = m_shared.host.fakeSnapshot(ref);
        if (snapshot->count() != handles.size()) return false;
        for (size_t i = 0; i < handles.size(); i++) {
            if (snapshot->track(i).path != handles[i].path) return false;
        }
        return true;
    }

    Shared &m_shared;
    std::vector<FakeTrack> m_previous;
    FinderOpenDetector m_detector;
};

// A bound panel's target (PlaylistTarget.h): the playlist the table names, none included, as a jl_bind=guid panel's
// names its playlist while it exists.
class FakeTarget final : public PlaylistTarget {
public:
    std::optional<PlaylistRef> ref;
    int resolves = 0;
    std::optional<PlaylistRef> resolve() override {
        resolves++;
        return ref;
    }
};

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
        CHECK(r.session.established(), "a window is real geometry, so the intent is spent");
        CHECK_EQ(r.probe.centersApplied, 1, "centered");
        CHECK_EQ(r.probe.anchorsApplied, 0, "the saved anchor wasn't applied");
        CHECK_CENTERED(r, 900, "on the target");
        CHECK_EQ(r.detector.pendingJobs(), 1, "the rest of the list is still detecting");

        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "the rest came in");
        CHECK_EQ(r.probe.centersApplied, 1, "not centered again");
        CHECK_EQ(r.probe.anchorsApplied, 1, "only the correction holding the viewport");
        CHECK_CENTERED(r, 900, "no later jump, no drift");

        const auto stored = landedFor(r, b);
        const auto top = r.probe.capture();
        CHECK_ANCHOR(stored, top->index, top->offset, "what's stored is where it ended, not 500");
    }
    {
        // Past anchor + 200, which is as far as the sync prefix read, so a center there used to drift
        // at the merge (D57).
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {500, 0};
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, kTracks - 100);
        r.host.activate(b);
        r.pump();
        CHECK(r.probe.trackInDetectedGroup(kTracks - 100), "the window went to the target, not the anchor");
        CHECK_EQ(r.probe.centersApplied, 1, "centered once");
        CHECK_EQ(r.probe.anchorsApplied, 0, "no anchor");
        CHECK_CENTERED(r, kTracks - 100, "on the target");
        r.detector.completeAll();
        CHECK_CENTERED(r, kTracks - 100, "and no drift");
    }
    {
        // A list so short the window is all of it. Validation is all that's left, for the cache.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B", 40);
        r.store.landed[b] = {5, 0};
        r.openSettled(a);
        r.resetCounts();

        r.session.requestCenter(b, 30);
        r.host.activate(b);
        r.pump();
        CHECK_EQ(r.probe.groupCount(), 40 / kGroupSize, "every group is a real one");
        CHECK_EQ(r.probe.detectedGroupCount(), 40 / kGroupSize, "all of them");
        CHECK_EQ(r.detector.pendingJobs(), 1, "validation is on its way");
        CHECK_EQ(r.probe.centersApplied, 1, "centered once");
        const double y = r.probe.y();
        r.detector.completeAll();
        CHECK_DOUBLE_EQ(r.probe.y(), y, "and nothing moves");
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
        CHECK(r.session.established(), "a window spends the intent");
        CHECK_EQ(r.probe.centersApplied, 1, "centered");
        CHECK_CENTERED(r, 900, "on the target");

        r.detector.completeAll();
        CHECK_EQ(r.probe.centersApplied, 1, "not centered again");
        CHECK_EQ(r.probe.anchorsApplied, 1, "only the correction holding the viewport");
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
        const auto landed = r.probe.capture();
        r.host.activate(c);
        r.pump();
        CHECK_ANCHOR(r.session.anchorFor(b), landed->index, landed->offset, "where it landed is a position, and it's kept");
        CHECK_EQ(r.store.savesFor(b), 1, "and stored");

        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "B's job is dropped");
        CHECK_EQ(r.applied, 1, "C's isn't");

        r.host.activate(b);
        r.settle();
        CHECK_CENTERED(r, 900, "back where it landed, by its anchor");
    }

    g_context = "b: first visit, nothing aimed at it";
    {
        // D57 and D71: no draw at the outgoing playlist's pixel offset, as an open leaves on screen what
        // the first draw shows.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1500, 0);
        r.host.activate(b);
        r.pump();
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "the top");
        CHECK(r.probe.trackInDetectedGroup(0), "with a real group");
        r.detector.completeAll();
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "and it stays there");
        CHECK_TOP(r, 0, -kHeader, "the first header isn't pushed off screen");
    }

    g_context = "b: first visit, with a focus";
    {
        // D9: one fallback everywhere.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.host.setFocus(b, 900);
        r.openSettled(a);
        r.probe.userScrollToTrack(1500, 0);
        r.host.activate(b);
        r.pump();
        CHECK_CENTERED(r, 900, "the focused track, for the first draw");
        CHECK(r.probe.trackInDetectedGroup(900), "with a real group");
        r.detector.completeAll();
        CHECK_CENTERED(r, 900, "and after");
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
        CHECK_EQ(r.store.savesFor(a), 1, "for A only where it landed, stored as B opened, and nothing from its job");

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

        // A panel made now holds nothing, as a later launch's doesn't, so it reads the store.
        Rig restarted(r.shared);
        r.host.activate(a);
        r.pump();
        CHECK(isCurrent(restarted, a), "cold start has somewhere to go");
        CHECK(restarted.session.established(), "and has landed");
        CHECK_TOP(restarted, 1503, 7, "at A's saved position");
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
        // Until S22 the controller's early return for an empty list left the position unestablished, and
        // only a restore set it, so an ungrouped playlist filled while open saved no position when it was
        // left (D57).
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

    g_context = "j: emptied while the whole list detects";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.session.requestCenter(b, 900);
        r.host.activate(b);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 1, "detecting");

        r.host.removeTracks(b, 0, kTracks);
        r.settle();
        CHECK_EQ(r.dropped, 1, "what it found is dropped");
        CHECK(r.session.established(), "nothing to land on");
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
        CHECK_EQ(r.probe.anchorsApplied, 1, "anchor applied once");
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
        CHECK_EQ(r.probe.anchorsApplied, 1, "applied once");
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
        CHECK_EQ(r.probe.anchorsApplied, 1, "applied once");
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
        // D57 and D71, for a layout that's up as well: its first draw isn't at the outgoing pixel offset.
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
        CHECK(r.probe.detectedGroupCount() < kTracks / kGroupSize, "a window, not the file");
        CHECK_TOP(r, 300, 5, "at the anchor all the same");
    }

    g_context = "k: a layout whose tracks have moved";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[b] = {300, 5};
        r.cacheLayout(b);
        r.host.moveTracks(b, 0, 5, 1000);
        r.host.pump([](FakeEvent) {});
        r.openSettled(a);
        r.resetCounts();

        r.host.activate(b);
        r.pump();
        CHECK(r.probe.detectedGroupCount() < kTracks / kGroupSize, "the fingerprint says so: a window");
        CHECK(r.detector.headerCalls > 0, "which reads, on main");
        CHECK_TOP(r, 300, 5, "at the anchor");
    }

    // The cached layout has the old order's count and starts, so it would pass its checks. Since S20 the
    // edit is read where it is, and before then a refresh detected the whole list again.
    g_context = "k: a refresh keeps away from the cache";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.activate(a);
        r.settle();
        r.resetCounts();

        r.host.moveTracks(a, 0, 5, 50);
        r.pump();
        CHECK_EQ(r.opens, 0, "it doesn't open again");
        CHECK_EQ(r.inlineSpans, 1, "it reads what moved");
        CHECK(equalRaw(r.shown(), r.detector.detect(*r.host.fakeSnapshot(a))), "and that's what's on screen");
        CHECK_TOP(r, 1503, 7, "with the viewport held");
    }
}

void tableL() {
    g_context = "l: a hit, and validation finds a difference above the anchor";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.retagUnseen(a, 10, 12, "tagged since");

        r.host.activate(a);
        r.pump();
        CHECK_TOP(r, 1503, 7, "what the file says, at the anchor");
        const size_t groups = r.probe.groupCount();
        const double y = r.probe.y();

        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "one correction");
        CHECK_EQ(r.layoutWrites, 1, "written");
        CHECK_EQ(r.probe.groupCount(), groups + 1, "with the new group");
        CHECK_TOP(r, 1503, 7, "the anchor hasn't moved on screen");
        CHECK(r.probe.y() > y, "though everything above it has");
        CHECK_EQ(r.probe.anchorsApplied, 2, "the landing, and the correction holding it");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "what's stored is what's on screen");
    }

    g_context = "l: a difference in the anchor's own group";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.retagUnseen(a, 1500, 1503, "tagged since");

        r.host.activate(a);
        r.pump();
        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "one correction");
        CHECK_TOP(r, 1503, 7, "the anchor hasn't moved");
    }

    g_context = "l: the user has scrolled by the time it lands";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.retagUnseen(a, 10, 12, "tagged since");

        r.host.activate(a);
        r.pump();
        r.probe.userScrollToTrack(1000, 3);
        r.detector.completeAll();
        CHECK_TOP(r, 1000, 3, "the live viewport, not the saved anchor");
        CHECK_ANCHOR(landedFor(r, a), 1000, 3, "and that's what's stored");
    }
}

void tableM() {
    g_context = "m: a hit, and validation finds no difference";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);

        r.host.activate(a);
        r.pump();
        const double y = r.probe.y();
        const int savesBefore = r.store.totalSaves;
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "it came back");
        CHECK_EQ(r.corrections, 0, "no commit");
        CHECK_EQ(r.layoutWrites, 0, "no write");
        CHECK_EQ(r.store.totalSaves, savesBefore, "no anchor written either");
        CHECK_EQ(r.probe.anchorsApplied, 1, "only the landing");
        CHECK_DOUBLE_EQ(r.probe.y(), y, "nothing moved");
    }

    g_context = "m: a window that was all of the list";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 40);
        r.store.landed[a] = {5, 0};
        r.host.activate(a);
        r.pump();
        const double y = r.probe.y();
        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "this one does take what's new: the fingerprint, for the cache");
        CHECK_EQ(r.layoutWrites, 1, "and it's written");
        CHECK_DOUBLE_EQ(r.probe.y(), y, "with nothing moved");
    }
}

void tableN() {
    g_context = "n: a saved anchor past the end, on a miss";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {kTracks + 50, 12};
        r.host.activate(a);
        r.pump();
        CHECK(r.session.established(), "landed");
        CHECK(r.probe.atDocumentEnd(), "at the end of the list");
        CHECK(r.probe.trackInDetectedGroup(kTracks - 1), "with its real groups, as the window went to the last track");
        const double offset = r.probe.screenOffset(kTracks - 1);
        r.detector.completeAll();
        CHECK(r.probe.atDocumentEnd(), "and after");
        CHECK_DOUBLE_EQ(r.probe.screenOffset(kTracks - 1), offset, "the same pixels");
        CHECK_EQ(r.probe.groupCount(), kTracks / kGroupSize, "with all its groups");
    }

    g_context = "n: on a hit";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {kTracks + 50, 12};
        r.cacheLayout(a);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.detector.headerCalls, 0, "no detection on main");
        CHECK(r.probe.atDocumentEnd(), "at the end of the list");
    }

    g_context = "n: an anchor on the last track keeps its offset";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {kTracks - 1, -3};
        r.host.activate(a);
        r.pump();
        CHECK_ANCHOR(r.session.anchorFor(a), kTracks - 1, -3, "it's still there, so it isn't clamped");
        CHECK(r.probe.atDocumentEnd(), "though the document's end clamps where it lands");
    }

    g_context = "n: a center and a focus past the end";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.session.requestCenter(b, kTracks + 50);
        r.host.activate(b);
        r.pump();
        CHECK(r.probe.trackInDetectedGroup(kTracks - 1), "a center goes to the last track");
        CHECK(r.probe.atDocumentEnd(), "which clamps at the end");

        Rig fresh;
        const PlaylistRef c = fresh.add("C");
        fresh.host.setFocus(c, kTracks + 50);
        fresh.host.activate(c);
        fresh.pump();
        CHECK_DOUBLE_EQ(fresh.probe.y(), 0, "a focus past the end counts as none, so the top");
    }
}

// What S18 is for, and tests nothing a hit does: a window, then the whole list, with what's on screen held.
void tableMiss() {
    g_context = "miss: a deep anchor";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};

        r.host.activate(a);
        r.pump();
        CHECK(r.session.established(), "a window is real geometry, so the intent is spent");
        CHECK_TOP(r, 1503, 7, "the first draw is at the anchor");
        CHECK_EQ(r.probe.anchorsApplied, 1, "applied once");
        CHECK(r.probe.trackInDetectedGroup(1503), "with a real group");
        CHECK(r.probe.trackInDetectedGroup(1503 - kWindowTracksBefore), "and what the window goes back to");
        CHECK(r.probe.trackInDetectedGroup(1503 + kWindowAfter), "and on to");
        CHECK(!r.probe.trackInDetectedGroup(0), "and not the rest");
        CHECK_EQ(r.probe.itemCount(), kTracks, "though every track has its row");
        CHECK_EQ(r.detector.pendingJobs(), 1, "the rest is detecting");
        CHECK_EQ(r.layoutWrites, 0, "and a window is never written");
        CHECK_EQ(r.store.totalSaves, 0, "and neither is its position yet");

        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "one correction");
        CHECK_EQ(r.probe.anchorsApplied, 2, "the landing, and the correction holding it");
        CHECK_TOP(r, 1503, 7, "the anchor hasn't moved on screen");
        CHECK_EQ(r.probe.groupCount(), kTracks / kGroupSize, "all the groups are real");
        CHECK_EQ(r.probe.detectedGroupCount(), kTracks / kGroupSize, "and known to be");
        CHECK_EQ(r.layoutWrites, 1, "the whole list is written");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "with its position");
    }

    g_context = "miss: what it reads doesn't depend on how deep";
    {
        const auto readsAt = [](size_t anchor) {
            Rig r;
            const PlaylistRef a = r.add("A");
            r.store.landed[a] = {anchor, 0};
            r.host.activate(a);
            r.pump();
            return r.detector.windowReads;
        };
        CHECK_EQ(readsAt(1500), readsAt(500), "the same at 1,500 as at 500");
        CHECK(readsAt(500) <= kWindowTracksBefore + 1 + kWindowAfter + 2 * 64, "the window and its margins");
        CHECK(readsAt(10) <= readsAt(500), "and no more near the start");
    }

    g_context = "miss: a saved position stays after the whole list is in, and the next open hits";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.openSettled(b);
        r.resetCounts();

        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.detector.headerCalls, 0, "a hit now: no detection on main");
        CHECK_TOP(r, 1503, 7, "at the same place");
    }

    g_context = "miss: the user scrolls past the window before the rest comes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {300, 5};
        r.host.activate(a);
        r.pump();

        CHECK(!r.probe.trackInDetectedGroup(1800), "where it goes is estimated");
        r.probe.userScrollToTrack(1800, 3);
        CHECK_TOP(r, 1800, 3, "the rows are there all the same");
        r.detector.completeAll();
        CHECK_TOP(r, 1800, 3, "and the track it's on doesn't move when the groups come");
        CHECK_ANCHOR(landedFor(r, a), 1800, 3, "what's stored is where it is now");
    }

    g_context = "miss: the user scrolls to the top of what's estimated";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.probe.scrollTo(0);
        r.detector.completeAll();
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "still at the top");
        CHECK_TOP(r, 0, -kHeader, "with the first header showing");
    }

    g_context = "miss: an estimate that's off doesn't move what's held";
    {
        for (const double stale : {2.0, 8.0, 64.0}) {
            Rig r;
            const PlaylistRef a = r.add("A");
            r.staleAverage = stale;
            r.store.landed[a] = {1503, 7};
            r.host.activate(a);
            r.pump();
            CHECK_TOP(r, 1503, 7, "at the anchor");
            r.detector.completeAll();
            CHECK_TOP(r, 1503, 7, "and after");
        }
    }

    g_context = "miss: a group longer than the walk's cap";
    {
        // A target in the middle of 6,000 tracks of one group, with the group start out of the cap's reach.
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(6000, 6000, "Long");
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {3000, 5};
        r.host.activate(a);
        r.pump();
        CHECK_TOP(r, 3000, 5, "at the anchor, with a window that couldn't find its group's start");
        CHECK(r.detector.windowReads <= kWindowTracksBefore + 1 + kWindowAfter + 2 * kWindowWalkCap, "and no further than the caps");
        CHECK(r.probe.groupCount() > 1, "what's outside is estimated");
        CHECK_EQ(r.probe.detectedGroupCount(), 1, "and a cut group is the one real one");
        r.detector.completeAll();
        CHECK_TOP(r, 3000, 5, "and it's held when the whole list comes");
        CHECK_EQ(r.probe.groupCount(), 1, "with the one group");
    }

    // A list short enough for its window to read all of it, with no file of its own: validation finds the groups the
    // window did, and swaps in its answer with the fingerprint. Nothing's estimated in a full layout, so once that's in
    // the panel is idle and the background builder may start (FX5). It used to keep the window's K, with no window left
    // to correct, and the builder waited for as long as the user stayed on the list.
    for (const std::optional<double> stale : {std::optional<double>(), std::optional<double>(3.0)}) {
        g_context = stale ? "miss: a window that read the whole list, a stale layout's K" : "miss: a window that read the whole list";
        Rig r;
        const PlaylistRef a = r.add("A", 40);
        r.staleAverage = stale;
        r.host.activate(a);
        r.pump();
        CHECK(r.shown().isFull(), "the window is the whole list");
        CHECK_EQ(r.estimatedK(), 0, "so nothing's estimated");
        CHECK(r.validationOut(), "validation reads it for the file");
        CHECK(!r.session.idleForBackgroundBuild(), "and the builder waits for that");
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "validation's answer");
        CHECK(equalRaw(r.shown(), r.layouts[a]) && r.shown().fingerprint == r.layouts[a].fingerprint,
              "the same groups, with the fingerprint, cached");
        CHECK_EQ(r.estimatedK(), 0, "still nothing estimated");
        CHECK(r.session.idleForBackgroundBuild(), "and the panel is idle");
    }

    g_context = "miss: a refresh with the window up";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.probe.userScrollToTrack(1504, 2);

        r.host.removeTracks(a, kTracks - 5, kTracks);
        r.pump();
        CHECK_TOP(r, 1504, 2, "the viewport is the position, and a new window goes around it");
        CHECK(r.probe.trackInDetectedGroup(1504), "with its real group");
        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "the old list's answer is dropped");
        CHECK_EQ(r.applied, 1, "the new one's isn't");
        CHECK_TOP(r, 1504, 2, "and it's held through that");
        CHECK_EQ(r.probe.itemCount(), kTracks - 5, "on the list as it is");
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
        CHECK(r.session.established(), "landed on the first frame, though its second run is still to come");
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
        taller.frameIsReal = false;
        openAtTheEnd(taller, kViewport * 3);
        CHECK(taller.probe.y() < real.probe.y(), "one apply on a taller frame stops short of the end");
        taller.secondRun();
        CHECK_FLOAT_EQ(taller.probe.y(), real.probe.y(), "and the second run, on the real frame, gets there");
    }

    g_context = "v: the same on a miss, as an open with no layout file goes";
    {
        const auto openAtTheEnd = [](Rig &r, double firstHeight) {
            const PlaylistRef a = r.add("A");
            r.store.landed[a] = {kTracks - 1, 0};
            r.frameIsReal = false;
            r.probe.resizeViewport(firstHeight);
            r.host.activate(a);
            r.pump();
            r.probe.resizeViewport(kViewport);
        };
        Rig real;
        openAtTheEnd(real, kViewport);
        Rig taller;
        openAtTheEnd(taller, kViewport * 3);
        CHECK(taller.probe.y() < real.probe.y(), "one apply stops short");
        taller.secondRun();
        CHECK_FLOAT_EQ(taller.probe.y(), real.probe.y(), "and the second run gets there");
        taller.detector.completeAll();
        CHECK(taller.probe.atDocumentEnd(), "and it's held through the whole list");
    }

    g_context = "v: a first visit on a miss before the real frame";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.host.setFocus(a, 900);
        r.frameIsReal = false;
        r.probe.resizeViewport(kViewport / 3);
        r.host.activate(a);
        r.pump();
        r.probe.resizeViewport(kViewport);
        r.secondRun();
        CHECK_CENTERED(r, 900, "centered by the frame it has now");
        r.detector.completeAll();
        CHECK_CENTERED(r, 900, "and held");
    }

    g_context = "v: with its real frame, an open lands once";
    {
        const auto opened = [](Rig &r) {
            const PlaylistRef a = r.add("A");
            const PlaylistRef b = r.add("B");
            r.store.landed[b] = {300, 5};
            r.openSettled(a);
            r.probe.resetApplied();
            r.host.activate(b);
            r.pump();
        };
        Rig miss;
        opened(miss);
        CHECK_EQ(miss.probe.anchorsApplied, 1, "a miss, once");
        miss.secondRun();
        CHECK_EQ(miss.probe.anchorsApplied, 1, "with no second run");

        Rig hit;
        const PlaylistRef a = hit.add("A");
        const PlaylistRef b = hit.add("B");
        hit.store.landed[b] = {300, 5};
        hit.cacheLayout(b);
        hit.openSettled(a);
        hit.probe.resetApplied();
        hit.host.activate(b);
        hit.pump();
        CHECK_EQ(hit.probe.anchorsApplied, 1, "a hit, once");
        hit.secondRun();
        CHECK_EQ(hit.probe.anchorsApplied, 1, "with no second run");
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

// An open lands before it returns: landed() is where the controller reads the host's selection, focus and playing row,
// so a panel made mid-playback shows them from its first draw (C7). On an active playlist with tracks every open calls
// it once, with the rows up, whichever way it goes; with nothing active or an empty playlist it isn't called. A panel
// is made here as -loadView makes it, on the placeholder's frame, so its second run is still to come.
void tableLanded() {
    g_context = "landed: a panel made on a cached layout";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.activate(a);
        r.frameIsReal = false;
        r.loadView();
        CHECK_EQ(r.probe.groupCount(), kTracks / kGroupSize, "a hit, with all the groups up");
        CHECK(r.validationOut(), "and validation on its way");
        CHECK_EQ(r.landings, 1, "landed once before the open returned");
        CHECK_EQ(r.landedRows, kTracks, "with the playlist's rows up");
        r.secondRun();
        r.settle();
        CHECK_EQ(r.opens, 1, "no other open");
        CHECK_EQ(r.landings, 1, "and no other landing: not the second run, the switch event or validation");
    }

    g_context = "landed: a panel made with no layout file";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.frameIsReal = false;
        r.loadView();
        CHECK(r.probe.detectedGroupCount() < kTracks / kGroupSize, "a window");
        CHECK(r.continuationOut(), "with the rest on its way");
        CHECK_EQ(r.landings, 1, "landed once before the open returned");
        CHECK_EQ(r.landedRows, kTracks, "with the playlist's rows up, estimated beyond the window");
        r.secondRun();
        r.settle();
        CHECK_EQ(r.opens, 1, "no other open");
        CHECK_EQ(r.landings, 1, "and no other landing: not the second run, the switch event or the correction");
    }

    g_context = "landed: a panel made on an ungrouped playlist";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.detector.spec.headerPattern = "";
        r.host.activate(a);
        r.frameIsReal = false;
        r.loadView();
        CHECK_EQ(r.probe.groupCount(), 0, "flat");
        CHECK_EQ(r.detector.pendingJobs(), 0, "with no detection");
        CHECK_EQ(r.landings, 1, "landed once before the open returned");
        CHECK_EQ(r.landedRows, kTracks, "with the playlist's rows up");
        r.secondRun();
        r.settle();
        CHECK_EQ(r.opens, 1, "no other open");
        CHECK_EQ(r.landings, 1, "and no other landing");
    }

    g_context = "landed: a refresh of the one on screen, its groups kept";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.session.open();
        CHECK(r.validationOut(), "validated, with the groups kept");
        CHECK_EQ(r.landings, 1, "landed once before the open returned");
        CHECK_EQ(r.landedRows, kTracks, "with the playlist's rows up");
    }

    g_context = "landed: nothing active";
    {
        Rig r;
        r.add("A");
        r.loadView();
        CHECK_EQ(r.opens, 1, "an open, to nothing");
        CHECK_EQ(r.landings, 0, "with nothing to land on");
    }
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.activate(std::nullopt);
        r.settle();
        CHECK_EQ(r.opens, 1, "a switch to nothing");
        CHECK_EQ(r.landings, 0, "doesn't land");
    }

    g_context = "landed: an empty playlist";
    {
        Rig r;
        const PlaylistRef e = r.add("E", 0);
        r.host.setFocus(e, 3);
        r.host.activate(e);
        r.loadView();
        CHECK_EQ(r.opens, 1, "an open of it");
        CHECK_EQ(r.landings, 0, "with no rows to land on");
    }
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef e = r.add("E", 0);
        r.openSettled(a);
        r.resetCounts();
        r.host.activate(e);
        r.settle();
        CHECK_EQ(r.opens, 1, "a switch to it");
        CHECK_EQ(r.landings, 0, "doesn't land");
    }
}

// showing()'s switching flag (display-profiles design A.4 case b): the controller adopts the incoming playlist's style on a
// switch, the first open included, and never on a refresh of the playlist on screen or an open to none.
void tableShowingSwitch() {
    g_context = "showing: switching";
    Rig r;
    const PlaylistRef a = r.add("A");
    const PlaylistRef b = r.add("B");
    r.host.activate(a);
    r.loadView();
    r.settle();
    CHECK(!r.showings.empty(), "the first open showed A");
    CHECK(r.showings.front().first == std::optional<PlaylistRef>(a), "A first");
    CHECK(r.showings.front().second, "a first open is a switch");

    r.showings.clear();
    r.session.open();
    r.settle();
    CHECK_EQ(r.showings.size(), 1, "one showing for the refresh");
    CHECK(!r.showings.back().second, "a refresh of A is no switch");

    r.showings.clear();
    r.host.activate(b);
    r.settle();
    CHECK_EQ(r.showings.size(), 1, "one showing for the switch");
    CHECK(r.showings.back().first == std::optional<PlaylistRef>(b) && r.showings.back().second, "a switch to B");

    r.showings.clear();
    r.host.activate(std::nullopt);
    r.settle();
    CHECK_EQ(r.showings.size(), 1, "one showing for none");
    CHECK(!r.showings.back().first.has_value() && !r.showings.back().second, "none is no switch");

    r.showings.clear();
    r.host.activate(a);
    r.settle();
    CHECK(!r.showings.empty() && r.showings.back().second, "back to A from none: a switch");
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

void testLandingRules() {
    g_context = "restoreIntentFor";
    PlaylistRef ref;
    ref.bytes[0] = 7;
    const ScrollAnchor anchor{30, 1.5};
    const struct {
        const char *what;
        size_t count;
        std::optional<size_t> center;
        std::optional<ScrollAnchor> anchor;
        std::optional<size_t> focus;
        RestoreIntent::Kind kind;
        size_t index;
        double offset;
    } kRows[] = {
        {"a center beats all", 100, 70, anchor, 5, RestoreIntent::Center, 70, 0},
        {"an anchor beats the focus", 100, std::nullopt, anchor, 5, RestoreIntent::Anchor, 30, 1.5},
        {"the focus", 100, std::nullopt, std::nullopt, 5, RestoreIntent::FocusFallback, 5, 0},
        {"nothing: the first track", 100, std::nullopt, std::nullopt, std::nullopt, RestoreIntent::FocusFallback, 0, 0},
        {"a center past the end: the last", 100, 500, anchor, 5, RestoreIntent::Center, 99, 0},
        {"an anchor past the end loses its offset", 20, std::nullopt, anchor, 5, RestoreIntent::Anchor, 19, 0},
        {"an anchor at the last track keeps it", 31, std::nullopt, anchor, 5, RestoreIntent::Anchor, 30, 1.5},
        {"a focus past the end counts as none", 3, std::nullopt, std::nullopt, 5, RestoreIntent::FocusFallback, 0, 0},
    };
    for (const auto &row : kRows) {
        const auto landing = restoreIntentFor(ref, row.count, row.center, row.anchor, row.focus);
        CHECK(landing.has_value(), row.what);
        if (!landing) continue;
        CHECK(landing->ref == ref, row.what);
        CHECK(landing->kind == row.kind, row.what);
        CHECK_EQ(landing->index, row.index, row.what);
        CHECK_DOUBLE_EQ(landing->offset, row.offset, row.what);
    }
    CHECK(!restoreIntentFor(ref, 0, 3, anchor, 1).has_value(), "no items: nowhere to land");

    g_context = "windowTracksAfter";
    CHECK_EQ(windowTracksAfter(300, 0, 22), 55, "a placeholder's 300 pt: the floor's 1,200 pt");
    CHECK_EQ(windowTracksAfter(0, 0, 22), 55, "no height at all: the same");
    CHECK_EQ(windowTracksAfter(1000, 0, 22), 91, "above the floor: two screens");
    CHECK_EQ(windowTracksAfter(300, 1600, 22), 73, "a screen taller than the floor");
    CHECK_EQ(windowTracksAfter(300, 1000, 22), 55, "and one that isn't");
    CHECK_EQ(windowTracksAfter(300, 0, 40), 30, "goes by the row");
    CHECK_EQ(windowTracksAfter(300, 0, 0), 1200, "no row height yet can't divide by zero");

    g_context = "openNeedsSecondRun";
    const struct {
        bool switching, centered, frameIsReal, wanted;
        const char *what;
    } kRuns[] = {
        {true, false, false, true, "a first load: no real frame yet"},
        {true, false, true, false, "a switch in a window that has one"},
        {true, true, false, false, "a center is spent, and a second run would go to the anchor"},
        {false, false, false, false, "a refresh keeps its viewport"},
        {false, false, true, false, "a refresh keeps its viewport"},
    };
    for (const auto &row : kRuns) {
        CHECK_EQ(openNeedsSecondRun(row.switching, row.centered, row.frameIsReal), row.wanted, row.what);
    }
}

// Ungrouped lists here, so an open lands at once and only its landing moves the viewport.
void testLandingPrecedence() {
    g_context = "rules: a center beats an anchor beats the focus beats the top";
    const auto ungrouped = [](Rig &r) {
        r.detector.spec.headerPattern = "";
        const PlaylistRef other = r.add("Other");
        r.openSettled(other);
        r.probe.userScrollToTrack(900, 3);
        return r.add("A");
    };
    {
        Rig r;
        const PlaylistRef a = ungrouped(r);
        r.openSettled(a);
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "nothing else: the first track, at the top");
    }
    {
        Rig r;
        const PlaylistRef a = ungrouped(r);
        r.host.setFocus(a, 600);
        r.openSettled(a);
        CHECK_CENTERED(r, 600, "the focus");
    }
    {
        Rig r;
        const PlaylistRef a = ungrouped(r);
        r.host.setFocus(a, 600);
        r.store.landed[a] = {300, 5};
        r.openSettled(a);
        CHECK_TOP(r, 300, 5, "the stored anchor beats the focus");
    }
    {
        Rig r;
        const PlaylistRef a = ungrouped(r);
        r.host.setFocus(a, 600);
        r.store.landed[a] = {300, 5};
        CHECK(r.session.requestCenter(a, 700), "a center for a playlist not on screen waits for it");
        r.openSettled(a);
        CHECK_CENTERED(r, 700, "and beats the anchor");
        const auto landed = r.probe.capture();
        r.host.activate(r.host.refAt(0));
        r.settle();
        r.openSettled(a);
        CHECK_TOP(r, landed->index, landed->offset, "used once: back where it landed");
    }
    {
        Rig r;
        const PlaylistRef a = ungrouped(r);
        r.openSettled(a);
        r.probe.userScrollToTrack(1200, 3);
        r.host.activate(r.host.refAt(0));
        r.settle();
        r.store.landed[a] = {300, 5};
        r.openSettled(a);
        CHECK_TOP(r, 1200, 3, "what's held beats the store");
    }
}

void testCenterLifetime() {
    g_context = "rules: a center for another playlist dies if something else opens first";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        r.openSettled(a);
        r.session.requestCenter(b, 900);
        r.openSettled(c);
        r.openSettled(b);
        CHECK_DOUBLE_EQ(r.probe.y(), 0, "B opens at its top");
    }

    g_context = "rules: a center for the playlist on screen is at once";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        CHECK(!r.session.requestCenter(a, 900), "nothing to activate");
        CHECK_EQ(r.probe.centersApplied, 1, "centered");
        CHECK_CENTERED(r, 900, "on the track");
        CHECK_EQ(r.opens, 0, "with no open");
    }
}

// D21's mark: a correction's drift from the anchor's offset before to its track's offset after, in 1/100 px.
void testAnchorDrift() {
    g_context = "anchor drift";
    CHECK_EQ(anchorDriftCentipixels(-5, -5.0), 0, "held");
    CHECK_EQ(anchorDriftCentipixels(-5, -7.0), 200, "a row 5 px below the top now 7 px below it moved 2 px down");
    CHECK_EQ(anchorDriftCentipixels(3, 4.5), -150, "and one that went up is negative");
    CHECK_EQ(anchorDriftCentipixels(0, -0.004), 0, "under half a hundredth is 0");
    CHECK_EQ(anchorDriftCentipixels(0, -0.006), 1, "and over it a hundredth");
    CHECK_EQ(anchorDriftCentipixels(0, std::nullopt), kAnchorDriftNoRow, "no row after");
}

void testPersisting() {
    g_context = "rules: what quit stores";
    {
        Rig r;
        r.add("A");
        r.quit();
        CHECK_EQ(r.store.totalSaves, 0, "nothing current: nothing");
    }
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.quit();
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "the viewport");
    }
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        const int before = r.store.savesFor(a);
        r.host.removePlaylist(a);
        r.quit();
        CHECK_EQ(r.store.savesFor(a), before, "a playlist that's gone: nothing");
    }
}


// --- Coalescing (S19): tables q and r, and the cases around them ---

void tableQ() {
    // Since S20 the flush applies the list's deltas where they are, and the metadb's tracks are looked for
    // off main. A span that the same flush's tracks could add to waits for their lookup, so the two are one
    // span, one detection: the design's "one job".
    g_context = "q: 10 metadb events and 1 modified in one turn";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();

        const auto tracks = r.host.fakeSnapshot(a);
        for (size_t i = 0; i < 9; i++) r.host.tracksChanged({tracks->track(1500 + i).path});
        r.host.retag(a, 1490, 1493, "tagged since");  // its metadb note, then its modify
        r.pump();
        CHECK_EQ(r.shared.flushes, 1, "one flush");
        CHECK_EQ(r.lastFlush->trackChanges, 10, "with all ten metadb notes");
        CHECK_EQ(r.lastFlush->modifications, 1, "and the modify");
        CHECK_EQ(r.opens, 0, "no open");
        CHECK_EQ(r.edits, 1, "one refresh");
        CHECK_EQ(r.finds, 1, "one lookup");
        CHECK(r.shownDirty().has_value(), "the modify waits for it");
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "so nothing's read yet");
        CHECK_EQ(r.detector.pendingJobs(), 0, "and nothing detects");

        r.completeEverything();
        CHECK_EQ(r.trackFilterHits, 1, "decorations dropped once, for what's in the list");
        CHECK_EQ(r.inlineSpans, 1, "one span over both");
        CHECK_EQ(r.asyncSpans, 0, "on main, a few groups");
        CHECK_EQ(r.applied + r.dropped, 0, "and no job");
        CHECK(!r.shownDirty().has_value(), "nothing left to read");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "as the whole list has it");
        CHECK_TOP(r, 1503, 7, "and the viewport held");
    }

    g_context = "q: a tag edit's two events, in either order";
    for (const bool metadbFirst : {true, false}) {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();

        r.host.retag(a, 10, 12, "tagged since", metadbFirst);
        r.pump();
        CHECK_EQ(r.shared.flushes, 1, "one flush");
        CHECK_EQ(r.opens, 0, "no open, where each event had one before S19");
        CHECK_EQ(r.edits, 1, "one refresh");
        CHECK_EQ(r.finds, 1, "one lookup");
        r.completeEverything();
        CHECK_EQ(r.inlineSpans, 1, "one span");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "with the edit in it");
    }

    g_context = "q: the same in two turns";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();

        r.host.retag(a, 10, 12, "tagged since");
        r.pump();
        r.host.retag(a, 20, 22, "tagged later");
        r.pump();
        CHECK_EQ(r.shared.flushes, 2, "a flush a turn");
        CHECK_EQ(r.edits, 2, "a refresh each");
        CHECK_EQ(r.opens, 0, "and no open");
        r.completeEverything();
        CHECK(r.inlineSpans >= 1 && r.inlineSpans <= 2, "a span or two");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "with both edits");
        CHECK(!r.shownDirty().has_value(), "nothing left to read");
    }

    g_context = "q: metadb notes about tracks the list on screen hasn't got";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.resetCounts();

        r.host.tracksChanged({r.host.fakeSnapshot(b)->track(0).path});
        r.pump();
        CHECK_EQ(r.shared.flushes, 1, "flushed");
        CHECK_EQ(r.finds, 1, "looked for");
        CHECK_EQ(r.opens + r.edits, 0, "and nothing refreshes");
        CHECK_EQ(r.detector.pendingJobs(), 1, "and the correction is still on its way");
        r.detector.completeFinds();
        CHECK_EQ(r.trackFilterHits, 0, "none of them here");
        CHECK_EQ(r.detector.pendingJobs(), 1, "so it's left alone");
        r.detector.completeAll();
        CHECK_EQ(r.dropped, 0, "not dropped");
        CHECK_EQ(r.applied, 1, "but taken");
    }

    g_context = "q: a burst of one-by-one removals";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();

        for (int i = 0; i < 100; i++) r.host.removeTracks(a, 0, 1);
        r.pump();
        CHECK_EQ(r.shared.flushes, 1, "one flush");
        CHECK_EQ(r.lastFlush->removals, 100, "of a hundred events");
        CHECK_EQ(r.lastFlush->deltas.size(), 1, "one delta");
        CHECK_EQ(r.lastFlush->deltas[0].edits.size(), 1, "holding one removal");
        CHECK_EQ(r.edits, 1, "one refresh");
        CHECK_EQ(r.inlineSpans, 1, "one span");
        CHECK_EQ(r.probe.itemCount(), kTracks - 100, "of the list as it is");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "grouped as it is");
    }

    g_context = "q: a replaced item is a modify";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();

        r.host.replaceTracks(a, 20, fakeAlbumTracks(2, 2, "other"));
        r.pump();
        CHECK_EQ(r.edits, 1, "a refresh");
        CHECK_EQ(r.lastFlush->modifications, 1, "for a modify");
        CHECK_EQ(r.lastFlush->deltas[0].edits[0].kind, PlaylistEdit::Modify, "in the delta too");
        CHECK_EQ(r.inlineSpans, 1, "read at once, with no metadb note to wait for");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "and the new tracks' groups come up");
    }
}

void tableR() {
    // What the host does on a Finder open: a clear, then an add at 0, in one turn.
    const auto openFromFinder = [](Rig &r, const PlaylistRef &ref, const std::vector<FakeTrack> &imported) {
        r.host.removeTracks(ref, 0, r.host.itemCount(ref));
        r.host.insertTracks(ref, 0, imported);
    };
    const std::vector<std::string> order = {"flush", "override", "unsuppress"};
    const auto imported = fakeAlbumTracks(7, kGroupSize, "imported");

    // With per-event blocks the order was: refreshes of the replacement, the override, refreshes of
    // its edits, unsuppress. Each run of refreshes is one flush now, and the override still comes
    // after the first and its edits' flush before unsuppress. Which callback the host calls first
    // moves the disarm, not that.
    g_context = "r: clear then add in one turn, Finder override on: append";
    for (const bool policyFirst : {false, true}) {
        Rig r;
        r.shared.policyFirst = policyFirst;
        const PlaylistRef a = r.add("A", 40);
        r.openSettled(a);
        FinderPolicy policy(r.shared, tracksOf(r, a));
        r.resetCounts();

        openFromFinder(r, a, imported);
        r.pump();
        CHECK_EQ(policy.overrides, 1, "the override ran once");
        CHECK_STR(logOf(r.shared, order), "flush override flush unsuppress", "in the order it had");
        CHECK_EQ(r.opens, 2, "a refresh each side of it");
        CHECK_EQ(r.host.itemCount(a), 47, "the old tracks, then the imported ones");
        CHECK_EQ(r.probe.itemCount(), 47, "and that's what's on screen");
        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "the replacement's job is dropped");
        CHECK_EQ(r.applied, 1, "the end's is taken");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "grouped as the whole list is");
    }

    g_context = "r: send to another playlist";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 40);
        r.openSettled(a);
        FinderPolicy policy(r.shared, tracksOf(r, a));
        policy.behavior = 2;
        r.resetCounts();

        openFromFinder(r, a, imported);
        r.pump();
        CHECK_EQ(policy.overrides, 1, "once");
        CHECK_STR(logOf(r.shared, order), "flush override flush unsuppress", "in the order it had");
        CHECK(policy.target.has_value(), "the other playlist made");
        CHECK_EQ(r.host.itemCount(*policy.target), 7, "with the imported tracks");
        CHECK_EQ(r.host.itemCount(a), 40, "and this one as it was");
        CHECK(isCurrent(r, a), "still on screen");
        r.detector.completeAll();
        CHECK_EQ(r.probe.itemCount(), 40, "with its own tracks");
    }

    g_context = "r: override off";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 40);
        r.openSettled(a);
        FinderPolicy policy(r.shared, tracksOf(r, a));
        policy.behavior = 0;
        r.resetCounts();

        openFromFinder(r, a, imported);
        r.pump();
        CHECK_EQ(policy.overrides, 0, "no override");
        CHECK_STR(logOf(r.shared, order), "flush", "one flush");
        CHECK_EQ(r.probe.itemCount(), 7, "of the replacement");
    }

    g_context = "r: clear and add in two turns";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 40);
        r.openSettled(a);
        FinderPolicy policy(r.shared, tracksOf(r, a));
        r.resetCounts();

        r.host.removeTracks(a, 0, 40);
        r.pump();
        r.host.insertTracks(a, 0, imported);
        r.pump();
        CHECK_EQ(policy.overrides, 0, "the disarm came between, so it isn't a Finder open");
        CHECK_STR(logOf(r.shared, order), "flush flush", "a flush a turn");
        CHECK_EQ(r.probe.itemCount(), 7, "what was added");
    }

    g_context = "r: an undo looks like one and is left alone";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 40);
        r.openSettled(a);
        FinderPolicy policy(r.shared, tracksOf(r, a));
        policy.redoAfter = true;
        r.resetCounts();

        openFromFinder(r, a, imported);
        r.pump();
        CHECK_EQ(policy.overrides, 0, "redo after the add: an undo");
        CHECK_EQ(r.opens, 1, "one refresh");
    }

    g_context = "r: two panels";
    {
        Rig r;
        Rig second(r.shared);
        const PlaylistRef a = r.add("A", 40);
        r.openSettled(a);
        second.detector.completeAll();
        FinderPolicy policy(r.shared, tracksOf(r, a));
        r.resetCounts();
        second.resetCounts();

        openFromFinder(r, a, imported);
        r.pump();
        CHECK_EQ(policy.overrides, 1, "one override, however many panels");
        CHECK_EQ(r.opens, 2, "a refresh each side in one panel");
        CHECK_EQ(second.opens, 2, "and in the other");
        CHECK_EQ(second.probe.itemCount(), 47, "both on the list as it ends");
    }
}

// Every SDK-event handler takes what's waiting before it reads the rows, so it doesn't matter
// whether its block or the flush's hop comes first.
void tableFlushFirst() {
    for (const FakeEvent event : {FakeEvent::SelectionChanged, FakeEvent::FocusChanged, FakeEvent::PlaybackNewTrack,
                                  FakeEvent::PlaybackStopped, FakeEvent::QueueChanged}) {
        g_context = std::string("flush first: ") + fakeEventName(event) + " queued before an edit in its turn";
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();

        r.host.hostEvent(event);
        r.host.insertTracks(a, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.rowsSeen.size(), 1, "handled once");
        CHECK_EQ(r.rowsSeen.empty() ? 0 : r.rowsSeen[0], kTracks + 5, "on the rows after the edit");
        CHECK_STR(logOf(r.shared, {"flush", "open", "edit", fakeEventName(event)}),
                  std::string("flush edit ") + fakeEventName(event), "its flush first");
        CHECK_EQ(r.edits, 1, "and the hop after it had nothing left");
        CHECK_EQ(r.opens, 0, "with no open");
    }

    g_context = "flush first: a switch, then an edit of the playlist it switched to";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.resetCounts();

        r.host.activate(b);
        r.host.insertTracks(b, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.opens, 1, "one open");
        CHECK(isCurrent(r, b), "which is the switch");
        CHECK_EQ(r.probe.itemCount(), kTracks + 5, "with the edit in it");
    }

    g_context = "flush first: an edit, then a switch";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1000, 3);
        r.resetCounts();

        r.host.insertTracks(a, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.host.activate(b);
        r.pump();
        CHECK(r.lastFlush && r.lastFlush->deltas.size() == 1 && r.lastFlush->deltas[0].ref == a,
              "the old playlist's delta, first");
        CHECK_EQ(r.opens, 1, "and its flush opened B");
        CHECK(isCurrent(r, b), "B");
        CHECK_ANCHOR(r.session.anchorFor(a), 1000, 3, "A's position kept on the way out");
    }

    g_context = "flush first: a playlist made, then an edit";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();

        r.host.createPlaylist("C", {});
        r.host.insertTracks(a, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.edits, 1, "one refresh");
        CHECK_EQ(r.opens, 0, "with no open");
        CHECK(isCurrent(r, a), "and no switch");
        CHECK_EQ(r.probe.itemCount(), kTracks + 5, "with the edit");
    }
}

// A flush while detection is out restarts it, and an answer from before the edit is never put up.
void tableInFlight() {
    g_context = "in flight: an edit while a window's correction detects";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.detector.pendingJobs(), 1, "the correction's job is out");

        r.host.retag(a, 1500, 1503, "tagged since");
        r.pump();
        CHECK_EQ(r.opens, 2, "the open, then, as the edit is in the window, a window read again");
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "which is what the plan said");
        CHECK_TOP(r, 1503, 7, "where the viewport is");
        CHECK(r.probe.trackInDetectedGroup(1503), "with real groups around it");
        CHECK_EQ(r.detector.pendingJobs(), 2, "and a new job");

        r.completeEverything();
        // Until S22 the Rig sent the tag edit's lookup and dropped it at its answer, where the controller never
        // sent it, as the open read the list after the change.
        CHECK_EQ(r.finds, 0, "no lookup goes out: the window was read after the change");
        CHECK_EQ(r.opens, 2, "so no third read");
        CHECK_EQ(r.dropped, 1, "the job from before the edit is dropped");
        CHECK_EQ(r.applied, 1, "the one after it taken");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "so what's up has the edit");
        CHECK_TOP(r, 1503, 7, "and the viewport held");
    }

    g_context = "in flight: the answer is on its way to main when an edit comes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();

        r.host.retag(a, 10, 12, "tagged since");  // its flush is queued behind the answer
        r.detector.complete(0);
        CHECK_EQ(r.dropped, 1, "the answer took the flush first, and the refresh cancelled it");
        CHECK_EQ(r.corrections, 0, "so the list from before the edit never went up");
        CHECK_EQ(r.lastPlan, RefreshPlan::ShiftWindow, "the edit's far from the window, so it stays");
        CHECK_EQ(r.edits, 1, "that flush's refresh");
        CHECK_EQ(r.opens, 1, "with no read of a window");
        r.pump();
        CHECK_EQ(r.edits, 1, "and the hop found nothing left");
        r.completeEverything();
        CHECK_EQ(r.applied, 1, "the new answer is taken");
        CHECK_EQ(r.probe.groupCount(), groupsNow(r, a), "with the edit in it");
        CHECK_TOP(r, 1503, 7, "with the viewport held throughout");
    }

    g_context = "in flight: a metadb note about other tracks costs the answer nothing";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();

        r.host.tracksChanged({r.host.fakeSnapshot(b)->track(0).path});
        r.detector.complete(0);
        CHECK_EQ(r.shared.flushes, 1, "the flush ran first");
        CHECK_EQ(r.dropped, 0, "not dropped");
        CHECK_EQ(r.applied, 1, "taken");
        CHECK_EQ(r.opens, 1, "and nothing refreshed");
        r.detector.completeFinds();
        CHECK_EQ(r.trackFilterHits, 0, "its lookup finds none of them");
    }

    g_context = "in flight: a hit's validation, and tracks added before its answer lands";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.activate(a);
        r.pump();

        r.host.insertTracks(a, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.detector.complete(0);
        CHECK_EQ(r.dropped, 1, "the old list's answer is dropped");
        r.settle();
        CHECK_EQ(r.applied, 1, "the new list's taken");
        CHECK_EQ(r.probe.itemCount(), kTracks + 5, "on the list as it is");
        CHECK_TOP(r, 1503, 7, "at the anchor");
    }

    g_context = "in flight: two panels on one playlist";
    {
        Rig first;
        Rig second(first.shared);
        const PlaylistRef a = first.add("A");
        first.store.landed[a] = {1503, 7};
        first.host.activate(a);
        first.pump();
        second.probe.userScrollToTrack(800, 3);

        first.host.retag(a, 10, 12, "tagged since");
        first.pump();
        CHECK_EQ(first.shared.flushes, 1, "one flush");
        CHECK(first.lastFlush && first.lastFlush == second.lastFlush, "the same changes handed to both");
        CHECK_EQ(first.edits, 1, "a refresh in one");
        CHECK_EQ(second.edits, 1, "and in the other");
        CHECK_EQ(first.opens + second.opens, 2, "with no window read again, as the edit is far from both");

        first.completeEverything();
        second.completeEverything();
        CHECK_EQ(first.dropped, 1, "each drops its old job");
        CHECK_EQ(second.dropped, 1, "both");
        CHECK_EQ(first.applied + second.applied, 2, "and takes its new one");
        CHECK_TOP(first, 1503, 7, "each keeps its own viewport");
        CHECK_TOP(second, 800, 3, "the other's too");
    }
}

// --- Incremental (S20): table x, an edit while a window's up, budgets, and P2, P3 and P6 through the flush ---

// What a full scan has inside [begin, end), as a window of it would have them.
GroupLayout sliceOf(const GroupLayout &full, size_t begin, size_t end) {
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
    for (NSUInteger g = 0; g < full.groupStarts.count; g++) {
        const size_t start = (size_t)full.groupStarts[g].integerValue;
        if (start < begin || start >= end) continue;
        [groupStarts addObject:full.groupStarts[g]];
        [groupHeaders addObject:full.groupHeaders[g]];
    }
    for (NSUInteger s = 0; s < full.subgroupStarts.count; s++) {
        const size_t start = (size_t)full.subgroupStarts[s].integerValue;
        if (start < begin || start >= end) continue;
        [subgroupStarts addObject:full.subgroupStarts[s]];
        [subgroupHeaders addObject:full.subgroupHeaders[s]];
    }
    GroupLayout slice = makeGroupLayout(full.itemCount, end, groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
    slice.detectedBegin = begin;
    return slice;
}

// The whole of what's up against the oracle: groups, durations and spec.
bool sameAsWholeList(Rig &r, const PlaylistRef &ref) {
    const GroupLayout whole = r.detector.detect(*r.host.fakeSnapshot(ref));
    return equalRaw(r.shown(), whole) && [r.shown().groupDurations isEqualToArray:whole.groupDurations] &&
           r.shown().specKey == whole.specKey;
}

std::string pathAt(Rig &r, const PlaylistRef &ref, size_t index) {
    return r.host.fakeSnapshot(ref)->track(index).path;
}

// Whether the cache holds what an open would take for the list as it is, by its count and fingerprint,
// though its groups aren't the whole list's.
bool cacheMisleads(Rig &r, const PlaylistRef &ref) {
    const auto entry = r.layouts.find(ref);
    if (entry == r.layouts.end()) return false;
    const auto tracks = r.host.fakeSnapshot(ref);
    const GroupLayout &cached = entry->second;
    const bool hit = cached.itemCount == tracks->count() &&
                     layoutFingerprint(cached.groupStarts, cached.itemCount, *tracks) == cached.fingerprint;
    return hit && !equalRaw(cached, r.detector.detect(*tracks));
}

void tableX() {
    // The viewport is at track 1503, 7 pt down into it. Groups of 5, so 1503 is in the group 1500 to 1504.
    const auto opened = [](Rig &r) {
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        return a;
    };

    g_context = "x: insert above the viewport";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        const std::string top = pathAt(r, a, 1503);
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_TOP(r, 1508, 7, "the track on screen holds, five further on");
        CHECK_STR(pathAt(r, a, 1508), top, "and it's the same track");
        CHECK_EQ(r.opens, 0, "with no open");
        CHECK_EQ(r.inlineSpans, 1, "one span, on main");
        CHECK(sameAsWholeList(r, a), "and the groups are the whole list's");
        CHECK_EQ(r.detector.pendingJobs(), 0, "with nothing off main");
        CHECK_ANCHOR(r.session.anchorFor(a), 1508, 7, "the held anchor moved with it");
    }

    g_context = "x: remove above the viewport";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        const std::string top = pathAt(r, a, 1503);
        r.host.removeTracks(a, 100, 110);
        r.pump();
        CHECK_TOP(r, 1493, 7, "the track on screen holds, ten back");
        CHECK_STR(pathAt(r, a, 1493), top, "the same track");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "x: remove the anchor track";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        const std::string next = pathAt(r, a, 1504);
        r.host.removeTracks(a, 1503, 1504);
        r.pump();
        CHECK_TOP(r, 1503, 7, "its next survivor takes its place");
        CHECK_STR(pathAt(r, a, 1503), next, "which is the track that was after it");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "x: remove the anchor's whole group";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        const std::string next = pathAt(r, a, 1505);
        r.host.removeTracks(a, 1500, 1505);
        r.pump();
        CHECK_TOP(r, 1500, 7, "the next group's first track");
        CHECK_STR(pathAt(r, a, 1500), next, "the next survivor");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "x: insert at the anchor track";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        r.host.insertTracks(a, 1503, fakeAlbumTracks(2, kGroupSize, "new"));
        r.pump();
        CHECK_TOP(r, 1505, 7, "the track holds and the new ones go above it");
    }

    g_context = "x: insert and remove below the viewport";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        r.host.insertTracks(a, 1800, fakeAlbumTracks(5, kGroupSize, "new"));
        r.host.removeTracks(a, 1900, 1910);
        r.pump();
        CHECK_TOP(r, 1503, 7, "nothing moves");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK_EQ(r.shared.flushes, 1, "one flush");
        CHECK_EQ(r.lastFlush->deltas.size(), 1, "one delta");
        CHECK_EQ(r.lastFlush->deltas[0].edits.size(), 2, "of two edits");
    }

    g_context = "x: remove the last tracks, the anchor among them";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        r.host.removeTracks(a, 1400, kTracks);
        r.pump();
        CHECK_EQ(r.probe.itemCount(), 1400, "the list's shorter");
        CHECK(r.probe.atDocumentEnd(), "and the view at its end");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "x: ungrouped, insert above the viewport";
    {
        Rig r;
        r.detector.spec.headerPattern = "";
        const PlaylistRef a = opened(r);
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_TOP(r, 1508, 7, "the track holds there too");
        CHECK_EQ(r.opens, 0, "with no open");
        CHECK_EQ(r.probe.itemCount(), kTracks + 5, "flat rows for all of them");
    }

    g_context = "x: before the second run, a panel with no real frame yet";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.frameIsReal = false;
        r.host.activate(a);
        r.pump();
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        r.probe.resizeViewport(kViewport);
        r.secondRun();
        CHECK_TOP(r, 1508, 7, "the second run lands on the track, moved with the edit");
    }
}

// Speed design 8.5, (b) of the brief: what an edit does to a window that's up before its correction. The
// window is around 1503 on a list with no layout, its correction out.
void tableWindowEdits() {
    const auto windowUp = [](Rig &r) {
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.staleAverage = 6;  // so K is the cache's, and a window read again has the same
        r.host.activate(a);
        r.pump();
        r.resetCounts();
        return a;
    };

    g_context = "window: an insert well above it";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        const GroupLayout before = r.shown();
        const size_t k = r.estimatedK();
        r.host.insertTracks(a, 100, fakeAlbumTracks(3, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::ShiftWindow, "it moves as a whole");
        CHECK_EQ(r.detector.windowReads, 0, "with nothing read on main");
        CHECK_EQ(r.shown().detectedBegin, before.detectedBegin + 3, "detectedBegin moved by what came before it");
        CHECK_EQ(r.shown().detectedEnd, before.detectedEnd + 3, "and detectedEnd");
        CHECK_EQ(r.estimatedK(), k, "K kept");
        CHECK_TOP(r, 1506, 7, "the track on screen holds");
        CHECK(r.continuationOut(), "its correction starts again");
        CHECK_EQ(r.detector.pendingJobs(), 2, "on the tracks as they are, the old job still to come back");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the old one dropped");
        CHECK_EQ(r.applied, 1, "the new one taken");
        CHECK(sameAsWholeList(r, a), "and it's the whole list's");
        CHECK_TOP(r, 1506, 7, "the track still holds");
    }

    g_context = "window: an insert right above it";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        const size_t begin = r.shown().detectedBegin;
        const size_t k = r.estimatedK();
        r.host.insertTracks(a, begin, fakeAlbumTracks(2, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "it reaches the window's first track's neighbour: read again");
        CHECK(r.detector.windowReads > 0, "on main, where the list now lands");
        CHECK_EQ(r.opens, 1, "as an open of the same list");
        CHECK_EQ(r.estimatedK(), k, "with the same K, from the same stale layout");
        CHECK_TOP(r, 1505, 7, "the track holds");
        CHECK(r.continuationOut(), "its correction starts again");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1505, 7, "still");
    }

    g_context = "window: the anchor track removed";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        const std::string next = pathAt(r, a, 1504);
        r.host.removeTracks(a, 1503, 1504);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "in the window: read again");
        CHECK_TOP(r, 1503, 7, "its next survivor");
        CHECK_STR(pathAt(r, a, 1503), next, "the track after it");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1503, 7, "still");
    }

    g_context = "window: a tag edit far from it";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        r.host.retag(a, 10, 12, "tagged since");
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::ShiftWindow, "it stays as it is");
        CHECK(r.continuationOut(), "and its correction starts again, as it may have read the old tags");
        r.detector.completeFinds();
        CHECK_EQ(r.trackFilterHits, 1, "the lookup finds them");
        CHECK_EQ(r.detector.pendingJobs(), 2, "the correction began after the change, so it isn't asked for again");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's, with the edit");
    }

    g_context = "window: a metadb note for a track in it, and no playlist event";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        r.host.retagUnseen(a, 1503, 1504, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 1503)});
        r.pump();
        CHECK_EQ(r.edits + r.opens, 0, "nothing at the flush");
        r.detector.completeFinds();
        CHECK_EQ(r.opens, 1, "it's in the window, read before the change: read again");
        CHECK_TOP(r, 1503, 7, "where the viewport is");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's, with the change");
    }

    g_context = "window: a metadb note for a track outside it";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        r.host.retagUnseen(a, 10, 11, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 10)});
        r.pump();
        r.detector.completeFinds();
        CHECK_EQ(r.opens, 0, "the window stays");
        CHECK_EQ(r.detector.pendingJobs(), 2, "its correction, from before the change, starts again");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the old one dropped");
        CHECK(sameAsWholeList(r, a), "the whole list's, with the change");
    }

    g_context = "window: a sort";
    {
        Rig r;
        const PlaylistRef a = windowUp(r);
        r.host.moveTracks(a, 0, 900, 1100);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "replaceAll: read again");
        CHECK_TOP(r, 1503, 7, "the index kept, as a sort says nothing of where a track went");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }
}

// What a full layout does with edits: off main when the span is long, the shifted layout never cached, a
// validation from a hit starting again, the lookups' answers, an empty list filling, and what's built on the
// groups a sort keeps up until validation.
void tableFullEdits() {
    // Groups of 5, but 600 tracks of one album from 1000.
    const auto withLongGroup = [](Rig &r) {
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        return a;
    };

    g_context = "full: an insert in a long group goes off main";
    {
        Rig r;
        const PlaylistRef a = withLongGroup(r);
        const GroupLayout cached = r.layouts[a];
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "A long album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        CHECK_EQ(r.asyncSpans, 1, "a span past kInlineSpanTracks");
        CHECK_EQ(r.inlineSpans, 0, "not on main");
        CHECK(r.shownDirty().has_value(), "the shifted layout up meanwhile");
        CHECK(r.spanOut(), "with its span out");
        CHECK_TOP(r, 1504, 7, "the track holds");
        CHECK(equalRaw(r.layouts[a], cached) && r.layouts[a].fingerprint == cached.fingerprint,
              "and the shifted layout isn't cached");
        r.completeEverything();
        CHECK(!r.shownDirty().has_value(), "the span landed");
        CHECK_EQ(r.layoutWrites, 1, "and that's what's cached");
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK(r.layouts[a].fingerprint != 0, "with its fingerprint");
        CHECK_TOP(r, 1504, 7, "still");
    }

    g_context = "full: a second edit while that span is out";
    {
        Rig r;
        const PlaylistRef a = withLongGroup(r);
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "A long album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        r.host.removeTracks(a, 50, 55);
        r.pump();
        CHECK_EQ(r.asyncSpans, 2, "one span over both");
        CHECK(r.shownDirty() && r.shownDirty()->begin <= 50, "from the first change to the last");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the first span dropped");
        CHECK_EQ(r.applied, 1, "the second taken");
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1499, 7, "the track holds through both");
    }

    g_context = "full: an edit during a hit's validation";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "validation out");
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.inlineSpans, 1, "the edit read on main");
        CHECK(r.validationOut(), "and validation started again on the list as it is");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the first validation dropped");
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1508, 7, "the track holds");
    }

    // Tracks found far apart while a hit's validation is out: the span over them is past kInlineSpanTracks, so the
    // layout up, already fingerprinted, goes up again as the shifted one with that span to read, and validation starts
    // again to read it with the rest. Its answer finds nothing changed, and that has to end the span.
    g_context = "full: a validation that finds nothing ends the span a lookup left with it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "the file's validation out");
        r.resetCounts();
        r.host.tracksChanged({pathAt(r, a, 100), pathAt(r, a, 900)});
        r.pump();
        r.detector.completeFinds();
        CHECK_EQ(r.trackFilterHits, 1, "the lookup finds both");
        CHECK_EQ(r.asyncSpans, 1, "a span from 100 to 900, too long for main");
        CHECK(r.shownDirty() && r.shownDirty()->begin <= 100 && r.shownDirty()->end >= 901, "what's up has it to read");
        CHECK(r.validationOut(), "and validation started again to read it");
        CHECK(!r.shared.clean(a), "nothing put meanwhile");
        r.completeEverything();
        CHECK_EQ(r.corrections, 0, "it finds nothing changed");
        CHECK(!r.shownDirty().has_value(), "which leaves nothing to read");
        CHECK(r.shared.clean(a), "and the list is put, at the epoch it began at");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    // That span with notes for tracks in no list behind it, as a folder's tags read elsewhere give: the validation out
    // reads the span with the rest and started after it, so each lookup that finds nothing leaves it to land. Started
    // again at each, it never landed while they came faster than it reads, and the span kept the groups from before.
    g_context = "full: notes for no track leave the validation reading a long span to land";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        r.host.tracksChanged({pathAt(r, a, 100), pathAt(r, a, 900)});
        r.pump();
        r.detector.completeFinds();
        CHECK_EQ(r.asyncSpans, 1, "a span from 100 to 900, too long for main");
        CHECK(r.validationOut(), "validation started again to read it");
        const size_t jobs = r.detector.pendingJobs();
        const uint64_t asked = r.shared.metadbEpoch;
        r.resetCounts();
        for (int note = 0; note < 2; note++) {
            r.host.tracksChanged({"file://elsewhere"});
            r.pump();
            r.detector.completeFinds();
        }
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "the lookups find nothing, and start no span");
        CHECK_EQ(r.detector.pendingJobs(), jobs, "nor validation again");
        CHECK(r.validationOut(), "the one out still is");
        CHECK(r.shownDirty() && r.shownDirty()->begin <= 100 && r.shownDirty()->end >= 901, "with the span to read");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "only the file's, from before the span");
        CHECK(!r.shownDirty().has_value(), "the one out lands, and leaves nothing to read");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK(r.shared.stamps.count(a) && r.shared.stamps.at(a).epoch == asked,
              "put at the epoch it was asked at, from before the notes");
        CHECK(!r.shared.clean(a), "so not taken as clean");
    }

    g_context = "full: a lookup answered after an open is dropped";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.resetCounts();
        r.host.tracksChanged({pathAt(r, a, 5)});
        r.pump();
        r.host.activate(b);
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.findsDropped, 1, "the open read the list after the change");
        CHECK_EQ(r.trackFilterHits, 0, "so it found nothing to do");
    }

    g_context = "full: a lookup in a list that changed since is asked again";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.retagUnseen(a, 500, 501, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 500)});
        r.pump();
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.finds, 2, "asked again in the list as it is");
        CHECK_EQ(r.trackFilterHits, 1, "where it finds the track, five further on");
        CHECK(sameAsWholeList(r, a), "the whole list's, both changes in it");
    }

    g_context = "full: a metadb note for a track in the list, and no playlist event";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.retagUnseen(a, 500, 501, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 500)});
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.inlineSpans, 1, "the span over it");
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    // An edit the panel never heard, which changed the count: the groups up have the old one, and the lookup of a tag
    // change takes the list as it is, with the new one. A span can't build on groups of another count, and detectSpan
    // would read every track for them, on main with no cancel, so the list is opened again where it is (FX5). Here no
    // callback heard the add at all, neither the item callback nor the set callback's mark, so this doesn't rest on the
    // switch handler's check of the marks either.
    g_context = "full: a tag change's lookup over groups of another count opens the list again";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        std::function<void(const FakeItemChange &)> callbacks = std::move(r.host.onItemChange);
        r.host.onItemChange = nullptr;
        r.host.insertTracks(a, 1000, fakeAlbumTracks(2, 2, "unheard"));
        r.host.onItemChange = std::move(callbacks);
        r.pump();
        CHECK_EQ(r.shown().itemCount, kTracks, "nothing heard: the old count is up");
        r.resetCounts();
        r.host.retagUnseen(a, 20, 21, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 20)});
        r.pump();
        CHECK_EQ(r.snapshots, 1, "the lookup takes the list again, as its count moved");
        r.detector.completeFinds();
        CHECK_EQ(r.inlineSpans, 0, "no span on main");
        CHECK_EQ(r.detector.spanReads, (size_t)0, "and nothing read for one");
        CHECK_EQ(r.opens, 1, "the list opened again");
        CHECK(r.detector.windowReads <= kWindowTracksBefore + 1 + kWindowAfter + 2 * 64, "a window read on main");
        CHECK_EQ(r.shown().itemCount, kTracks + 2, "of the list as it is");
        CHECK_TOP(r, 1503, 7, "at the same place, as the panel can't know where the unheard tracks went");
        CHECK(r.continuationOut(), "its correction off main");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's, the add and the tag change in it");
    }

    g_context = "full: an empty list filled";
    {
        Rig r;
        const PlaylistRef a = r.host.createPlaylist("A", {});
        r.openSettled(a);
        r.resetCounts();
        r.host.insertTracks(a, 0, fakeAlbumTracks(kTracks, kGroupSize, "A"));
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "nothing to build on");
        CHECK_EQ(r.opens, 1, "an open");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    // A sort is replaceAll with the count kept: the old groups stay up until validation, all of them still
    // to read. Nothing built on them is cached meanwhile, as its fingerprint would pass for the sorted list.
    // 902 tracks moved, not a whole number of albums, so the group starts move.
    g_context = "full: a sort, then an edit before its validation lands";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "replaceAll: the old groups kept");
        CHECK(r.validationOut(), "with validation behind them");
        CHECK(r.shownDirty() && r.shownDirty()->begin == 0 && r.shownDirty()->end == kTracks, "all of them still to read");
        r.host.removeTracks(a, 50, 51);
        r.pump();
        CHECK_EQ(r.inlineSpans, 0, "nothing read on main over the old groups");
        CHECK(r.validationOut(), "validation started again on the list as it is");
        CHECK(!cacheMisleads(r, a), "and nothing cached that a fingerprint takes for the list as it is");

        r.host.activate(b);
        r.pump();
        r.host.activate(a);
        r.pump();
        CHECK(!r.shown().isFull() || sameAsWholeList(r, a), "back on it: a window, or the whole list's, never the old groups");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK(!r.shownDirty().has_value(), "nothing left to read");
        CHECK(equalRaw(r.layouts[a], r.shown()) && r.layouts[a].fingerprint == r.shown().fingerprint, "and that's what's cached");
    }

    g_context = "full: a sort, then validation finds the same groups";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        // Two tracks swapped in the first album and two in the last: one reorder over a quarter of the list
        // between them, with every album's first track where it was, so the fingerprint is the same too.
        r.host.moveTracks(a, 1, 2, 2);
        r.host.moveTracks(a, kTracks - 4, kTracks - 3, kTracks - 3);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "replaceAll");
        CHECK(r.validationOut(), "validation behind the old groups");
        r.completeEverything();
        CHECK_EQ(r.corrections, 0, "it finds nothing to change");
        CHECK_EQ(r.layoutWrites, 0, "and the cache already has it");
        CHECK(!r.shownDirty().has_value(), "with nothing left to read");
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    g_context = "full: a sort, then a note for a track in the list before its validation lands";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        r.host.retagUnseen(a, 500, 501, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 500)});
        r.pump();
        r.detector.completeFinds();
        CHECK_EQ(r.trackFilterHits, 1, "the lookup finds the track");
        CHECK_EQ(r.inlineSpans, 0, "and reads nothing on main over the old groups");
        CHECK(r.validationOut(), "validation started again");
        CHECK(!cacheMisleads(r, a), "nothing cached that a fingerprint takes for the list as it is");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's, the tag in it");
    }

    g_context = "full: a sort, then a note for no track in the list";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        r.host.tracksChanged({"file://elsewhere"});
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.dropped, 0, "the validation out is left to land");
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    // An edit and a note in one flush: the edit's span waits for the lookup, which finds nothing. Over the groups a
    // sort kept, all dirty, the validation already out reads it all, so the lookup leaves it to land.
    g_context = "full: a sort, then an edit and a note for no track in one flush";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        CHECK(r.validationOut(), "the sort's validation out");
        r.host.removeTracks(a, 50, 51);
        r.host.tracksChanged({"file://elsewhere"});
        r.pump();
        CHECK(r.shownDirty() && r.shownDirty()->begin == 0 && r.shownDirty()->end == kTracks - 1, "all of it still to read");
        CHECK(r.validationOut(), "validation started again for the edit");
        r.detector.completeFinds();
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "the lookup finds nothing, and starts no span over the old groups");
        CHECK(!cacheMisleads(r, a), "nothing cached that a fingerprint takes for the list as it is");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "only the validation the edit started again replaced");
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    // The same flush on a hit still to be validated: the edit's span is a group or two, and the lookup finding nothing
    // reads it at once, where it waited for the whole validation, about a second at 50k on a first read.
    g_context = "full: a hit, then a one-track drop and a note for no track in one flush";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "the file's validation out");
        r.resetCounts();
        r.host.removeTracks(a, 50, 51);
        r.host.tracksChanged({"file://elsewhere"});
        r.pump();
        CHECK(r.shownDirty() && r.shownDirty()->end - r.shownDirty()->begin < kInlineSpanTracks, "a short span to read");
        r.detector.completeFinds();
        CHECK_EQ(r.inlineSpans, 1, "read on main once the lookup finds nothing");
        CHECK(!r.shownDirty().has_value(), "nothing left to read");
        CHECK_TOP(r, 1502, 7, "the track holds");
        CHECK_EQ(r.shownEpoch(), kNoMetadbEpoch, "built on a hit still to be validated: right at no epoch");
        CHECK(!r.shared.clean(a), "so put, but never taken as clean");
        CHECK(r.validationOut(), "and validation goes on, on the list as it is");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK(r.shared.clean(a), "clean once validation stamps it");
    }

    g_context = "full: a sort of a short list, then an edit before its validation lands";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 200);
        r.openSettled(a);
        r.resetCounts();
        r.host.moveTracks(a, 0, 102, 60);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "replaceAll");
        r.host.removeTracks(a, 10, 11);
        r.pump();
        CHECK_EQ(r.inlineSpans, 1, "the whole of it read on main, within kInlineSpanTracks");
        CHECK(sameAsWholeList(r, a), "which is the whole list's");
        CHECK(equalRaw(r.layouts[a], r.shown()) && r.layouts[a].fingerprint == r.shown().fingerprint, "and that's what's cached");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "still");
    }

    // A folder added in batches while the host reads its tags: each flush has an edit and a note, so each edit's span
    // waits for a lookup, and each edit takes the list again, which sends back every lookup out. One out at a time,
    // with what comes meanwhile waiting as one set, keeps that to two lookups however long the burst.
    g_context = "lookups: a burst of flushes with notes while one is out";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        const int burst = 8;
        size_t mostOut = 0;
        for (int i = 0; i < burst; i++) {
            const std::vector<FakeTrack> added = fakeAlbumTracks(2, 2, "batch " + std::to_string(i));
            r.host.insertTracks(a, 500 + 2 * (size_t)i, added);
            r.host.tracksChanged({added[0].path, added[1].path});
            r.pump();
            mostOut = std::max(mostOut, r.detector.pendingFinds());
        }
        CHECK_EQ(r.edits, burst, "each flush an edit");
        CHECK_EQ(mostOut, 1, "with one lookup out at a time");
        CHECK(r.shownDirty().has_value(), "the shifted layout up, its span waiting for the lookup");
        r.detector.completeFinds();
        CHECK(r.finds <= 2, "the first lookup, sent back once with all the rest");
        CHECK_EQ(r.detector.pendingFinds(), 0, "and nothing left out");
        r.completeEverything();
        CHECK(!r.shownDirty().has_value(), "the span read at the end");
        CHECK(r.inlineSpans + r.asyncSpans <= 1, "once");
        CHECK(sameAsWholeList(r, a), "the whole list's, every batch in it");
    }
    {
        // The same, with each lookup answered before the next flush: one at a time anyway, nothing waits.
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        for (int i = 0; i < 3; i++) {
            const std::vector<FakeTrack> added = fakeAlbumTracks(2, 2, "batch " + std::to_string(i));
            r.host.insertTracks(a, 500 + 2 * (size_t)i, added);
            r.host.tracksChanged({added[0].path, added[1].path});
            r.pump();
            r.completeEverything();
            CHECK(!r.shownDirty().has_value(), "each batch read as it comes");
        }
        CHECK_EQ(r.finds, 3, "one lookup a flush");
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }
    {
        // An open while one's out reads the list after every note so far: what was waiting goes with it.
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.resetCounts();
        r.host.tracksChanged({pathAt(r, a, 10)});
        r.pump();
        r.host.tracksChanged({pathAt(r, a, 20)});
        r.pump();
        CHECK_EQ(r.detector.pendingFinds(), 1, "one out, one waiting");
        r.host.activate(b);
        r.pump();
        r.host.tracksChanged({pathAt(r, b, 30)});
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.findsDropped, 1, "the one out is dropped at its answer");
        CHECK_EQ(r.finds, 2, "what waited from before the open isn't asked; the note since is");
        CHECK_EQ(r.trackFilterHits, 1, "and found in B");
    }

    // An ungrouped list's edit takes flat rows and reads nothing, so the list a lookup goes by has to be let go of:
    // a reorder keeps the count, which is all a lookup looks at before it uses the list it has.
    g_context = "flat: a lookup after a reorder looks in the list as it is";
    {
        Rig r;
        r.detector.spec.headerPattern = "";
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        const std::string moved = pathAt(r, a, 500);
        r.host.tracksChanged({moved});
        r.pump();
        r.completeEverything();
        CHECK(r.lastFound.size() == 1 && r.lastFound[0].begin == 500, "the lookup finds the track at 500");
        r.host.moveTracks(a, 500, 501, 100);
        r.pump();
        CHECK_EQ(r.probe.itemCount(), kTracks, "the same count, in flat rows");
        r.resetCounts();
        r.host.tracksChanged({moved});
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.snapshots, 1, "the list taken again for the next lookup");
        CHECK(r.lastFound.size() == 1 && r.lastFound[0].begin == 100, "which finds the track where it went");
    }
}

// A job or a lookup whose worker throws (FX5). GroupDetectionService's guard logs and swallows it, and the service then
// says on main that no answer is coming, flush first. The session lets go of the request, keeps what's on screen and
// what it still has to read, and the next edit, lookup or open reads that as it would have; a failure is never taken as
// an empty answer, and never tried again from where it failed.
// --- P9-8 (P9-D15, N4): the panel's own reorder, a header sort or its undo, shows the new groups at once ---

// The group holding the track at index in what's up, by its start and header; nullopt where what's up didn't detect it.
std::optional<std::pair<size_t, std::string>> groupAt(const GroupLayout &layout, size_t index) {
    if (index < layout.detectedBegin || index >= layout.detectedEnd) return std::nullopt;
    std::optional<std::pair<size_t, std::string>> found;
    for (NSUInteger g = 0; g < layout.groupStarts.count && g < layout.groupHeaders.count; g++) {
        const size_t start = (size_t)layout.groupStarts[g].unsignedLongValue;
        if (start > index) break;
        found = std::make_pair(start, std::string(layout.groupHeaders[g].UTF8String ?: ""));
    }
    return found;
}

// The group on top as detection would find it in the list as it is now.
std::optional<std::pair<size_t, std::string>> wholeGroupAt(Rig &r, const PlaylistRef &ref, size_t index) {
    return groupAt(r.detector.detect(*r.host.fakeSnapshot(ref)), index);
}

void tableOwnReorder() {
    // The viewport at track 1503, 7 pt down into it, the whole list's groups up. 902 tracks moved to 1000: replaceAll with
    // the count kept, and the track now at 1503 is in another album, whose group starts at 1500 as the old one did.
    const auto opened = [](Rig &r) {
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        return a;
    };
    const auto ownWindows = [](const Rig &r) { return r.session.counts().ownWindows; };

    g_context = "own reorder: unmarked, a sort keeps the old groups until validation, as before";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        const auto oldTop = groupAt(r.shown(), 1503);
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "replaceAll");
        CHECK(r.validationOut(), "the old groups kept, validation behind them");
        CHECK_EQ(r.detector.windowReads, 0, "nothing read on main");
        CHECK_EQ(ownWindows(r), 0, "no own window");
        CHECK(groupAt(r.shown(), 1503) == oldTop && oldTop != wholeGroupAt(r, a, 1503), "the old group on top, stale");
        CHECK_TOP(r, 1503, 7, "the viewport where it was");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "until validation puts the whole list's up");
        CHECK_TOP(r, 1503, 7, "the row on top kept");
    }

    g_context = "own reorder: a marked sort opens a window with the new groups";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        // As the controller does: armed right before the reorder, the flush at once, cleared after it.
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 0, 902, 1000);
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "replaceAll");
        CHECK_EQ(r.opens, 1, "one open");
        CHECK_EQ(ownWindows(r), 1, "its own window");
        CHECK(r.detector.windowReads > 0, "read on main, where the list lands");
        CHECK(!r.validationOut(), "not the old groups kept for validation");
        CHECK(!r.shownDirty().has_value(), "nothing up that's left of the old groups");
        CHECK(groupAt(r.shown(), 1503).has_value() && groupAt(r.shown(), 1503) == wholeGroupAt(r, a, 1503),
              "the sorted list's group on top at once");
        CHECK_TOP(r, 1503, 7, "the row on top kept, at its offset");
        CHECK(!r.session.ownReorderExpected(), "the mark gone");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's once its correction lands");
        CHECK_TOP(r, 1503, 7, "the row on top still kept");
        CHECK(equalRaw(r.layouts[a], r.shown()), "and that's what's cached");
    }

    // Cmd+Z of the sort: a clear, then the point's tracks added at 0 (M4), which moves a held anchor to the first track. The
    // kept groups never applied it; a window lands on it, so the own reorder lands where the row on top was instead.
    const auto sorted = [&opened](Rig &r) {
        const PlaylistRef a = opened(r);
        r.host.undoBackup(a);
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 0, 902, 1000);
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.settle();
        r.resetCounts();
        return a;
    };

    g_context = "own reorder: unmarked, the sort's undo keeps the old groups, the viewport where it was";
    {
        Rig r;
        const PlaylistRef a = sorted(r);
        CHECK(r.host.undoRestore(a), "the sort's undo point");
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a clear and an add");
        CHECK(r.validationOut(), "the old groups kept");
        CHECK_EQ(ownWindows(r), 0, "no own window");
        CHECK_TOP(r, 1503, 7, "the viewport where it was");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the starting order's groups once validation lands");
        CHECK_TOP(r, 1503, 7, "still");
    }

    g_context = "own reorder: the marked undo opens a window where the row on top was, not at the first track";
    {
        Rig r;
        const PlaylistRef a = sorted(r);
        r.session.expectOwnReorder(a);
        CHECK(r.host.undoRestore(a), "the sort's undo point");
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a clear and an add");
        CHECK_EQ(ownWindows(r), 1, "its own window");
        CHECK(!r.validationOut(), "not the old groups kept");
        CHECK_TOP(r, 1503, 7, "the row on top kept, though the clear moved the held anchor to the first track");
        CHECK(groupAt(r.shown(), 1503) == wholeGroupAt(r, a, 1503), "the starting order's group on top at once");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1503, 7, "still");
    }

    // The sort's own window is up until its correction lands, where P9-7 kept the whole list's groups. An undo meanwhile
    // finds a window, not those groups, and its clear-and-add still mustn't send it to the first track.
    g_context = "own reorder: the marked undo while the sort's own window is still up lands where the row on top was";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        r.host.undoBackup(a);
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 0, 902, 1000);
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.pump();
        CHECK(r.continuationOut(), "the sort's own window up, its correction out");
        r.resetCounts();
        r.session.expectOwnReorder(a);
        CHECK(r.host.undoRestore(a), "the sort's undo point");
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a clear and an add");
        CHECK_EQ(ownWindows(r), 0, "not counted: a window was up anyway");
        CHECK(r.continuationOut(), "a window, its correction out");
        CHECK_TOP(r, 1503, 7, "the row on top kept, not the first track");
        CHECK(groupAt(r.shown(), 1503) == wholeGroupAt(r, a, 1503), "the starting order's group on top at once");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1503, 7, "still");
    }

    // A second Cmd+Z and Redo aren't armed. While the armed undo's own window is still up they find it where P9-7 kept the
    // groups, so they land where the row on top was, as the kept groups showed it, and open no own window of their own.
    g_context = "own reorder: a second Cmd+Z and Redo while an own window is up land where the row on top was";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        // An earlier wide reorder, with its undo point, kept the groups and settled; then the header sort.
        r.host.undoBackup(a);
        r.host.moveTracks(a, 1000, 1600, 0);
        r.settle();
        r.host.undoBackup(a);
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 0, 902, 1000);
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.settle();
        CHECK_TOP(r, 1503, 7, "the sort settled, the row on top kept");
        r.session.expectOwnReorder(a);
        CHECK(r.host.undoRestore(a), "the sort's undo point");
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.pump();
        CHECK(r.continuationOut(), "the undo's own window up, its correction out");
        r.resetCounts();
        CHECK(r.host.undoRestore(a), "a second Cmd+Z: the earlier reorder's undo point");
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a clear and an add");
        CHECK_EQ(ownWindows(r), 0, "not the panel's own reorder");
        CHECK(r.continuationOut(), "a window, its correction out");
        CHECK_TOP(r, 1503, 7, "the row on top kept, not the first track");
        CHECK(groupAt(r.shown(), 1503) == wholeGroupAt(r, a, 1503), "that order's group on top");
        CHECK(r.host.redoRestore(a), "Redo while that window is still up");
        r.pump();
        CHECK_EQ(ownWindows(r), 0, "Redo isn't armed");
        CHECK_TOP(r, 1503, 7, "the row on top kept again");
        CHECK(groupAt(r.shown(), 1503) == wholeGroupAt(r, a, 1503), "the redone order's group on top");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's once the correction lands");
        CHECK_TOP(r, 1503, 7, "still");
        // With the whole list's groups up again, an undo keeps them until validation, as before.
        CHECK(r.host.undoRestore(a), "an undo with the correction landed");
        r.pump();
        CHECK(r.validationOut(), "the old groups kept, as before");
        CHECK_TOP(r, 1503, 7, "the viewport where it was");
        r.completeEverything();
    }

    // Only a replaceAll that keeps the count lands where the row on top was. Other edits, with an own window up, go as they
    // did on the kept groups' span: the row on top moves with its track.
    g_context = "own reorder: with its own window up, an edit that isn't a replaceAll keeping the count goes as before";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 0, 902, 1000);
        r.shared.flushNow();
        r.session.clearOwnReorder();
        r.pump();
        CHECK(r.continuationOut(), "the sort's own window up");
        // One track out above the row on top and one in below it, in the window, in one flush: the count kept, no
        // replaceAll, and a window that edit reaches opens again.
        r.host.removeTracks(a, 1490, 1491);
        r.host.insertTracks(a, 1510, fakeAlbumTracks(1, kGroupSize, "In"));
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a window the edit reaches");
        CHECK_TOP(r, 1502, 7, "the count kept, no replaceAll: the row on top moved with its track, as before");
        CHECK(r.continuationOut(), "a window up");
        r.host.removeTracks(a, 0, 3);
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::ShiftWindow, "an edit the window doesn't reach");
        CHECK_TOP(r, 1499, 7, "a count that changed: the row on top moved with its track, as before");
        CHECK(r.continuationOut(), "the window moved, its correction out again");
        // The window, moved by those edits, still stands for the groups P9-7 would have kept through them as spans: a
        // clear-and-add that keeps the count, as an undo of a reorder is, lands where the row on top was.
        r.host.undoBackup(a);
        CHECK(r.host.undoRestore(a), "a clear and the same tracks added");
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a clear and an add");
        CHECK_TOP(r, 1499, 7, "the row on top kept, not the first track");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1499, 7, "still");
    }

    // Classic, where nothing is armed: a window up that no own reorder opened, here an opening's, lands an undo's clear-and-add
    // where the clear moved the anchor, as before.
    g_context = "own reorder: a window no own reorder opened takes an undo as before";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.undoBackup(a);
        r.host.activate(a);
        r.pump();
        CHECK(r.continuationOut(), "an opening's window up, its correction out");
        r.resetCounts();
        CHECK(r.host.undoRestore(a), "an undo point");
        r.pump();
        CHECK_EQ(r.lastPlan, RefreshPlan::Redetect, "a clear and an add");
        CHECK_EQ(ownWindows(r), 0, "no own window");
        CHECK_TOP(r, 0, 7, "where the clear moved the anchor, as before");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    // A sort that moves less than a quarter of the list is a span applyDelta builds on: no open takes the mark, and the end
    // of the flush drops it, so the next wide reorder, not the panel's, keeps today's path.
    g_context = "own reorder: the mark never outlives one flush";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 10, 12, 20);
        r.shared.flushNow();
        CHECK_EQ(r.lastPlan, RefreshPlan::Span, "a narrow reorder's span");
        CHECK_EQ(r.opens, 0, "no open");
        CHECK(!r.session.ownReorderExpected(), "the mark gone with its flush, though no open took it");
        r.settle();
        r.resetCounts();
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        CHECK(r.validationOut(), "the next wide reorder keeps the old groups, as before");
        CHECK_EQ(ownWindows(r), 0, "no own window");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");

        // A flush with only the metadb's notes ends it too.
        r.session.expectOwnReorder(a);
        r.host.tracksChanged({"file://elsewhere"});
        r.pump();
        CHECK(!r.session.ownReorderExpected(), "a notes-only flush drops it");
    }

    g_context = "own reorder: a switch clears it";
    {
        Rig r;
        const PlaylistRef a = opened(r);
        const PlaylistRef b = r.add("B");
        r.session.expectOwnReorder(a);
        r.host.activate(b);
        r.pump();
        CHECK(isCurrent(r, b), "B on screen");
        CHECK(!r.session.ownReorderExpected(), "the switch's open took it");
        r.completeEverything();
        r.host.activate(a);
        r.settle();
        r.resetCounts();
        r.host.moveTracks(a, 0, 902, 1000);
        r.pump();
        CHECK(r.validationOut(), "back on A, a wide reorder keeps the old groups, as before");
        CHECK_EQ(ownWindows(r), 0, "no own window");
    }

    g_context = "own reorder: with a window up it opens a window as before, and lands where the edit moved it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.resetCounts();
        CHECK(r.continuationOut(), "a window up, its correction out");
        r.session.expectOwnReorder(a);
        r.host.moveTracks(a, 0, 902, 1000);
        r.shared.flushNow();
        r.session.clearOwnReorder();
        CHECK_EQ(ownWindows(r), 0, "not counted: today's path opens a window here anyway");
        CHECK(r.detector.windowReads > 0, "a window");
        CHECK_TOP(r, 1503, 7, "at the anchor");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    g_context = "own reorder: another panel on the playlist keeps today's path";
    {
        Rig first;
        Rig second(first.shared);
        const PlaylistRef a = first.add("A");
        first.store.landed[a] = {1503, 7};
        first.host.activate(a);
        first.pump();
        first.completeEverything();
        second.completeEverything();
        first.resetCounts();
        second.resetCounts();
        first.session.expectOwnReorder(a);
        first.host.moveTracks(a, 0, 902, 1000);
        first.shared.flushNow();
        first.session.clearOwnReorder();
        CHECK_EQ(ownWindows(first), 1, "the panel that sorted opens its own window");
        CHECK(!first.validationOut(), "with no old groups kept");
        CHECK_EQ(ownWindows(second), 0, "the other doesn't");
        CHECK(second.validationOut(), "it keeps the old groups until validation, as before");
        first.completeEverything();
        second.completeEverything();
        CHECK(sameAsWholeList(first, a) && sameAsWholeList(second, a), "both end on the whole list's");
    }
}

// A header sort's mark (P9-7, P9-D14, N14) through the product's session, with the controller's wiring the Rig has: the
// mark ends at a flush whose delta moved its playlist's tracks, at an open for another playlist, and at an open the
// switch or set-change handler made (openIfDifferent returning true). D303 found Cmd+Z and Undo Sort leaving it on the
// active playlist: there the host's undo, and its redo, reach the panel as two switches and no item event of the
// panels' own callback, so no delta ended it, though the switch handler opened the list again for the change no flush
// brought. P9-8b (D305): the panel's own armed Cmd+Z or Undo Sort makes that open itself, right after the undo and still
// armed, so it opens the panel's own window and the switches' handlers find nothing to do.
void tableSortMark() {
    // The list's tracks in order, by path.
    const auto orderOf = [](Rig &r, const PlaylistRef &ref) {
        std::vector<std::string> paths;
        const auto tracks = r.host.fakeSnapshot(ref);
        for (size_t i = 0; i < tracks->count(); i++) paths.push_back(tracks->track(i).path);
        return paths;
    };
    // A header sort as the controller makes it on the host: one undo point and one reorder (PlaylistCommands), the
    // flush at once (-headerSortEnded:), then the mark, if the panel still shows the playlist. The move of the first
    // 902 tracks to before to (counted after they're taken out, so at most kTracks - 902) stands for the order. True
    // when the flush left no mark before the new one was set.
    const auto headerSort = [](Rig &r, const PlaylistRef &ref, bool descending, size_t to) {
        r.host.undoBackup(ref);
        r.host.moveTracks(ref, 0, 902, to);
        r.shared.flushNow();
        const bool endedBefore = !r.sortMark.mark();
        r.sortMark.set(SortMark{ref, "builtin.title", descending, true}, r.session.current());
        return endedBefore;
    };
    // The host's undo or redo of the active playlist as a panel on it hears it (D303, measured in the sandbox's sort
    // and listops trials): two switches, and no item event of the panels' own callback, while the layout store's
    // callback marks the playlist. The fake gets there by going to no playlist and back around it in one turn, so its
    // clear and add land while nothing is active.
    const auto hostRestoreOfActiveOnly = [](Rig &r, const PlaylistRef &ref, bool redo) {
        r.host.activate(std::nullopt);
        const bool restored = redo ? r.host.redoRestore(ref) : r.host.undoRestore(ref);
        r.host.activate(ref);
        return restored;
    };
    // That undo or redo unarmed, then a flush, which finds nothing, and later the switches' handlers: a Redo, an undo
    // with own_window off (the probe's A/B), or one made by another panel on the playlist.
    const auto hostRestoreOfActive = [&hostRestoreOfActiveOnly](Rig &r, const PlaylistRef &ref, bool redo) {
        const bool restored = hostRestoreOfActiveOnly(r, ref, redo);
        r.shared.flushNow();
        return restored;
    };

    g_context = "sort mark: a sort's own reorder ends the mark before it in its flush, and the sort's is set after";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        CHECK(headerSort(r, a, false, 1000), "no mark before the first sort");
        CHECK(r.sortMark.mark() && !r.sortMark.mark()->descending, "the first sort's mark, ascending");
        r.settle();
        CHECK(r.sortMark.mark().has_value(), "validation after the reorder leaves it");
        CHECK(headerSort(r, a, true, 600), "the second sort's reorder ended the first sort's mark in its flush");
        CHECK(r.sortMark.mark() && r.sortMark.mark()->descending, "and the second sort's mark is up, descending");
        r.settle();
        CHECK(r.sortMark.mark().has_value(), "still up once settled");
    }

    g_context = "sort mark: an unarmed undo on the active playlist ends it at the first switch's handler";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        const std::vector<std::string> start = orderOf(r, a);
        headerSort(r, a, false, 1000);
        r.settle();
        r.resetCounts();
        const int flushesBefore = r.shared.flushes;
        CHECK(hostRestoreOfActive(r, a, false), "the sort's undo point");
        CHECK(orderOf(r, a) == start, "the starting order back");
        CHECK_EQ(r.shared.flushes, flushesBefore, "no item event for the panels' own callback: nothing to flush");
        CHECK(r.sortMark.mark().has_value(), "so no delta ended the mark");
        r.pump();
        CHECK(isCurrent(r, a), "the panel never left A");
        CHECK_EQ(r.opens, 1, "the first switch's handler opened A again for the change no flush brought; not the 2nd");
        CHECK(!r.sortMark.mark().has_value(), "and that open ended the mark");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the starting order's groups");
        CHECK(!r.sortMark.mark().has_value(), "still none");
    }

    // P9-8b (D305): the panel's own Cmd+Z or Undo Sort while the mark is live and its sort made the undo point, as
    // -undoWithHeaderSortMark makes it. The undo's flush holds nothing, so the arming is still there, and the open the
    // first switch's handler would have made unarmed is made right after the undo, armed: the panel's own window, landing
    // where the row on top was. The mark ends on it, and the switches' handlers open nothing.
    g_context = "sort mark: the panel's own Cmd+Z or Undo Sort on the active playlist opens it again at once, armed";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        const std::vector<std::string> start = orderOf(r, a);
        headerSort(r, a, false, 1000);
        r.settle();
        CHECK_TOP(r, 1503, 7, "the sort settled, the row on top kept");
        r.resetCounts();
        bool restored = false;
        r.undoWithSortMark([&] { restored = hostRestoreOfActiveOnly(r, a, false); });
        CHECK(restored, "the sort's undo point");
        CHECK(orderOf(r, a) == start, "the starting order back");
        CHECK_EQ(r.shared.flushes, 0, "no item event for the panels' own callback: nothing to flush");
        CHECK_EQ(r.opens, 1, "A opened again right after the undo, before any handler ran");
        CHECK_EQ(r.session.counts().ownWindows, 1, "armed: the panel's own window");
        CHECK(!r.session.ownReorderExpected(), "the arming gone with it");
        CHECK(!r.validationOut(), "not the old groups kept for validation");
        CHECK(!r.sortMark.mark().has_value(), "that open ended the mark");
        CHECK(groupAt(r.shown(), 1503).has_value() && groupAt(r.shown(), 1503) == wholeGroupAt(r, a, 1503),
              "the starting order's group on top at once");
        CHECK_TOP(r, 1503, 7, "the row on top kept, at its offset");
        r.pump();
        CHECK(isCurrent(r, a), "the panel never left A");
        CHECK_EQ(r.opens, 1, "the two switches' handlers opened nothing more");
        CHECK_EQ(r.session.counts().ownWindows, 1, "and no other window");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's once its correction lands");
        CHECK_TOP(r, 1503, 7, "the row on top still kept");
        CHECK(!r.sortMark.mark().has_value(), "still no mark");
    }

    // A click that finds the list in its order already sets a mark with no undo point and leaves the redo point.
    g_context = "sort mark: Redo on the active playlist ends it the same way";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        headerSort(r, a, false, 1000);
        const std::vector<std::string> sorted = orderOf(r, a);
        r.settle();
        hostRestoreOfActive(r, a, false);
        r.settle();
        CHECK(!r.sortMark.mark().has_value(), "the undo ended the sort's mark");
        r.sortMark.set(SortMark{a, "builtin.artist", false, false}, r.session.current());
        r.resetCounts();
        CHECK(hostRestoreOfActive(r, a, true), "the redo point the undo made");
        CHECK(orderOf(r, a) == sorted, "the sorted order back");
        CHECK(r.sortMark.mark().has_value(), "no delta ended the mark");
        r.pump();
        CHECK_EQ(r.opens, 1, "the switch handler opened A again");
        CHECK(!r.sortMark.mark().has_value(), "and ended it");
    }

    g_context = "sort mark: a switch away and back in one turn with no edit, and a change of tags, leave it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        headerSort(r, a, false, 1000);
        r.settle();
        r.resetCounts();
        r.host.activate(b);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.opens, 0, "nothing marked: the handlers opened nothing");
        CHECK(r.sortMark.mark().has_value(), "the mark stays, as the list never changed");
        r.host.retag(a, 10, 12, "retagged");
        r.settle();
        CHECK(r.sortMark.mark().has_value(), "a change of tags leaves it");
        r.host.activate(b);
        r.pump();
        CHECK(!r.sortMark.mark().has_value(), "a switch to B ends it");
    }

    // A bound panel on B while A is active: B's events come from the bound callback, flagged, and its undo and redo are
    // a clear and an add there (b_edits 2 in the sandbox's bound sort run), a delta that moved B's tracks.
    g_context = "sort mark: a bound panel's Cmd+Z, Undo Sort or Redo ends it at the flush right after";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        CHECK(headerSort(r, b, false, 1000), "B sorted, by the bound callback's reorder");
        CHECK(r.sortMark.mark().has_value(), "its mark up");
        r.settle();
        CHECK(r.host.undoRestore(b), "the sort's undo point");
        r.shared.flushNow();
        CHECK(r.lastFlush && r.lastFlush->boundNotes == 2, "a clear and an add from the bound callback");
        CHECK(!r.sortMark.mark().has_value(), "which ended the mark");
        r.settle();
        r.sortMark.set(SortMark{b, "builtin.artist", false, false}, r.session.current());
        CHECK(r.host.redoRestore(b), "the redo point");
        r.shared.flushNow();
        CHECK(!r.sortMark.mark().has_value(), "the redo's ended it too");
        CHECK(isCurrent(r, b), "B on screen throughout");
    }

    // The bound panel's own Cmd+Z as -undoWithHeaderSortMark makes it: its flush takes the clear and the add, armed, and
    // takes the arming, so nothing is opened after it (P9-8b leaves this path as P9-8 made it).
    g_context = "sort mark: a bound panel's own Cmd+Z is its flush's, armed, and nothing opens after it";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        headerSort(r, b, false, 1000);
        r.settle();
        r.resetCounts();
        r.undoWithSortMark([&] { CHECK(r.host.undoRestore(b), "the sort's undo point"); });
        CHECK_EQ(r.shared.flushes, 1, "the clear and the add, in the flush right after the undo");
        CHECK(r.lastFlush && r.lastFlush->boundNotes == 2, "from the bound callback");
        CHECK_EQ(r.opens, 1, "that flush opened B again");
        CHECK_EQ(r.session.counts().ownWindows, 1, "armed: its own window");
        CHECK(!r.sortMark.mark().has_value(), "its delta ended the mark");
        r.pump();
        CHECK_EQ(r.opens, 1, "nothing opened after it");
        CHECK(isCurrent(r, b), "B on screen throughout");
        r.completeEverything();
        CHECK(sameAsWholeList(r, b), "B's starting order's groups");
    }
}

void tableFailures() {
    g_context = "failures: a window's correction";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        CHECK(r.continuationOut(), "the whole list off main");
        const size_t k = r.estimatedK();
        r.detector.failJobs = 1;
        r.detector.completeAll();
        CHECK_EQ(r.failures, 1, "its worker threw, and the session was told");
        CHECK_EQ(r.session.counts().jobsFailed, 1, "which it counted");
        CHECK(!r.continuationOut() && !r.session.workPending(), "nothing pending");
        CHECK_EQ(r.corrections, 0, "no correction");
        CHECK_EQ(r.estimatedK(), k, "the window and its estimated groups stay up");
        CHECK_TOP(r, 1503, 7, "where it landed");
        CHECK_EQ(r.layoutWrites, 0, "and nothing's written");
        CHECK(!r.session.idleForBackgroundBuild(), "a window's up, so the builder still waits");
        // An edit clear of the window moves it and starts its correction again.
        r.host.removeTracks(a, 10, 11);
        r.pump();
        CHECK(r.continuationOut(), "an edit starts it again");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "and it lands");
        CHECK_TOP(r, 1502, 7, "held through both");
        CHECK(r.session.idleForBackgroundBuild(), "idle now");
    }

    g_context = "failures: a hit's validation";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        // What the file can't see: only validation finds it.
        r.host.retagUnseen(a, 1500, 1502, "tagged since");
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "the hit is up, its validation out");
        r.detector.failJobs = 1;
        r.detector.completeAll();
        CHECK_EQ(r.session.counts().jobsFailed, 1, "its worker threw");
        CHECK(!r.validationOut() && !r.session.workPending(), "nothing pending");
        CHECK(r.session.idleForBackgroundBuild(), "the full layout is up, so the panel's idle");
        CHECK(!sameAsWholeList(r, a), "the file's groups stay up");
        CHECK(!r.shared.clean(a), "and the entry isn't taken as clean: nothing was put");
        CHECK_TOP(r, 1503, 7, "where it landed");
        // The next open validates again.
        const PlaylistRef b = r.add("B");
        r.openSettled(b);
        r.openSettled(a);
        CHECK(sameAsWholeList(r, a), "a switch back validates, and finds it");
    }

    g_context = "failures: an edit's span off main";
    {
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        const GroupLayout cached = r.layouts[a];
        r.resetCounts();
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "A long album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        CHECK(r.spanOut(), "a long span off main");
        r.detector.failJobs = 1;
        r.detector.completeAll();
        CHECK_EQ(r.session.counts().jobsFailed, 1, "its worker threw");
        CHECK(!r.spanOut() && !r.session.workPending(), "nothing pending");
        CHECK(r.shownDirty().has_value(), "the shifted layout stays up, still to read");
        CHECK(equalRaw(r.layouts[a], cached) && r.layouts[a].fingerprint == cached.fingerprint, "so it isn't cached");
        CHECK_TOP(r, 1504, 7, "the track holds");
        // A note for no track in the list reads what the edit left: the next change.
        r.host.tracksChanged({"file://nowhere"});
        r.pump();
        r.detector.completeFinds();
        CHECK(r.spanOut(), "a lookup with nothing found reads what's left to read");
        r.completeEverything();
        CHECK(!r.shownDirty().has_value(), "and it lands");
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1504, 7, "still");
    }

    g_context = "failures: a span whose failure an edit overtakes";
    {
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.openSettled(a);
        r.resetCounts();
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "A long album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        // An edit noted while the worker reads, its flush still to come: the failure's hop takes it first.
        r.host.removeTracks(a, 50, 55);
        r.detector.failJobs = 1;
        r.detector.complete(0);
        CHECK_EQ(r.failures, 0, "the flush started a new span, so the failure was dropped with the cancel");
        CHECK_EQ(r.dropped, 1, "as an answer would be");
        CHECK(r.spanOut(), "the new one out");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
    }

    g_context = "failures: a lookup";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.host.retagUnseen(a, 1500, 1502, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 1500), pathAt(r, a, 1501)});
        r.pump();
        // A second note while the first lookup is out waits for it.
        r.host.tracksChanged({pathAt(r, a, 20)});
        r.pump();
        CHECK_EQ(r.detector.pendingFinds(), 1, "one out, one waiting");
        r.detector.failFinds = 1;
        r.detector.completeFind(0);
        CHECK_EQ(r.session.counts().findsFailed, 1, "its worker threw, and the session was told");
        CHECK_EQ(r.trackFilterHits, 0, "nothing done for its tracks, as if they were nowhere");
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "and nothing read for them");
        CHECK_EQ(r.detector.pendingFinds(), 1, "what waited goes out");
        r.completeEverything();
        CHECK_EQ(r.trackFilterHits, 1, "and is found");
        CHECK(r.lastFound.size() == 1 && r.lastFound[0].begin == 20, "the later note's track only");
        CHECK(!r.session.workPending(), "nothing pending");
        CHECK(r.session.idleForBackgroundBuild(), "the panel's idle");
        CHECK(!sameAsWholeList(r, a), "the failed lookup's tracks keep the groups up");
        r.host.tracksChanged({pathAt(r, a, 1500)});
        r.pump();
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "until the next note about them");
        CHECK_TOP(r, 1503, 7, "the top track held");
    }

    g_context = "failures: a lookup with nothing waiting";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.tracksChanged({pathAt(r, a, 20)});
        r.pump();
        r.detector.failFinds = 1;
        r.completeEverything();
        CHECK_EQ(r.session.counts().findsFailed, 1, "told");
        CHECK_EQ(r.finds, 1, "and not asked again");
        CHECK(!r.session.workPending(), "nothing pending");
        r.host.tracksChanged({pathAt(r, a, 30)});
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.finds, 2, "the next note's lookup goes");
        CHECK_EQ(r.trackFilterHits, 1, "and finds its track");
    }
}

// Speed design 8.5's counting budgets, on a 50k fake through the flush: a one-track edit makes at most
// 2 x group size + a constant header() calls, the same deep as near the top, and so does a window.
void tableBudgets() {
    const size_t fiftyK = 50000;
    const int constant = 4;

    g_context = "budget: a one-track edit";
    struct Edit {
        const char *what;
        std::function<void(Rig &, const PlaylistRef &, size_t)> make;
    };
    const std::vector<Edit> edits = {
        {"a tag edit", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.retag(a, at + 2, at + 3, "tagged since"); }},
        {"an insert", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.insertTracks(a, at + 2, fakeAlbumTracks(1, 1, "new")); }},
        {"a removal", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.removeTracks(a, at + 2, at + 3); }},
        {"a group's first track replaced", [](Rig &r, const PlaylistRef &a, size_t at) {
             r.host.replaceTracks(a, at, fakeAlbumTracks(1, 1, "other"));
         }},
    };
    for (const Edit &edit : edits) {
        g_context = std::string("budget: ") + edit.what;
        const auto callsAt = [&](size_t at) {
            Rig r;
            const PlaylistRef a = r.add("A", fiftyK);
            r.store.landed[a] = {at, 0};
            r.cacheLayout(a);
            r.openSettled(a);
            r.resetCounts();
            edit.make(r, a, at);
            r.settle();
            CHECK(sameAsWholeList(r, a), "the whole list's groups");
            CHECK_EQ(r.opens, 0, "with no open");
            return r.detector.headerCalls;
        };
        const int deep = callsAt(49000);
        const int shallow = callsAt(100);
        CHECK(deep <= 2 * (int)kGroupSize + constant, "within 2 x group size + a constant");
        CHECK_EQ(deep, shallow, "the same at 49,000 as at 100");
    }

    g_context = "budget: a window";
    {
        const auto readsAt = [&](size_t at) {
            Rig r;
            const PlaylistRef a = r.add("A", fiftyK);
            r.store.landed[a] = {at, 0};
            r.host.activate(a);
            r.pump();
            return r.detector.headerCalls;
        };
        const int deep = readsAt(49000);
        CHECK_EQ(deep, readsAt(1000), "the same at 49,000 as at 1,000");
        CHECK(readsAt(100) <= deep, "and no more at 100, where the window's reach runs into the list's start");
        CHECK(deep <= (int)(kWindowTracksBefore + 1 + kWindowAfter + 2 * 64), "the window and its margins");
    }
}

// P2, P3 and P6 of speed design 8, through the panel: the jobs it runs at any chunk size, the windows it puts
// up, and random edits through the host's callbacks and the flush, against the oracle.
void tableWiredProperties() {
    g_context = "P2 through the panel: its jobs at any chunk size";
    for (const size_t chunk : {(size_t)1, (size_t)7, (size_t)64, kDetectionChunk}) {
        Rig r;
        r.detector.chunk = chunk;
        r.detector.spec.subgroupPattern = "%discnumber%";
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 0; i < tracks.size(); i++) tracks[i].subgroup = (i % 7 < 3) ? "1" : "2";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        CHECK(sameAsWholeList(r, a), "the correction is the single pass's");
        r.host.retag(a, 1200, 1203, "tagged since");
        r.settle();
        CHECK(sameAsWholeList(r, a), "and so is a span's");
    }

    g_context = "P3 through the panel: a window it puts up, and one it moves";
    for (const size_t anchor : {(size_t)0, (size_t)3, (size_t)997, (size_t)1503, (size_t)1999}) {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {anchor, 0};
        r.host.activate(a);
        r.pump();
        const GroupLayout whole = r.detector.detect(*r.host.fakeSnapshot(a));
        CHECK(equalRaw(r.shown(), sliceOf(whole, r.shown().detectedBegin, r.shown().detectedEnd)) || r.shown().isFull(),
              "the window is the full scan's, over its range");
        if (r.shown().isFull() || r.shown().detectedBegin < 20) continue;
        r.host.insertTracks(a, 3, fakeAlbumTracks(2, kGroupSize, "new"));
        r.pump();
        const GroupLayout moved = r.detector.detect(*r.host.fakeSnapshot(a));
        CHECK_EQ(r.lastPlan, RefreshPlan::ShiftWindow, "moved");
        CHECK(equalRaw(r.shown(), sliceOf(moved, r.shown().detectedBegin, r.shown().detectedEnd)),
              "and still the full scan's over its range");
    }

    g_context = "P6 through the panel";
    size_t inlineSeen = 0;
    size_t asyncSeen = 0;
    size_t held = 0;
    for (uint32_t seed = 1; seed <= 60; seed++) {
        std::mt19937 random(seed);
        const auto below = [&](size_t limit) { return limit == 0 ? 0 : (size_t)(random() % limit); };
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        // A long album now and then, so some spans go off main.
        if (seed % 3 == 0) {
            for (size_t i = 600; i < 1100; i++) tracks[i].header = "A long album";
        }
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        int nextNew = 0;
        for (size_t round = 0; round < 8; round++) {
            r.resetCounts();
            const std::optional<ScrollAnchor> before = r.probe.capture();
            const size_t edits = 1 + below(3);
            for (size_t e = 0; e < edits; e++) {
                const size_t n = r.host.itemCount(a);
                const size_t at = below(n);
                switch (below(5)) {
                    case 0: {
                        std::vector<FakeTrack> added = fakeAlbumTracks(1 + below(3), kGroupSize, "new" + std::to_string(nextNew++));
                        if (below(2) == 0 && n > 0) {
                            for (FakeTrack &track : added) track.header = r.host.fakeSnapshot(a)->track(std::min(at, n - 1)).header;
                        }
                        r.host.insertTracks(a, at, added);
                        break;
                    }
                    case 1:
                        r.host.removeTracks(a, at, std::min(at + 1 + below(4), n));
                        break;
                    case 2:
                        r.host.retag(a, at, std::min(at + 1 + below(2), n), below(2) == 0 && at > 0 ? r.host.fakeSnapshot(a)->track(at - 1).header : "tagged " + std::to_string(round));
                        break;
                    case 3:
                        r.host.moveTracks(a, at, std::min(at + 2, n), std::min(at + 1 + below(5), n - std::min(at + 2, n) + at));
                        break;
                    default:
                        r.host.replaceTracks(a, at, fakeAlbumTracks(1, 1, "swap" + std::to_string(nextNew++)));
                        break;
                }
            }
            r.pump();
            g_context = "P6 through the panel, seed " + std::to_string(seed) + " round " + std::to_string(round);
            // Where the track on screen should be, by the deltas this flush took, before anything settles.
            std::optional<size_t> expected;
            bool startedOver = false;
            if (r.lastFlush && before) {
                std::vector<const PlaylistDelta *> mine;
                for (const PlaylistDelta &delta : r.lastFlush->deltas) {
                    mine.push_back(&delta);
                    startedOver = startedOver || delta.replaceAll;
                }
                expected = translateIndex(mine, before->index);
            }
            r.completeEverything();
            CHECK(sameAsWholeList(r, a), "the panel's groups are the whole list's");
            CHECK(!r.shownDirty().has_value(), "with nothing left to read");
            if (!startedOver) CHECK_EQ(r.opens, 0, "and no open for edits it can apply");
            const std::optional<ScrollAnchor> after = r.probe.capture();
            if (expected && after && !startedOver && !r.probe.atDocumentEnd()) {
                CHECK_EQ(after->index, *expected, "the track on screen is where translateIndex says");
                CHECK(fabs(after->offset - before->offset) < 0.001, "at the same offset");
                if (after->index == *expected && fabs(after->offset - before->offset) < 0.001) held++;
            }
            inlineSeen += r.inlineSpans;
            asyncSeen += r.asyncSpans;
        }
    }
    g_context = "P6 through the panel: that it tried what it's for";
    CHECK(inlineSeen > 100, "plenty of spans on main");
    CHECK(asyncSeen > 50, "plenty off it, scattered edits making wide spans");
    CHECK(held > 100, "plenty of rounds held to the pixel");
}

// --- Dirty marks and the metadb epoch (S21) ---

struct TwoLists {
    PlaylistRef a;
    PlaylistRef b;
};

// A and B opened in turn and settled, so each was put at the epoch now; A left at 1503, 7, and B on screen.
TwoLists bothSettled(Rig &r) {
    const PlaylistRef a = r.add("A");
    const PlaylistRef b = r.add("B");
    r.openSettled(a);
    r.probe.userScrollToTrack(1503, 7);
    r.openSettled(b);
    r.probe.userScrollToTrack(300, 5);
    r.resetCounts();
    return {a, b};
}

// One track, in another album: at 12, inside the group 10 to 14, so no group start's path changes and the
// fingerprint passes the list. Only validation can see it.
void replaceInsideAGroup(FakePlaylistHost &host, const PlaylistRef &ref) {
    host.replaceTracks(ref, 12, fakeAlbumTracks(1, 1, "other"));
}

// Tracks before and after position 5 trade places across the group boundary: 4 goes to 6 and 6 to 4, so
// 5 keeps its track, and so does every group start. Two reorders the fingerprint can't see.
void swapAcrossABoundary(FakePlaylistHost &host, const PlaylistRef &ref, size_t start) {
    host.moveTracks(ref, start + 1, start + 2, start - 1);
    host.moveTracks(ref, start, start + 1, start + 1);
}

// E1: an edit's list made from the one before, with only what the edit touched taken from the host, on a 50k fake.
// Every patched list is checked against the playlist (FakePlaylistHost::snapshotPatched, g_fakePatchMismatches).
void tablePatchedLists() {
    const size_t fiftyK = 50000;
    struct Edit {
        const char *what;
        std::function<void(Rig &, const PlaylistRef &, size_t)> make;
    };
    const std::vector<Edit> edits = {
        {"a tag edit", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.retag(a, at + 2, at + 3, "tagged since"); }},
        {"an insert", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.insertTracks(a, at + 2, fakeAlbumTracks(1, 1, "new")); }},
        {"a removal", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.removeTracks(a, at + 2, at + 3); }},
        {"a group's first track replaced", [](Rig &r, const PlaylistRef &a, size_t at) {
             r.host.replaceTracks(a, at, fakeAlbumTracks(1, 1, "other"));
         }},
        {"a reorder in a group", [](Rig &r, const PlaylistRef &a, size_t at) { r.host.moveTracks(a, at + 1, at + 2, at + 3); }},
    };
    for (const Edit &edit : edits) {
        g_context = std::string("patched: ") + edit.what + ", three in a row";
        Rig r;
        const PlaylistRef a = r.add("A", fiftyK);
        r.store.landed[a] = {40000, 0};
        r.cacheLayout(a);
        r.openSettled(a);
        r.resetCounts();
        for (const size_t at : {(size_t)40000, (size_t)20000, (size_t)49980}) {
            edit.make(r, a, at);
            r.settle();
            CHECK(sameAsWholeList(r, a), "the whole list's groups");
        }
        CHECK_EQ(r.opens, 0, "with no open");
        CHECK_EQ(r.snapshots, 0, "no list copied whole");
        CHECK_EQ(r.patches, 3, "each made from the one before");
    }

    g_context = "patched: a list a job still holds is copied whole";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 2000);
        r.cacheLayout(a);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "validation holds the list it was given");
        r.resetCounts();
        r.host.insertTracks(a, 1000, fakeAlbumTracks(1, 1, "new"));
        r.pump();
        CHECK_EQ(r.patches, 0, "not patched");
        CHECK_EQ(r.snapshots, 1, "but copied");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "and it comes out as the whole list's");
    }

    g_context = "patched: a list taken while a note waits for its flush is copied whole";
    {
        Rig r;
        const PlaylistRef a = r.add("A", 2000);
        r.openSettled(a);
        // An insert and a removal that keep the count, with their flush's hop still to come.
        r.host.insertTracks(a, 100, fakeAlbumTracks(1, 1, "new"));
        r.host.removeTracks(a, 500, 501);
        // A settings change before that hop: its open takes the list with both in it already, and its validation's
        // answer takes the flush first, with the list let go of by then.
        r.changeSettings(kGrouping, [] {});
        r.resetCounts();
        r.detector.completeAll();
        r.settle();
        CHECK_EQ(r.patches, 0, "the flush doesn't build on it: that would make both edits twice");
        CHECK(sameAsWholeList(r, a), "and the groups are the whole list's");
    }

    g_context = "patched: a clean switch back takes back the list it left with";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "a clean open");
        CHECK_EQ(r.snapshots, 0, "no list taken from the host");
        r.resetCounts();
        r.host.insertTracks(a, 1000, fakeAlbumTracks(1, 1, "new"));
        r.settle();
        CHECK_EQ(r.snapshots, 0, "the first edit copies no list");
        CHECK_EQ(r.patches, 1, "it patches the one A was left with");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        r.host.tracksChanged({pathAt(r, a, 20)});
        r.settle();
        CHECK_EQ(r.snapshots, 0, "and a lookup after it takes none either");
    }

    g_context = "patched: a list marked since it was taken isn't taken back";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        // Another track in A's place 12 while B is on screen: A is marked, and the list it was left with is stale.
        r.host.replaceTracks(a, 12, fakeAlbumTracks(1, 1, "other"));
        // A put after that mark, as if A's entry had been read again since: clean, with a list that isn't A's.
        r.shared.stamps[a].readMarks = r.shared.markSequence;
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "a clean open");
        r.resetCounts();
        r.host.insertTracks(a, 1000, fakeAlbumTracks(1, 1, "new"));
        r.settle();
        CHECK_EQ(r.patches, 0, "the first edit doesn't patch the stale list");
        CHECK_EQ(r.snapshots, 1, "it copies the playlist's");
    }

    // The gap the panel can't hear (E1, FX4): the host switches away and back before the panel's switch block runs, and
    // an edit on the list in between, which keeps its count, was noted by nobody, as the callback hears the active
    // playlist only. The store marked it, and with no other edit since, the switch handler sees that mark and opens the
    // list again (FX5): the list taken again and validated, with the groups up kept until validation says otherwise.
    g_context = "patched: an edit nobody heard while the host was away and back opens the list again at the switch handler";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.resetCounts();
        r.host.activate(b);
        r.host.replaceTracks(a, 12, fakeAlbumTracks(1, 1, "unheard"));
        r.host.activate(a);
        r.pump();
        CHECK(isCurrent(r, a), "the panel never left A");
        CHECK_EQ(r.shared.flushes, 0, "and no flush brought the edit");
        CHECK_EQ(r.opens, 1, "but the store had marked A since the panel last heard every change to it, so it opened it again");
        CHECK_EQ(r.snapshots, 1, "the list taken again");
        CHECK(r.validationOut(), "and validated");
        CHECK_EQ(r.shownDirty().has_value() ? r.shownDirty()->end : 0, kTracks, "with the groups up kept, all of them to read");
        CHECK_TOP(r, 1503, 7, "the viewport where it was");
        r.completeEverything();
        CHECK_EQ(r.corrections, 1, "validation finds the unheard track's group");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK_TOP(r, 1503, 7, "held through the correction");
        r.host.activate(b);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.opens, 1, "a switch away and back with nothing marked opens nothing");
        r.host.insertTracks(a, 1000, fakeAlbumTracks(1, 1, "heard"));
        r.settle();
        CHECK_EQ(r.patchMismatches, 0, "the next heard edit's list was the playlist's where the host looked");
        CHECK_EQ(r.patches, 1, "and patched");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    // One that changed the count is opened again as an edit whose counts don't follow on would be: a window.
    g_context = "patched: an add nobody heard while the host was away and back opens a window";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.probe.userScrollToTrack(1503, 7);
        r.resetCounts();
        r.host.activate(b);
        r.host.insertTracks(a, 1000, fakeAlbumTracks(3, 3, "unheard"));
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.opens, 1, "opened again");
        CHECK_EQ(r.shown().itemCount, kTracks + 3, "with the count as it is");
        CHECK(r.continuationOut(), "a window, its correction off main");
        CHECK_TOP(r, 1503, 7, "at the same index, as nothing says where the unheard tracks went");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    // A flush with only a tag change in it, ahead of the switch handler, isn't an item event: the mark still shows.
    g_context = "patched: a tag change's flush ahead of the switch handler leaves an edit nobody heard to it";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.resetCounts();
        r.host.activate(b);
        r.host.replaceTracks(a, 12, fakeAlbumTracks(1, 1, "unheard"));
        r.host.activate(a);
        r.host.tracksChanged({pathAt(r, a, 500)});
        r.pump();
        CHECK_EQ(r.shared.flushes, 1, "the tag change's flush went first");
        CHECK_EQ(r.opens, 1, "and the switch handler still opened the list again");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK_EQ(r.findsDropped, 1, "the lookup from before that open dropped, as the open read the list after it");
    }

    // The same with an edit heard after it, before the switch handler runs: the flush first brings that one, and the
    // marks can't tell the two apart, so the switch handler sees nothing it hasn't heard. What's left is the host's check
    // of a patched list: the next heard edit builds on the list held, so the host holds it to the playlist first.
    g_context = "patched: an edit nobody heard next to one that was heard is caught, and the list copied whole";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.resetCounts();
        r.host.activate(b);
        r.host.replaceTracks(a, 1001, fakeAlbumTracks(1, 1, "unheard"));
        r.host.activate(a);
        r.host.insertTracks(a, 1000, fakeAlbumTracks(1, 1, "heard"));
        r.settle();
        CHECK(isCurrent(r, a) && r.opens == 0, "the panel never left A, and opened nothing for the unheard edit");
        CHECK_EQ(r.patchMismatches, 1, "the held list didn't have the playlist's track next to the heard edit");
        CHECK_EQ(r.patches, 0, "so it wasn't built on");
        CHECK_EQ(r.snapshots, 1, "the whole list copied instead");
        // The groups can still miss the unheard track, as the heard edit's span reads only around itself: that gap is
        // S21's. But the list held is the playlist's, so a lookup finds that track where it is, and its span reads it.
        r.host.tracksChanged({pathAt(r, a, 1002)});
        r.settle();
        CHECK(r.lastFound.size() == 1 && r.lastFound[0].begin == 1002 && r.lastFound[0].end == 1003,
              "the unheard track found where it is");
        CHECK(sameAsWholeList(r, a), "and the groups read there");
    }

    // What it can't see: an edit nobody heard away from the heard one's neighbours and the spread. The fake host's whole
    // compare, the product's debug build's, catches it; a release build keeps that track wrong in the list held until
    // the next whole read: an open, a validation, a list held by a job.
    g_context = "patched: an edit nobody heard away from every place checked gets past";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        const PlaylistDelta heard = [] {
            PlaylistChangeFlush flush([] {});
            flush.noteInserted(PlaylistRef(), 1000, 1, 2000);
            PlaylistChangesPtr taken = flush.take();
            return taken->deltas[0];
        }();
        const std::optional<TrackPatch> patch = trackPatchFor({&heard}, kTracks);
        const std::vector<PatchCheck> places = patch ? patchCheckPlaces(*patch) : std::vector<PatchCheck>();
        CHECK(patch && !places.empty() &&
                  std::none_of(places.begin(), places.end(), [](const PatchCheck &c) { return c.now == 1502; }),
              "1502 after the insert isn't a place the host looks at");
        r.resetCounts();
        const int before = g_fakePatchMismatches;
        // With a heard edit before the switch handler runs, as above: otherwise that handler opens the list again.
        r.host.activate(b);
        r.host.replaceTracks(a, 1501, fakeAlbumTracks(1, 1, "unheard"));
        r.host.activate(a);
        r.host.insertTracks(a, 1000, fakeAlbumTracks(1, 1, "heard"));
        r.settle();
        CHECK_EQ(r.opens, 0, "nothing opened");
        CHECK_EQ(r.patchMismatches, 0, "the places checked all matched");
        CHECK_EQ(g_fakePatchMismatches, before + 1, "only a whole compare sees it");
        g_fakePatchMismatches = before;  // expected here: the final check is for every other table
    }

    g_context = "patched: a switch back that isn't clean lets go of the list it was left with";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        CHECK_EQ(r.session.parkedLists(), 1, "A's list kept");
        r.shared.stamps.erase(a);  // as if read from its file: never clean
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "not clean");
        CHECK_EQ(r.session.parkedLists(), 1, "B's kept, A's let go of, as A's open took the list again");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    // A removed playlist's list goes with it, whichever playlist is on screen: by GUID, at the set-changed handler.
    g_context = "patched: a playlist removed while another is on screen lets go of the list kept for it";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        const PlaylistRef c = r.add("C");
        r.openSettled(c);
        CHECK_EQ(r.session.parkedLists(), 2, "A's and B's lists kept");
        CHECK(r.listsAlive(a) > 0, "A's list is held");
        r.host.movePlaylist(c, 0);
        r.pump();
        CHECK_EQ(r.session.parkedLists(), 2, "a reorder keeps both");
        r.host.removePlaylist(a);
        r.pump();
        CHECK(isCurrent(r, c), "C still on screen");
        CHECK_EQ(r.session.parkedLists(), 1, "A's list let go of with A");
        CHECK_EQ(r.listsAlive(a), 0, "and no list of A's is held anywhere");
        CHECK(r.listsAlive(b) > 0, "B's is still kept");
        r.host.activate(b);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "B's switch back is clean");
        r.resetCounts();
        r.host.insertTracks(b, 1000, fakeAlbumTracks(1, 1, "new"));
        r.settle();
        CHECK_EQ(r.patches, 1, "and patches the list it took back");
    }

    g_context = "patched: what's kept for playlists left is at most kParkedLists";
    {
        Rig r;
        std::vector<PlaylistRef> refs;
        for (size_t i = 0; i < kParkedLists + 2; i++) refs.push_back(r.add("L" + std::to_string(i)));
        for (const PlaylistRef &ref : refs) r.openSettled(ref);
        // Back to the first, which is past what's kept: its clean open finds no list of its own.
        r.host.activate(refs[0]);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "a clean open");
        r.resetCounts();
        r.host.insertTracks(refs[0], 1000, fakeAlbumTracks(1, 1, "new"));
        r.settle();
        CHECK_EQ(r.snapshots, 1, "its first edit copies the list");
        // The last but one, which is kept.
        r.host.activate(refs[kParkedLists]);
        r.pump();
        r.resetCounts();
        r.host.insertTracks(refs[kParkedLists], 1000, fakeAlbumTracks(1, 1, "new"));
        r.settle();
        CHECK_EQ(r.patches, 1, "one that's kept is patched");
    }
}

void tableClean() {
    g_context = "clean: a switch back to a list nothing has changed";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        CHECK(r.shared.clean(a), "A was put at the epoch now, and nothing has marked it");
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "a clean open");
        CHECK_EQ(r.snapshots, 0, "no list taken");
        CHECK_EQ(r.detector.headerCalls, 0, "nothing read");
        CHECK_EQ(r.detector.pendingJobs(), 0, "and no validation");
        CHECK_TOP(r, 1503, 7, "where A was left, at once");
        CHECK(sameAsWholeList(r, a), "with the whole list's groups");
        CHECK_EQ(r.shownEpoch(), r.shared.metadbEpoch, "known right at the epoch now");
        r.completeEverything();
        CHECK_EQ(r.applied, 0, "nothing comes back later");
        CHECK_EQ(r.probe.anchorsApplied, 1, "only the landing");
    }

    g_context = "clean: a file is validated once, then clean";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.openSettled(b);
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "a file is never clean");
        CHECK_EQ(r.snapshots, 1, "the list taken for the fingerprint");
        CHECK(r.validationOut(), "and validation out");
        r.completeEverything();
        CHECK_EQ(r.corrections, 0, "it finds nothing");
        CHECK_EQ(r.layoutWrites, 0, "and writes nothing");
        CHECK(r.shared.clean(a), "but the entry is stamped at the epoch its job began at");
        r.openSettled(b);
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "so the next switch back is clean");
        CHECK_TOP(r, 1503, 7, "at A's position");
    }

    g_context = "marks: every kind of item event on a list not on screen";
    for (int kind = 0; kind < 5; kind++) {
        Rig r;
        const auto [a, b] = bothSettled(r);
        switch (kind) {
            case 0: r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new")); break;
            case 1: r.host.removeTracks(a, 100, 105); break;
            case 2: r.host.moveTracks(a, 0, 5, 1000); break;
            case 3: r.host.retag(a, 10, 12, "tagged since"); break;
            case 4: replaceInsideAGroup(r.host, a); break;
        }
        r.pump();
        r.completeEverything();
        CHECK(!r.shared.clean(a), "A is marked");
        CHECK(kind == 3 || r.shared.clean(b), "and B, on screen, isn't, unless the epoch moved");
        CHECK_EQ(r.edits, 0, "B's panel heard nothing about A");
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "so A's switch back isn't clean");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "and ends with the whole list's groups");
        CHECK(r.shared.clean(a), "put again, clean");
    }

    g_context = "marks: an edit while away that the fingerprint can't see";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        replaceInsideAGroup(r.host, a);
        r.pump();
        CHECK(cacheMisleads(r, a), "what the cache holds for A passes its count and fingerprint");
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "the mark keeps it from going up as clean");
        CHECK(r.validationOut(), "so validation looks");
        CHECK_TOP(r, 1503, 7, "with A up meanwhile, at its position");
        r.completeEverything();
        CHECK_EQ(r.corrections, 1, "and finds it");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK_TOP(r, 1503, 7, "the anchor held");
        CHECK(r.shared.clean(a), "put, with the mark cleared");
    }

    g_context = "marks: the list on screen, edited in the turn it's left";
    {
        // The flush that takes the edit is the switch, so A's deltas aren't applied (S20): what's stored for it
        // is from before. Why the active list is marked too, where the design marked only the others.
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "A up, clean");
        r.resetCounts();
        swapAcrossABoundary(r.host, a, 5);
        r.host.activate(b);
        r.pump();
        CHECK_EQ(r.edits, 0, "the flush was the switch: A's deltas weren't applied");
        CHECK(!r.shared.clean(a), "but A is marked");
        CHECK(cacheMisleads(r, a), "and what's stored for it would pass its count and fingerprint");
        r.completeEverything();
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "so its switch back isn't clean");
        r.completeEverything();
        CHECK_EQ(r.corrections, 1, "and validation finds the swap");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "marks: the list on screen, left with its span out";
    {
        // A long album at 1000 to 1599, so a swap at its end reads it all: past kInlineSpanTracks, off main.
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "A up, clean");
        r.resetCounts();
        swapAcrossABoundary(r.host, a, 1600);
        r.pump();
        CHECK_EQ(r.asyncSpans, 1, "its span off main");
        CHECK(!r.shared.clean(a), "A marked, and not put while its span is out");
        r.host.activate(b);
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the span dropped at the switch");
        CHECK(cacheMisleads(r, a), "so what's stored for A is from before, and passes its checks");
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "the mark: not clean");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "validation puts the swap up");
    }

    // A job's answer queued on main ahead of the panel's switch block: the panel is still on the list, the flush its
    // hop takes first has nothing about it, as the callback only notes the active list, and its put is of what it read
    // before an item event that came after the host switched away.
    g_context = "marks: a validation's answer after a switch away, with an item event in between";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "A's file up, its validation out");
        r.resetCounts();
        r.host.activate(b);
        swapAcrossABoundary(r.host, a, 5);
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "the answer is taken, the panel still on A");
        CHECK(!r.shared.clean(a), "but it read A before the swap, so A stays marked");
        CHECK(cacheMisleads(r, a), "where what's stored for A would pass its count and fingerprint");
        r.pump();
        r.completeEverything();
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "so the switch back isn't clean");
        CHECK(r.validationOut(), "and validation looks");
        r.completeEverything();
        CHECK_EQ(r.corrections, 1, "and finds the swap");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK(r.shared.clean(a), "put from a read after the mark: clean");
    }

    g_context = "marks: a first visit's correction after a switch away, with an item event in between";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK(r.continuationOut(), "no file: a window, and its correction out");
        r.host.activate(b);
        swapAcrossABoundary(r.host, a, 5);
        r.detector.completeAll();
        CHECK(r.layouts.count(a) == 1, "the correction lands, and A's first entry is put");
        CHECK(!r.shared.clean(a), "from a read before the swap: marked, though nothing was held when the swap came");
        CHECK(cacheMisleads(r, a), "where it would pass its count and fingerprint");
        r.pump();
        r.completeEverything();
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "not clean");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "validation finds the swap");
    }

    g_context = "marks: an edit's span landing after a switch away, with another edit in between";
    {
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "A up, clean");
        swapAcrossABoundary(r.host, a, 1600);
        r.pump();
        CHECK(r.spanOut(), "its span off main");
        r.resetCounts();
        r.host.activate(b);
        swapAcrossABoundary(r.host, a, 5);
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "the span lands, the panel still on A");
        CHECK(!r.shared.clean(a), "it read before the second swap: A stays marked");
        r.pump();
        r.completeEverything();
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "not clean");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "validation finds the second swap");
    }

    g_context = "marks: an edit on the list on screen leaves it clean";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.activate(a);
        r.pump();
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.inlineSpans, 1, "read inline");
        CHECK(r.shared.clean(a), "and put at the stamp it was built on, which clears the insert's mark");
        r.openSettled(b);
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "a clean switch back");
        CHECK(sameAsWholeList(r, a), "with the insert in it");
        CHECK_TOP(r, 1508, 7, "and the track it held");
    }

    g_context = "marks: a span on a hit still to be validated";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.cacheLayout(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "the file's validation out");
        r.host.insertTracks(a, 100, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.inlineSpans, 1, "an insert read inline");
        CHECK_EQ(r.shownEpoch(), kNoMetadbEpoch, "built on a file, so known right at no epoch");
        CHECK(!r.shared.clean(a), "and put that way: not clean");
        r.completeEverything();
        CHECK(r.shared.clean(a), "until the validation it started again stamps it");
    }

    g_context = "epoch: library traffic about other tracks costs one validation, and nothing visible";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        const uint64_t before = r.shared.metadbEpoch;
        r.host.tracksChanged({"file://in no list"});
        r.pump();
        r.completeEverything();
        CHECK_EQ(r.shared.metadbEpoch, before + 1, "the epoch moved");
        CHECK(!r.shared.clean(a) && !r.shared.clean(b), "and nothing's clean at it");
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "A isn't clean");
        CHECK_TOP(r, 1503, 7, "but up at once all the same, from memory");
        CHECK(r.validationOut(), "with one validation off main");
        r.completeEverything();
        CHECK_EQ(r.corrections, 0, "which finds nothing");
        CHECK_EQ(r.layoutWrites, 0, "and writes nothing");
        CHECK_EQ(r.probe.anchorsApplied, 1, "nothing moved");
        CHECK(r.shared.clean(a), "clean again, at the new epoch");
        r.openSettled(b);
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "so the next switch back is free");
    }

    g_context = "epoch: a tag update of the list's tracks while away, with no playlist event";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.retagUnseen(a, 10, 12, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 10), pathAt(r, a, 11)});
        r.pump();
        r.completeEverything();
        CHECK(r.shared.clean(b) == false, "every entry waits for a validation now");
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "A's validation");
        r.completeEverything();
        CHECK_EQ(r.corrections, 1, "finds the tags");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "epoch: a note while validation is out";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.cacheLayout(a);
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        CHECK(r.validationOut(), "validation out, asked for at the epoch then");
        r.host.tracksChanged({"file://in no list"});
        r.pump();
        r.completeEverything();
        CHECK(!r.shared.clean(a), "its answer is stamped with the epoch it began at, which has moved since");
        r.openSettled(b);
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "so one more validation");
        r.completeEverything();
        CHECK(r.shared.clean(a), "and then clean");
    }

    g_context = "epoch: a tag edit on the list on screen";
    {
        // The span over the tracks found reads only them, so the layout keeps the stamp it was built on,
        // which the edit's note has moved past: the next switch back validates once.
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.activate(a);
        r.pump();
        r.host.retag(a, 10, 12, "tagged since");
        r.pump();
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the edit is up");
        CHECK(!r.shared.clean(a), "put at the stamp it was built on, older than the epoch now");
        r.openSettled(b);
        r.resetCounts();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "one validation");
        r.completeEverything();
        CHECK_EQ(r.corrections, 0, "which finds what's up right");
        CHECK(r.shared.clean(a), "then clean");
    }

    g_context = "what gets past: a change nothing reported";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.retagUnseen(a, 10, 12, "tagged since");
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "clean: no event said A changed");
        CHECK(!sameAsWholeList(r, a), "so the old groups stay up, where validation found it on every switch back before");
        r.host.tracksChanged({"file://in no list"});
        r.pump();
        r.completeEverything();
        CHECK(!sameAsWholeList(r, a), "a note for other tracks doesn't read A's on screen");
        r.openSettled(b);
        r.host.activate(a);
        r.pump();
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "but any metadb note since makes the next switch back validate, which finds it");
    }

    g_context = "what gets past: the next launch's validation finds it";
    {
        Shared shared;
        PlaylistRef a;
        {
            Rig panel(shared);
            a = bothSettled(panel).a;
            panel.host.activate(a);
            panel.pump();
            CHECK_EQ(panel.cleanOpens, 1, "A up, clean");
        }
        shared.host.retagUnseen(a, 10, 12, "tagged since");
        shared.relaunch();
        Rig next(shared);
        next.loadView();
        CHECK_EQ(next.cleanOpens, 0, "the next launch reads A's file, never clean");
        CHECK(next.validationOut(), "so it validates");
        next.completeEverything();
        CHECK(sameAsWholeList(next, a), "and finds it");
    }

    g_context = "rename: keeps an entry clean, and keeps its mark";
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        r.host.renamePlaylist(a, "A, renamed");
        r.pump();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 1, "a rename changes no track, and the entry goes by GUID");
    }
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        replaceInsideAGroup(r.host, a);
        r.host.renamePlaylist(a, "A, renamed");
        r.pump();
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "the mark stays with A under its new name");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "and validation finds the edit");
    }

    g_context = "remove: marks go by GUID, whatever the numbers become";
    {
        Rig r;
        const PlaylistRef x = r.add("X");
        const auto [a, b] = bothSettled(r);  // X is 0, A 1, B 2
        replaceInsideAGroup(r.host, a);      // marked as number 1, which is A
        r.host.removePlaylist(x);            // now A is 0 and B is 1
        r.pump();
        CHECK(!r.shared.clean(a), "A's mark stays on A");
        CHECK(r.shared.clean(b), "B, with A's old number now, isn't marked");
        replaceInsideAGroup(r.host, b);      // B is on screen: number 1 now names B
        r.pump();
        r.completeEverything();
        CHECK(r.shared.clean(b), "an edit after the removal goes to what has the number now, and B's panel put it");
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "A validates");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "and finds its edit");
    }
    {
        Rig r;
        const auto [a, b] = bothSettled(r);
        replaceInsideAGroup(r.host, a);
        r.host.removePlaylist(a);
        r.pump();
        const PlaylistRef again = r.add("A");
        CHECK(!(again == a), "a playlist made with the removed one's name has a GUID of its own");
        r.host.activate(again);
        r.pump();
        CHECK_EQ(r.cleanOpens, 0, "so the removed one's entry, marked or not, is nothing to it");
        CHECK(r.probe.detectedGroupCount() < kTracks / kGroupSize, "a window");
    }

    g_context = "no panel: the marks and the epoch are the process's";
    {
        Shared shared;
        PlaylistRef a, b;
        {
            Rig panel(shared);
            const TwoLists both = bothSettled(panel);
            a = both.a;
            b = both.b;
        }
        replaceInsideAGroup(shared.host, a);
        shared.host.pumpHeard([&shared](const FakeHeard &heard) { shared.deliver(heard); });
        CHECK(!shared.clean(a), "marked with no panel at all");
        CHECK(shared.clean(b), "and only A");
        shared.host.tracksChanged({"file://in no list"});
        CHECK(!shared.clean(b), "the epoch moves with no panel too");
        shared.host.activate(a);
        Rig next(shared);
        next.loadView();
        CHECK_EQ(next.cleanOpens, 0, "a panel made then validates A");
        next.completeEverything();
        CHECK(sameAsWholeList(next, a), "and finds the edit");
    }

    g_context = "no panel: one closed with its span out";
    {
        Shared shared;
        PlaylistRef a;
        {
            Rig panel(shared);
            std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
            for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
            a = panel.host.createPlaylist("A", tracks);
            panel.openSettled(a);
            swapAcrossABoundary(panel.host, a, 1600);
            panel.pump();
            CHECK(panel.spanOut(), "a span out as the panel closes");
        }
        Rig next(shared);
        next.loadView();
        CHECK_EQ(next.cleanOpens, 0, "the mark: a panel made then doesn't take what's stored as clean");
        next.completeEverything();
        CHECK(sameAsWholeList(next, a), "and validation puts the swap up");
    }

    g_context = "two panels: one entry, clean for both";
    {
        Rig first;
        Rig second(first.shared);
        const PlaylistRef a = first.add("A");
        const PlaylistRef b = first.add("B");
        first.host.activate(a);
        first.pump();
        first.completeEverything();
        second.completeEverything();
        first.host.activate(b);
        first.pump();
        first.completeEverything();
        second.completeEverything();
        first.resetCounts();
        second.resetCounts();
        first.host.activate(a);
        first.pump();
        CHECK_EQ(first.cleanOpens, 1, "clean in one");
        CHECK_EQ(second.cleanOpens, 1, "and in the other");
        CHECK_EQ(first.detector.pendingJobs() + second.detector.pendingJobs(), 0, "with no validation in either");
    }
}

// --- o, s, t, u, w and P5 (S22) ---

void tableO() {
    g_context = "o: the user scrolls in a window, then its correction";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.probe.userScrollToTrack(1520, 4);
        CHECK(r.probe.trackInDetectedGroup(1520), "still in what the window read");
        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "the correction came");
        CHECK_TOP(r, 1520, 4, "and the live viewport is kept, not the saved anchor");
        CHECK_ANCHOR(landedFor(r, a), 1520, 4, "which is what's stored");
    }

    g_context = "o: the user scrolls while a hit validates, and it finds a difference";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.retagUnseen(a, 1200, 1202, "tagged since");
        r.host.activate(a);
        r.pump();
        r.probe.userScrollToTrack(1700, 11);
        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "one correction");
        CHECK_TOP(r, 1700, 11, "the live viewport");
        CHECK_ANCHOR(landedFor(r, a), 1700, 11, "stored");
    }

    g_context = "o: the user scrolls while an edit's span is off main";
    {
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "A long album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        CHECK(r.spanOut(), "the span out");
        r.probe.userScrollToTrack(300, 9);
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "it landed");
        CHECK_TOP(r, 300, 9, "with the live viewport kept");
        CHECK_ANCHOR(landedFor(r, a), 300, 9, "and stored");
    }
}

void tableS() {
    const auto taller = [](Rig &r, double rowHeight, double artSize) {
        DisplayPolicy policy = r.probe.policy();
        policy.rowHeight = rowHeight;
        policy.albumArtSize = artSize;
        r.probe.setPolicy(policy);
    };

    g_context = "s: row height changes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        const double y = r.probe.y();
        r.changeSettings(kLayout, [&] { taller(r, 30, 154); });
        CHECK_TOP(r, 1503, 7, "the anchor track holds");
        CHECK(r.probe.y() != y, "though the rows above it moved");
        CHECK_EQ(r.opens, 0, "no open");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
        CHECK_EQ(r.detector.headerCalls, 0, "nothing read");
        CHECK_EQ(r.probe.anchorsApplied, 1, "landed once");
    }

    g_context = "s: art size changes, so padding does";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.changeSettings(kLayout, [&] { taller(r, kRow, 300); });
        CHECK_TOP(r, 1503, 7, "the anchor track holds");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
    }

    g_context = "s: row height changes while a window's correction is out";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        const size_t k = r.estimatedK();
        r.resetCounts();
        r.changeSettings(kLayout, [&] { taller(r, 30, 154); });
        CHECK_TOP(r, 1503, 7, "the anchor track holds");
        CHECK_EQ(r.estimatedK(), k, "K kept");
        CHECK(r.continuationOut(), "and the correction carries on");
        CHECK_EQ(r.detector.windowReads, 0, "with no window read again");
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "it lands");
        CHECK_TOP(r, 1503, 7, "through the new rows");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "s: the header bar changes height";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.changeSettings(kAppearance, [&] { r.probe.resizeViewport(kViewport - 12); }, true);
        CHECK_TOP(r, 1503, 7, "the anchor track holds");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
    }

    // Phase 6's exit in units (D169, D170): every style field is kLayout, so a switch derives again from the groups in
    // memory, the styled way for Rows and Grid, and applies the anchor the controller gives it, which across styles is a
    // re-based one (D177), once.
    g_context = "s: three style switches in a row";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        const DisplayPolicy list = r.probe.policy();
        const size_t groups = r.probe.groupCount();
        const NSInteger listRows = r.probe.rowCount();
        CHECK_EQ(groups, kTracks / kGroupSize, "the whole list's groups");
        const struct {
            long style;
            double rowHeight;
            long headerStyle;  // the view's, from styledViewSettings
            ScrollAnchor anchor;
            NSInteger rows;
            const char *what;
        } kSwitches[] = {
            {kDisplayStyleRows, rowsTrackHeight(1), 0, {1503, 7}, (NSInteger)(kTracks + groups), "to Rows, light headers"},
            {kDisplayStyleGrid, kRow, 3, {1600, 0}, (NSInteger)kTracks, "to Grid, at another track"},
            {kDisplayStyleList, kRow, list.headerStyle, {1503, 7}, listRows, "back to List"},
        };
        int applied = 0;
        for (const auto &to : kSwitches) {
            g_context = std::string("s: three style switches in a row, ") + to.what;
            CHECK(r.session.beginSettingsChange().has_value(), "a track on screen to take");
            DisplayPolicy policy = list;
            policy.displayStyle = to.style;
            policy.rowHeight = to.rowHeight;
            policy.headerStyle = to.headerStyle;
            r.probe.setPolicy(policy);
            r.session.endSettingsChange(to.anchor, kLayout, false);
            applied++;
            CHECK_EQ(r.probe.anchorsApplied, applied, "landed once");
            CHECK_TOP(r, to.anchor.index, to.anchor.offset, "on the anchor it was given");
            CHECK_EQ(r.probe.rowCount(), to.rows, "derived again: no padding in Rows and Grid, List's own back");
            CHECK_EQ(r.probe.groupCount(), groups, "from the same groups");
            CHECK_EQ(r.opens, 0, "no open");
            CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
            CHECK_EQ(r.detector.headerCalls, 0, "nothing read");
            CHECK_EQ(r.detector.windowReads, 0, "no window read");
            CHECK_EQ(r.detector.spanReads, 0, "no span read");
            CHECK_EQ(r.snapshots, 0, "no list taken");
            CHECK_EQ(r.layoutWrites, 0, "no layout file written");
        }
        CHECK(listRows > (NSInteger)(kTracks + groups), "List's padding rows, which the styles don't have");
    }
}

void tableT() {
    // Tracks with a disc each, which only a subgroup pattern shows.
    const auto withDiscs = [](Rig &r) {
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 0; i < tracks.size(); i++) tracks[i].subgroup = (i % kGroupSize < 2) ? "1" : "2";
        return r.host.createPlaylist("A", tracks);
    };

    g_context = "t: a preset change";
    {
        Rig r;
        const PlaylistRef a = withDiscs(r);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        const std::string oldKey = r.layouts[a].specKey;
        r.resetCounts();
        r.changeSettings(kGrouping, [&] { r.detector.spec.subgroupPattern = "%discnumber%"; });
        CHECK_EQ(r.opens, 1, "the list opens again");
        CHECK(r.detector.windowReads > 0, "the miss path: a window read on main");
        CHECK(r.probe.trackInDetectedGroup(1503), "around the anchor");
        CHECK_TOP(r, 1503, 7, "the intent is the anchor taken before the change");
        CHECK(r.continuationOut(), "the rest detecting");
        r.detector.completeAll();
        CHECK_TOP(r, 1503, 7, "held through the correction");
        CHECK(sameAsWholeList(r, a), "with the new spec's groups");
        CHECK(r.layouts[a].specKey != oldKey && r.layouts[a].specKey == r.detector.spec.key(), "and the old cache overwritten");
    }

    g_context = "t: grouping turned off";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.changeSettings(kGrouping, [&] { r.detector.spec.headerPattern = ""; });
        CHECK_EQ(r.probe.groupCount(), 0, "flat rows");
        CHECK_TOP(r, 1503, 7, "put back on the anchor");
        CHECK_EQ(r.detector.pendingJobs(), 0, "nothing to detect");
    }

    g_context = "t: grouping turned on";
    {
        Rig r;
        r.detector.spec.headerPattern = "";
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        CHECK_TOP(r, 1503, 7, "flat, at the anchor");
        r.resetCounts();
        r.changeSettings(kGrouping, [&] { r.detector.spec.headerPattern = "%album%"; });
        CHECK(r.probe.trackInDetectedGroup(1503), "a window around it");
        CHECK_TOP(r, 1503, 7, "landing on it");
        r.detector.completeAll();
        CHECK_TOP(r, 1503, 7, "and held");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "t: a preset change while a window's correction is out";
    {
        Rig r;
        const PlaylistRef a = withDiscs(r);
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.probe.userScrollToTrack(1510, 3);
        r.changeSettings(kGrouping, [&] { r.detector.spec.subgroupPattern = "%discnumber%"; });
        CHECK_TOP(r, 1510, 3, "the viewport's track, not the saved anchor");
        r.detector.completeAll();
        CHECK_EQ(r.dropped, 1, "the old spec's answer dropped");
        CHECK_EQ(r.applied, 1, "the new one's taken");
        CHECK_TOP(r, 1510, 3, "held");
        CHECK(sameAsWholeList(r, a), "the new spec's groups");
    }
}

void tableU() {
    g_context = "u: two panels on one active playlist";
    {
        Rig first;
        Rig second(first.shared);
        const PlaylistRef a = first.add("A");
        const PlaylistRef b = first.add("B");
        first.store.landed[a] = {1503, 7};
        first.cacheLayout(a);
        first.host.activate(a);
        first.pump();
        first.completeEverything();
        second.completeEverything();
        CHECK_TOP(first, 1503, 7, "both open at the stored position");
        CHECK_TOP(second, 1503, 7, "both");
        second.probe.userScrollToTrack(800, 3);

        first.host.retag(a, 10, 12, "tagged since");
        first.pump();
        first.completeEverything();
        second.completeEverything();
        CHECK_TOP(first, 1503, 7, "each keeps its own viewport through an edit");
        CHECK_TOP(second, 800, 3, "the other's too");

        first.host.activate(b);
        first.pump();
        first.completeEverything();
        second.completeEverything();
        first.host.activate(a);
        first.pump();
        CHECK_TOP(first, 1503, 7, "and each comes back to its own");
        CHECK_TOP(second, 800, 3, "from what it holds");
        CHECK_EQ(first.layouts.count(a), 1, "with one entry in the store for the list");
        CHECK(sameAsWholeList(first, a) && sameAsWholeList(second, a), "both on the whole list's groups");
    }
}

void tableW() {
    g_context = "w: quit during a first visit's detection";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.probe.userScrollToTrack(1504, 2);
        const size_t detected = r.probe.detectedGroupCount();
        r.quit();
        CHECK_ANCHOR(landedFor(r, a), 1504, 2, "the anchor saved");
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the result ignored");
        CHECK_EQ(r.applied, 0, "nothing applied");
        CHECK_EQ(r.probe.detectedGroupCount(), detected, "what's on screen untouched");
        CHECK_EQ(r.layouts.count(a), 0, "and nothing put");
    }

    g_context = "w: quit while a hit validates";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.retagUnseen(a, 10, 12, "tagged since");
        r.host.activate(a);
        r.pump();
        r.quit();
        r.completeEverything();
        CHECK_EQ(r.dropped, 1, "the result ignored");
        CHECK_EQ(r.corrections, 0, "no correction");
        CHECK_ANCHOR(landedFor(r, a), 1503, 7, "the anchor saved");
    }

    g_context = "w: quit with a lookup out";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.host.retagUnseen(a, 500, 501, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 500)});
        r.pump();
        CHECK_EQ(r.detector.pendingFinds(), 1, "the lookup out");
        r.quit();
        r.completeEverything();
        CHECK_EQ(r.trackFilterHits, 0, "its answer finds nothing to go by");
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "and reads nothing");
    }
}

// --- p (S23): the knob held while an answer comes ---

void tableP() {
    g_context = "p: knob held, correction arrives, knob released";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        // The knob dragged into what's estimated, and held there.
        r.knobHeld = true;
        r.probe.userScrollToTrack(1800, 3);
        CHECK(!r.probe.trackInDetectedGroup(1800), "where it's held is estimated");
        const size_t detected = r.probe.detectedGroupCount();
        const int applied = r.probe.anchorsApplied;
        r.detector.completeAll();
        CHECK_EQ(r.applied, 1, "the answer came");
        CHECK_EQ(r.knobWaits, 1, "and waits");
        CHECK(r.session.knobWaiting(), "for the knob");
        CHECK_EQ(r.corrections, 0, "no commit while held");
        CHECK_EQ(r.session.counts().drifts, 0, "and no drift marked");
        CHECK_EQ(r.probe.detectedGroupCount(), detected, "the window's groups are still up");
        CHECK_EQ(r.probe.anchorsApplied, applied, "and the viewport wasn't touched");
        CHECK_TOP(r, 1800, 3, "it's where the knob put it");
        CHECK(r.continuationOut(), "the correction counts as out");
        CHECK(r.session.workPending(), "so the panel's work is pending");
        CHECK(!r.session.idleForBackgroundBuild(), "and the background builder waits");
        CHECK_EQ(r.layoutWrites, 0, "nothing written");
        CHECK_EQ(r.store.totalSaves, 0, "and no position");

        // The knob goes on moving: what's captured is where it is when it's let go.
        r.probe.userScrollToTrack(1900, 11);
        r.releaseKnob();
        CHECK_EQ(r.corrections, 1, "one commit, at release");
        CHECK_TOP(r, 1900, 11, "with the capture taken then: the track at the top at release holds");
        CHECK_DRIFT(r, 1, 0, Correction::Window, true, "its drift, a window's that waited, 0.00");
        CHECK_EQ(r.probe.detectedGroupCount(), kTracks / kGroupSize, "the whole list's groups");
        CHECK_EQ(r.layoutWrites, 1, "written");
        CHECK_ANCHOR(landedFor(r, a), 1900, 11, "with the position at release");
        CHECK(!r.session.knobWaiting(), "nothing waits");
        CHECK(!r.session.workPending(), "nothing out");

        r.releaseKnob();
        CHECK_EQ(r.corrections, 1, "a second end does nothing");
    }

    // The live scroll's end lost: a gesture's ended or momentum event that NSScrollView never saw leaves its live scroll
    // open, so the knob test reads held whenever the button is down. The controller's watch, asked for once something
    // waits, finds the button up and takes what waited, once, as at the live scroll's end.
    g_context = "p: the live scroll's end lost, the release found by the panel's watch";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.knobWatches, 0, "nothing waits, so nothing to watch for");
        r.knobHeld = true;  // a click or a drag on a row with the flag left on reads the same
        r.probe.userScrollToTrack(1800, 3);
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "the correction waits");
        CHECK_EQ(r.knobWatches, 1, "and the panel is asked to watch for the release");
        r.knobWatchFires();
        CHECK(r.session.knobWaiting(), "with the button still down it goes on waiting");
        CHECK_EQ(r.corrections, 0, "nothing committed");
        r.knobHeld = false;  // the button is up, and no live scroll's end comes
        r.probe.userScrollToTrack(1900, 11);
        r.knobWatchFires();
        CHECK(!r.session.knobWaiting(), "the watch took it");
        CHECK_EQ(r.corrections, 1, "one commit");
        CHECK_TOP(r, 1900, 11, "with the capture taken then");
        CHECK_EQ(r.probe.detectedGroupCount(), kTracks / kGroupSize, "the whole list's groups");
        CHECK_ANCHOR(landedFor(r, a), 1900, 11, "and the position then stored");
        r.releaseKnob();
        r.knobWatchFires();
        CHECK_EQ(r.corrections, 1, "a late live scroll end, or the watch again, takes nothing more");
        CHECK_EQ(r.knobWatches, 1, "asked once");

        // A lookup's answer and a job's waiting together: one watch, both taken at once.
        r.knobHeld = true;
        r.host.retagUnseen(a, 1490, 1492, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 1490)});
        r.pump();
        r.completeEverything();
        CHECK(r.session.knobWaiting(), "the lookup's answer waits");
        CHECK_EQ(r.knobWatches, 2, "a new watch for it");
        r.knobHeld = false;
        r.knobWatchFires();
        CHECK(!r.session.knobWaiting(), "taken by the watch");
        CHECK_EQ(r.trackFilterHits, 1, "the tracks found");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "with the tags as they are");
    }

    g_context = "p: the knob let go before the answer comes";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.probe.userScrollToTrack(1800, 3);
        r.releaseKnob();
        CHECK(!r.session.knobWaiting(), "nothing to wait for");
        r.detector.completeAll();
        CHECK_EQ(r.knobWaits, 0, "the answer didn't wait");
        CHECK_EQ(r.corrections, 1, "it landed at once");
        CHECK_TOP(r, 1800, 3, "holding the track");
        CHECK_DRIFT(r, 1, 0, Correction::Window, false, "its drift, one that didn't wait");
    }

    g_context = "p: a validation's correction while the knob is held";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.cacheLayout(a);
        r.host.retagUnseen(a, 1200, 1202, "tagged since");
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.probe.userScrollToTrack(1700, 11);
        r.detector.completeAll();
        CHECK_EQ(r.knobWaits, 1, "the answer waits");
        CHECK_EQ(r.corrections, 0, "no commit while held");
        CHECK(r.validationOut(), "the validation counts as out");
        CHECK(!sameAsWholeList(r, a), "the file's groups are still up");
        CHECK_TOP(r, 1700, 11, "where the knob is");
        r.probe.userScrollToTrack(1100, 2);
        r.releaseKnob();
        CHECK_EQ(r.corrections, 1, "one commit at release");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
        CHECK_TOP(r, 1100, 2, "the track at the top at release holds, with a header above it that wasn't there");
        CHECK_DRIFT(r, 1, 0, Correction::Validation, true, "its drift, a validation's that waited");
        CHECK_ANCHOR(landedFor(r, a), 1100, 2, "stored");
    }

    g_context = "p: an edit while the knob is held, with a window's correction waiting";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "the correction waits");
        r.host.removeTracks(a, kTracks - 5, kTracks);
        r.pump();
        CHECK_EQ(r.probe.itemCount(), kTracks - 5, "the edit goes at once: every row is read from the host by its index");
        CHECK(!r.session.knobWaiting(), "the answer from before it is dropped, as one still out would be");
        CHECK(r.continuationOut(), "and a correction is out for the list as it is");
        CHECK_TOP(r, 1503, 7, "the top track held through the edit");
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "its answer waits too");
        CHECK_EQ(r.corrections, 0, "no commit while held");
        r.releaseKnob();
        CHECK_EQ(r.corrections, 1, "one at release");
        CHECK(sameAsWholeList(r, a), "the list as it is");
        CHECK_TOP(r, 1503, 7, "held");
    }

    // The edit's flush still queued as the knob is let go: the release flushes first, as an answer's hop does (S19), so
    // the edit lands before the correction from before it, which goes as one still out would.
    g_context = "p: an edit not yet flushed when the knob is let go, with a window's correction waiting";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "the correction waits");
        const int flushes = r.shared.flushes;
        r.host.removeTracks(a, kTracks - 5, kTracks);
        CHECK_EQ(r.shared.flushes, flushes, "the edit's flush is still to come");
        CHECK_EQ(r.probe.itemCount(), kTracks, "and the rows are the list before it");
        r.releaseKnob();
        CHECK_EQ(r.shared.flushes, flushes + 1, "the release flushed first");
        CHECK_EQ(r.edits, 1, "so the edit landed");
        CHECK_EQ(r.probe.itemCount(), kTracks - 5, "and the rows are the list as it is");
        CHECK_EQ(r.corrections, 0, "the correction from before the edit was never committed over it");
        CHECK(!r.session.knobWaiting(), "it went, as one still out would");
        CHECK(r.continuationOut(), "and a correction is out for the list as it is");
        CHECK_TOP(r, 1503, 7, "the top track held through the edit");
        r.pump();
        CHECK_EQ(r.shared.flushes, flushes + 1, "the edit's own hop finds nothing left to flush");
        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "the correction for the list as it is lands");
        CHECK(sameAsWholeList(r, a), "with the whole list's groups");
        CHECK_TOP(r, 1503, 7, "held");
    }

    g_context = "p: an edit while the knob is held, its span off main";
    {
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.knobHeld = true;
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "A long album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        CHECK_EQ(r.probe.itemCount(), kTracks + 1, "the edit is up");
        CHECK(r.spanOut(), "with its span out");
        CHECK_TOP(r, 1504, 7, "the top track moved down with the insert above it, and held");
        r.completeEverything();
        CHECK(r.session.knobWaiting(), "the span's answer waits");
        CHECK(r.spanOut(), "and counts as out");
        r.probe.userScrollToTrack(1550, 4);
        r.releaseKnob();
        CHECK(sameAsWholeList(r, a), "it lands at release");
        CHECK_TOP(r, 1550, 4, "holding where the knob left it");
        CHECK_DRIFT(r, 1, 0, Correction::Window, false,
                    "the span found the groups it had, so no drift: the one marked is the open's correction");
    }

    g_context = "p: an edit's span off main that splits a group, its answer waiting for the knob";
    {
        Rig r;
        std::vector<FakeTrack> tracks = fakeAlbumTracks(kTracks, kGroupSize, "A");
        for (size_t i = 1000; i < 1600; i++) tracks[i].header = "A long album";
        const PlaylistRef a = r.host.createPlaylist("A", tracks);
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        CHECK_EQ(r.session.counts().drifts, 1, "the open's correction marked one");
        r.knobHeld = true;
        std::vector<FakeTrack> one = fakeAlbumTracks(1, 1, "new");
        one[0].header = "Another album";
        r.host.insertTracks(a, 1200, one);
        r.pump();
        CHECK(r.spanOut(), "its span out, longer than main reads");
        r.completeEverything();
        CHECK(r.session.knobWaiting(), "its answer waits");
        r.probe.userScrollToTrack(1550, 4);
        r.releaseKnob();
        CHECK(sameAsWholeList(r, a), "the group split at release");
        CHECK_TOP(r, 1550, 4, "the track at the top at release holds");
        CHECK_DRIFT(r, 2, 0, Correction::Span, true, "its drift, a span's that waited");
    }

    g_context = "p: a tag change while the knob is held";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.knobHeld = true;
        // Splits the group the top track is in, with a header coming in above it.
        r.host.retagUnseen(a, 1500, 1502, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 1500), pathAt(r, a, 1501)});
        r.pump();
        CHECK_EQ(r.detector.pendingFinds(), 1, "the lookup out");
        r.completeEverything();
        CHECK(r.session.knobWaiting(), "its answer waits");
        CHECK_EQ(r.trackFilterHits, 0, "nothing done for it while held");
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "and nothing read");
        CHECK(!sameAsWholeList(r, a), "the old groups are up");
        r.releaseKnob();
        CHECK_EQ(r.trackFilterHits, 1, "at release, the tracks found");
        CHECK_EQ(r.inlineSpans, 1, "and their span read");
        CHECK(sameAsWholeList(r, a), "the groups as they are");
        CHECK_TOP(r, 1503, 7, "the top track held under the new header");
        CHECK_DRIFT(r, 1, 0, Correction::InlineSpan, true, "its drift, an inline span's that waited, marked too");
    }

    // A lookup's answer waits for the knob, so that lookup stays out, and every flush meanwhile joins the set waiting
    // for the next one. That set is merged into where it is, so the merges cost what each flush brings, where each used
    // to copy the whole set again, quadratic in the flushes (FX5).
    g_context = "p: tag changes streaming in while a lookup's answer waits for the knob";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.openSettled(a);
        r.resetCounts();
        r.knobHeld = true;
        r.host.tracksChanged({pathAt(r, a, 10)});
        r.pump();
        r.detector.completeFinds();
        CHECK(r.session.knobWaiting(), "the first lookup's answer waits");
        r.host.mergeWalks = 0;
        const size_t flushes = 200;
        for (size_t i = 0; i < flushes; i++) {
            r.host.tracksChanged({pathAt(r, a, 100 + 5 * i)});
            r.pump();
        }
        CHECK_EQ(r.finds, 1, "no other lookup while that one's out");
        CHECK(r.host.mergeWalks <= 2 * flushes, "the merges went through what each flush brought, once");
        r.releaseKnob();
        CHECK_EQ(r.detector.pendingFinds(), 1, "at release the waiting set goes out, in one lookup");
        r.detector.completeFinds();
        CHECK_EQ(r.lastFound.size(), flushes, "which finds every flush's track");
        r.completeEverything();
        CHECK(sameAsWholeList(r, a), "the whole list's");
        CHECK_TOP(r, 1503, 7, "held");
    }

    g_context = "p: a tag change in a window while the knob is held, and its correction";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.host.retagUnseen(a, 1490, 1492, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 1490)});
        r.pump();
        r.detector.completeFinds();
        r.detector.completeAll();
        CHECK_EQ(r.knobWaits, 2, "the lookup's answer waits, and then the correction's");
        CHECK_EQ(r.corrections, 0, "no commit while held");
        const int opens = r.opens;
        r.releaseKnob();
        CHECK_EQ(r.opens, opens + 1, "at release the lookup reaches the window, which is read again");
        CHECK(!r.session.knobWaiting(), "and that drops the correction from before the change");
        CHECK_EQ(r.corrections, 0, "so it never lands");
        CHECK_TOP(r, 1503, 7, "the window read again at the top track");
        r.detector.completeAll();
        CHECK_EQ(r.corrections, 1, "the new correction lands with the knob free");
        CHECK(sameAsWholeList(r, a), "with the tags as they are");
        CHECK_TOP(r, 1503, 7, "held");
    }

    g_context = "p: a switch while the knob is held";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.probe.userScrollToTrack(1800, 3);
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "A's correction waits");
        r.host.activate(b);
        r.pump();
        CHECK(isCurrent(r, b), "a switch goes at once");
        CHECK_ANCHOR(landedFor(r, a), 1800, 3, "A's position stored from the live viewport");
        CHECK(!r.session.knobWaiting(), "A's answer dropped with the switch, as one still out is");
        CHECK_EQ(r.corrections, 0, "never committed");
        CHECK_EQ(r.layouts.count(a), 0, "nor written");
        CHECK(r.continuationOut(), "B's correction is out");
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "and waits");
        r.releaseKnob();
        CHECK_EQ(r.corrections, 1, "one commit at release, B's");
        CHECK(sameAsWholeList(r, b), "B's groups");
    }

    g_context = "p: a settings change while the knob is held";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.detector.completeAll();
        r.changeSettings(kLayout, [&] {
            DisplayPolicy policy = r.probe.policy();
            policy.rowHeight = 30;
            r.probe.setPolicy(policy);
        });
        CHECK_TOP(r, 1503, 7, "the user's change goes at once, the anchor held");
        CHECK(r.session.knobWaiting(), "and the correction still waits");
        r.releaseKnob();
        CHECK_EQ(r.corrections, 1, "it lands at release, through the new rows");
        CHECK_TOP(r, 1503, 7, "held");
        CHECK(sameAsWholeList(r, a), "the whole list's groups");
    }

    g_context = "p: quit while the knob is held";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.store.landed[a] = {1503, 7};
        r.host.activate(a);
        r.pump();
        r.knobHeld = true;
        r.probe.userScrollToTrack(1800, 3);
        r.detector.completeAll();
        CHECK(r.session.knobWaiting(), "the correction waits");
        r.quit();
        CHECK_ANCHOR(landedFor(r, a), 1800, 3, "the live viewport is stored, as at a quit with the answer still out");
        CHECK(!r.session.knobWaiting(), "what waited goes");
        CHECK_EQ(r.layouts.count(a), 0, "nothing put");
        r.releaseKnob();
        CHECK_EQ(r.corrections, 0, "a live scroll ending after the quit does nothing");
    }

    g_context = "p: quit while the knob is held, with a lookup's answer waiting";
    {
        Rig r;
        const PlaylistRef a = r.add("A");
        r.openSettled(a);
        r.resetCounts();
        r.knobHeld = true;
        r.host.retagUnseen(a, 500, 501, "tagged since");
        r.host.tracksChanged({pathAt(r, a, 500)});
        r.pump();
        r.completeEverything();
        CHECK(r.session.knobWaiting(), "the lookup's answer waits");
        r.quit();
        CHECK(!r.session.knobWaiting(), "it goes at quit");
        r.releaseKnob();
        CHECK_EQ(r.trackFilterHits, 0, "and is never taken");
        CHECK_EQ(r.inlineSpans + r.asyncSpans, 0, "so nothing is read");
    }
}

// P5: a random viewport over a window, then the correction. The track at the top keeps its screen y to 0.001 pt
// unless the document clamps it: the correction's real groups are shorter or taller than the estimated ones above.
// Now and then the knob is held as the correction comes and moved before it's let go (S23): then what holds is the top
// track at the release.
void propertyP5() {
    size_t held = 0;
    size_t clamped = 0;
    size_t knobbed = 0;
    for (uint32_t seed = 1; seed <= 80; seed++) {
        g_context = "P5, seed " + std::to_string(seed);
        std::mt19937 random(seed);
        const auto below = [&](size_t limit) { return limit == 0 ? 0 : (size_t)(random() % limit); };
        Rig r;
        // Groups of 1 to 24 tracks, some with discs.
        const size_t count = 400 + below(2600);
        std::vector<FakeTrack> tracks = fakeAlbumTracks(count, 1, "P");
        size_t group = 0;
        for (size_t i = 0; i < count;) {
            const size_t length = 1 + below(24);
            for (size_t j = i; j < std::min(count, i + length); j++) {
                tracks[j].header = "P album " + std::to_string(group);
                tracks[j].subgroup = (j - i) < length / 2 ? "1" : "2";
            }
            i += length;
            group++;
        }
        if (seed % 2 == 0) r.detector.spec.subgroupPattern = "%discnumber%";
        const PlaylistRef a = r.host.createPlaylist("P", tracks);
        r.probe.resizeViewport(120 + (double)below(900));
        r.staleAverage = seed % 3 == 0 ? std::optional<double>(1 + (double)below(40)) : std::nullopt;
        r.store.landed[a] = {below(count), (double)below(60) - 30};
        r.host.activate(a);
        r.pump();
        if (!r.continuationOut()) continue;  // the window was the whole list
        // Anywhere: in the window, in what's estimated, or at either end.
        switch (below(4)) {
            case 0: break;
            case 1: r.probe.scrollTo((double)below((size_t)std::max(1.0, r.probe.y() * 2 + 1))); break;
            case 2: r.probe.userScrollToTrack(below(count), (double)below(40) - 20); break;
            default: r.probe.scrollTo(below(2) == 0 ? 0 : 1e9); break;
        }
        // Now and then tags changed under the window with no event, which only the correction reads, so it differs
        // from the window inside it too.
        if (below(3) == 0) {
            const size_t at = below(count);
            r.host.retagUnseen(a, at, std::min(count, at + 1 + below(30)), "retagged");
        }
        const bool knob = below(4) == 0;
        if (knob) {
            r.knobHeld = true;
            r.detector.completeAll();
            CHECK(r.session.knobWaiting(), "the correction waits for the knob");
            r.probe.userScrollToTrack(below(count), (double)below(40) - 20);
            knobbed++;
        }
        const std::optional<ScrollAnchor> before = r.probe.capture();
        if (!before) continue;
        if (knob) {
            r.releaseKnob();
        } else {
            r.detector.completeAll();
        }
        const double moved = r.probe.screenOffset(before->index) + before->offset;
        // What the probe marks for it (D21), as the session worked it out at the correction, against how far the track
        // moved: it's the drift the session's own capture and offsetOf gave, so a capture taken after the re-anchor, or
        // an offset read off the wrong row, would show here.
        CHECK_DRIFT(r, 1, (int32_t)std::lround(moved * 100), Correction::Window, knob, "the correction's drift mark");
        if (fabs(moved) <= 0.001) {
            held++;
            CHECK_EQ(r.session.counts().lastDrift, 0, "its drift mark is 0");
        } else {
            clamped++;
            CHECK(r.probe.atDocumentEnd() || r.probe.y() == 0, "the anchor moved only where the document clamps it");
        }
        CHECK(sameAsWholeList(r, a), "with the whole list's groups up");
    }
    g_context = "P5: that it tried what it's for";
    CHECK(held > 40, "most rounds held to the pixel");
    CHECK(clamped < held, "fewer clamped");
    CHECK(knobbed > 5, "some with the knob held");
}

}  // namespace

// Phase 7's binding seam (p7-design 3.1, W3): a panel with a FakeTarget on B while the host's active playlist is A. The
// tables without one are every table above, which pass as they did.
void tableBound() {
    g_context = "bound: a switch doesn't reopen";
    {
        FakeTarget target;
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        target.ref = b;
        r.session.setTarget(&target);
        CHECK(!r.session.followsActive() && active.session.followsActive(), "the target makes the panel a bound one");
        r.host.activate(a);
        r.settle();
        active.settle();
        CHECK(isCurrent(r, b), "B on screen, A active");
        CHECK(isCurrent(active, a), "beside a panel on A");
        CHECK(r.session.target() == std::optional<PlaylistRef>(b), "target() is the target's");
        CHECK(active.session.target() == std::optional<PlaylistRef>(a), "and the active one with none");
        CHECK_EQ(r.probe.itemCount(), kTracks, "B's rows");
        r.probe.userScrollToTrack(1000, 3);
        r.resetCounts();
        active.resetCounts();

        r.host.activate(c);
        r.settle();
        active.settle();
        CHECK_EQ(r.opens, 0, "no open in the bound panel");
        CHECK(isCurrent(r, b), "still B");
        CHECK_TOP(r, 1000, 3, "where it was");
        CHECK_EQ(r.activeOpens, 0, "no activeOpened in a bound panel");
        CHECK_EQ(active.opens, 1, "the other panel switched");
        CHECK(isCurrent(active, c), "to C");
        CHECK_EQ(active.activeOpens, 1, "with activeOpened");
        CHECK(active.lastLeft == std::optional<PlaylistRef>(a), "naming the playlist it left");

        r.host.activate(std::nullopt);
        r.settle();
        CHECK_EQ(r.opens, 0, "nothing active: still no open");
        CHECK(isCurrent(r, b), "still B");
    }

    g_context = "bound: B's deltas apply";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        r.probe.userScrollToTrack(1000, 3);
        r.resetCounts();

        r.host.insertTracks(b, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.settle();
        CHECK(r.lastFlush && r.lastFlush->boundNotes == 1 && r.lastFlush->insertions == 0, "one bound note");
        CHECK(r.lastFlush && r.lastFlush->deltas.size() == 1 && r.lastFlush->deltas[0].bound &&
                  r.lastFlush->deltas[0].ref == b,
              "flagged, for B");
        CHECK_EQ(r.edits, 1, "applied as an edit");
        CHECK_EQ(r.opens, 0, "not an open");
        CHECK_EQ(r.probe.itemCount(), kTracks + kGroupSize, "with the new tracks");
        CHECK_TOP(r, 1000 + kGroupSize, 3, "the track on top stays still as tracks come above it");
        CHECK(sameAsWholeList(r, b), "B's groups");

        r.resetCounts();
        r.host.removeTracks(b, 0, kGroupSize);
        r.settle();
        CHECK_EQ(r.edits, 1, "a removal too");
        CHECK_EQ(r.opens, 0, "with no open");
        CHECK_EQ(r.probe.itemCount(), kTracks, "back to B's count");
        CHECK_TOP(r, 1000, 3, "the same track on top");
    }

    // Cmd+Z in B is a clear, then the undo point's tracks added at 0 (M4), which no edit builds on: B opens again, and
    // the panel reads B's selection, the point's, where that open lands, never in editFinished. Whether the host fires a
    // selection event for it isn't measured (the fake fires none), so a bound panel whose view is first responder tells
    // its holder from landed() too (SimPlaylistPanelSide, D209).
    g_context = "bound: an undo in B opens it again and lands, with no editFinished";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        r.host.undoBackup(b);
        r.host.insertTracks(b, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.settle();
        r.resetCounts();

        CHECK(r.host.undoRestore(b), "the undo point there");
        r.settle();
        CHECK_EQ(r.opens, 1, "B opened again");
        CHECK(isCurrent(r, b), "still B, A active");
        CHECK_EQ(r.landings, 1, "and the open landed");
        CHECK_STR(logOf(r.shared, {"open", "edit"}), "open", "with no editFinished");
        CHECK_EQ(r.probe.itemCount(), kTracks, "B's tracks as they were");
    }

    g_context = "bound: an A-only flush is ignored";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        r.probe.userScrollToTrack(1000, 3);
        r.resetCounts();

        r.host.insertTracks(a, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.host.removeTracks(a, 100, 110);
        r.settle();
        CHECK(r.lastFlush && r.lastFlush->insertions == 1 && r.lastFlush->removals == 1 && r.lastFlush->boundNotes == 0,
              "the bound panel was handed A's flush");
        CHECK_EQ(r.opens, 0, "and opened nothing for it");
        CHECK_EQ(r.edits, 0, "nor edited anything");
        CHECK(isCurrent(r, b), "still B");
        CHECK_EQ(r.probe.itemCount(), kTracks, "B's count");
        CHECK_TOP(r, 1000, 3, "where it was");
        CHECK_EQ(r.snapshots, 0, "and read nothing of B");
    }

    g_context = "bound: a bound-only flush doesn't reopen a null-target session";
    {
        FakeTarget target;
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        active.settle();
        r.resetCounts();
        active.resetCounts();

        r.host.insertTracks(b, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.settle();
        active.settle();
        CHECK(active.lastFlush && active.lastFlush->boundNotes == 1, "the panel on A was handed B's bound delta");
        CHECK_EQ(active.opens, 0, "and didn't open A again for it");
        CHECK_EQ(active.edits, 0, "nor edit A");
        CHECK(isCurrent(active, a), "still A");
        CHECK_EQ(r.edits, 1, "the bound panel applied it");

        // The same delta unflagged names another list, which the flush-first rule should have kept from happening: the
        // panel on A opens again, as before the seam. Flagged, it doesn't.
        const auto deltaFor = [&](bool bound) {
            PlaylistChangeFlush flush([] {});
            flush.noteInserted(b, 0, 1, kTracks + kGroupSize, bound);
            return flush.take();
        };
        active.resetCounts();
        active.session.applyChanges(*deltaFor(true), nullptr);
        CHECK_EQ(active.opens, 0, "flagged: no open");
        active.session.applyChanges(*deltaFor(false), nullptr);
        CHECK_EQ(active.opens, 1, "unflagged: the refresh it always was");
    }

    // FX5's gap beside a bound panel: the host away from A and back in one turn, an edit to A in between that nobody
    // noted, and an edit to B that the bound callback did. That flush comes ahead of the switch handler and has nothing
    // of A's, so the panel on A hasn't heard every change to it: the mark stays for the switch handler, as with no flush.
    g_context = "bound: a bound-only flush ahead of the switch handler leaves an edit nobody heard to the panel on A";
    {
        FakeTarget target;
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        active.settle();
        active.probe.userScrollToTrack(1503, 7);
        r.resetCounts();
        active.resetCounts();

        r.host.activate(c);
        r.host.replaceTracks(a, 12, fakeAlbumTracks(1, 1, "unheard"));
        r.host.insertTracks(b, 0, fakeAlbumTracks(1, 1, "watched"));
        r.host.activate(a);
        r.pump();
        CHECK_EQ(r.shared.flushes, 1, "B's flush went first");
        CHECK(active.lastFlush && active.lastFlush->boundNotes == 1 && !active.lastFlush->touchesActivePlaylist(),
              "with B's bound note only");
        CHECK_EQ(r.edits, 1, "the bound panel applied it");
        CHECK(isCurrent(active, a), "the panel on A never left it");
        CHECK_EQ(active.opens, 1, "and the switch handler still opened A again");
        CHECK(active.validationOut(), "validated");
        CHECK_TOP(active, 1503, 7, "the viewport where it was");
        r.completeEverything();
        active.completeEverything();
        CHECK(sameAsWholeList(active, a), "A's groups");
        CHECK(sameAsWholeList(r, b), "B's groups");
    }

    g_context = "bound: B going active keeps applying notes";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        r.probe.userScrollToTrack(1000, 3);
        r.resetCounts();

        r.host.activate(b);
        r.settle();
        CHECK_EQ(r.opens, 0, "B made active: no open, it's on screen already");
        CHECK_EQ(r.activeOpens, 0, "nor activeOpened");
        CHECK_TOP(r, 1000, 3, "where it was");

        r.host.insertTracks(b, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.settle();
        CHECK(r.lastFlush && r.lastFlush->insertions == 1 && r.lastFlush->boundNotes == 0,
              "the panels' own callback's note now, unflagged");
        CHECK_EQ(r.edits, 1, "applied as an edit");
        CHECK_EQ(r.opens, 0, "with no open");
        CHECK_EQ(r.probe.itemCount(), kTracks + kGroupSize, "the tracks in");

        // In one turn: an edit while B is active, A made active, an edit while it isn't. One flush, two deltas for B.
        r.resetCounts();
        r.host.insertTracks(b, 0, fakeAlbumTracks(1, 1, "one"));
        r.host.activate(a);
        r.host.insertTracks(b, 0, fakeAlbumTracks(1, 1, "two"));
        r.settle();
        CHECK(r.lastFlush && r.lastFlush->deltas.size() == 2 && !r.lastFlush->deltas[0].bound &&
                  r.lastFlush->deltas[1].bound,
              "the active one's delta, then the bound one's");
        CHECK_EQ(r.edits, 1, "both applied as one edit");
        CHECK_EQ(r.opens, 0, "with no open, and none for the switch");
        CHECK_EQ(r.probe.itemCount(), kTracks + kGroupSize + 2, "both tracks in");
        CHECK(sameAsWholeList(r, b), "B's groups");
    }

    g_context = "bound: the target going to nullopt gives an empty layout";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        r.resetCounts();

        // A guid target whose playlist is gone names none.
        r.host.removePlaylist(b);
        target.ref = std::nullopt;
        r.settle();
        CHECK_EQ(r.opens, 1, "one open");
        CHECK(!r.session.current().has_value(), "to nothing");
        CHECK_EQ(r.probe.itemCount(), 0, "flat and empty");
        CHECK(r.session.established(), "established");
        CHECK_EQ(r.detector.pendingJobs(), 0, "no detection");
        CHECK_EQ(r.activeOpens, 0, "no activeOpened");
    }

    // W5's GuidTarget (Integration/PanelTargets.h), what a jl_bind=guid panel is given: the playlist while the host has
    // it, and an empty list once it's removed, with nothing reopened by the flushes after (K9).
    g_context = "bound: a GuidTarget, its playlist removed";
    {
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        GuidTarget target(r.host, b);
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        active.settle();
        CHECK(isCurrent(r, b), "B on screen, A active");
        CHECK(r.session.target() == std::optional<PlaylistRef>(b), "the target names B while it's there");
        CHECK_EQ(r.probe.itemCount(), kTracks, "B's rows");
        r.resetCounts();

        r.host.removePlaylist(b);
        r.settle();
        active.settle();
        CHECK(!r.session.target().has_value(), "B removed: the target names none");
        CHECK_EQ(r.opens, 1, "one open");
        CHECK(!r.session.current().has_value(), "to nothing");
        CHECK_EQ(r.probe.itemCount(), 0, "an empty list");
        CHECK_EQ(r.activeOpens, 0, "no activeOpened");
        CHECK(isCurrent(active, a), "beside it the panel on A as it was");

        r.resetCounts();
        r.host.insertTracks(a, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.settle();
        active.settle();
        CHECK_EQ(r.opens, 0, "an edit of the active playlist opens nothing in it (K9)");
        CHECK_EQ(r.probe.itemCount(), 0, "still empty");
    }

    g_context = "bound: a target that names none, nothing on screen: a flush opens nothing (K9)";
    {
        FakeTarget target;
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef c = r.add("C");
        r.session.setTarget(&target);
        r.host.activate(a);
        r.settle();
        active.settle();
        CHECK(!r.session.current().has_value(), "nothing on screen");
        r.resetCounts();
        active.resetCounts();

        r.host.insertTracks(a, 0, fakeAlbumTracks(kGroupSize, kGroupSize, "new"));
        r.host.tracksChanged({pathAt(r, a, 7)});
        r.host.activate(c);
        r.host.insertTracks(c, 0, fakeAlbumTracks(1, 1, "one"));
        r.settle();
        active.settle();
        CHECK(r.shared.flushes > 0, "flushes came");
        CHECK_EQ(r.opens, 0, "and the panel opened nothing for any of them");
        CHECK_EQ(r.probe.itemCount(), 0, "still empty");
        CHECK_EQ(active.opens, 1, "beside it the panel on A followed the switch");

        // With nothing active, the panel that follows it opens on a flush as it always has; the bound one doesn't.
        r.host.activate(std::nullopt);
        r.settle();
        active.settle();
        r.resetCounts();
        active.resetCounts();
        r.host.tracksChanged({pathAt(r, a, 7)});
        r.settle();
        active.settle();
        CHECK_EQ(active.opens, 1, "nothing active: the panel that follows it opens, as before the seam");
        CHECK_EQ(r.opens, 0, "the bound one doesn't");
    }

    g_context = "bound: no drag-switch";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        r.store.landed[c] = {300, 5};
        target.ref = b;
        r.session.setTarget(&target);
        r.host.activate(a);
        r.settle();
        r.probe.userScrollToTrack(100, 2);
        r.resetCounts();

        // A drag hovering a tab activates it: nothing for a bound panel.
        r.dragging = true;
        r.probe.userScrollToTrack(1503, 7);  // autoscroll
        r.host.activate(c);
        r.pump();
        CHECK_EQ(r.opens, 0, "the hover's switch is the active playlist's");
        CHECK(isCurrent(r, b), "still B");
        CHECK_TOP(r, 1503, 7, "the viewport as the drag left it");

        // The target itself moving during a drag is a switch of the panel's own, not a hover: the outgoing viewport is
        // kept, as for any switch outside a drag.
        const int savesOfBBefore = r.store.savesFor(b);
        target.ref = c;
        r.host.createPlaylist("D", {});
        r.pump();
        CHECK(isCurrent(r, c), "the panel follows its target");
        CHECK_ANCHOR(r.session.anchorFor(b), 1503, 7, "B's viewport kept as its position");
        CHECK_EQ(r.store.savesFor(b), savesOfBBefore + 1, "and stored");
        CHECK_TOP(r, 300, 5, "C opens where it was");
        r.dragging = false;
    }
}

// W4's routing (p7-design 3.2, D207): a watched playlist's selection and focus changes while another is active come
// from the bound callback, marked bound, and only the bound panel showing it takes them; the panels' own callback's go
// to the panels on the active playlist, as always, and to a bound panel only in its own playlist.
void tableBoundRouting() {
    g_context = "bound routing: B's selection and focus reach only the bound panel on B";
    {
        FakeTarget target;
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        active.settle();
        r.resetCounts();
        active.resetCounts();

        r.host.setSelection(b, {{0, 5}});
        r.host.setFocusItem(b, 3);
        r.settle();
        CHECK_EQ(r.rowsSeen.size(), 2, "the bound panel took both");
        CHECK(active.rowsSeen.empty(), "the panel on A neither");

        r.resetCounts();
        active.resetCounts();
        r.host.setSelection(a, {{0, 2}});
        r.host.setFocusItem(a, 1);
        r.settle();
        CHECK_EQ(active.rowsSeen.size(), 2, "A's: the panel on A took both");
        CHECK(r.rowsSeen.empty(), "the bound panel neither");

        // Another component's write in a playlist nobody watches or shows: nothing is heard.
        const PlaylistRef c = r.add("C");
        r.settle();
        r.resetCounts();
        active.resetCounts();
        r.host.setSelection(c, {{0, 1}});
        r.settle();
        CHECK(r.rowsSeen.empty() && active.rowsSeen.empty(), "C's isn't heard");
    }

    g_context = "bound routing: B made active, the panels' own callback's reach both panels on B";
    {
        FakeTarget target;
        Rig r;
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        active.settle();
        r.host.activate(b);
        r.settle();
        active.settle();
        CHECK(isCurrent(active, b) && isCurrent(r, b), "both on B");
        r.resetCounts();
        active.resetCounts();

        r.host.setSelection(b, {{2, 4}});
        r.host.setFocusItem(b, 2);
        r.settle();
        CHECK_EQ(active.rowsSeen.size(), 2, "the panel on the active playlist took both");
        CHECK_EQ(r.rowsSeen.size(), 2, "and so did the bound one, its own playlist's");

        // A made active again: A's go to the panel following it, B's to the bound one, each once.
        r.host.activate(a);
        r.settle();
        active.settle();
        r.resetCounts();
        active.resetCounts();
        r.host.setFocusItem(a, 5);
        r.host.setFocusItem(b, 6);
        r.settle();
        CHECK_EQ(active.rowsSeen.size(), 1, "A's focus, once");
        CHECK_EQ(r.rowsSeen.size(), 1, "B's focus, once");
    }

    // The exit's layout: two bound panels on two playlists, neither active. Every bound change goes to every panel, so
    // only the playlist comparison in takesChangeIn keeps one playlist's from the panel on the other.
    g_context = "bound routing: two bound panels, B's and C's each reach only their own";
    {
        FakeTarget onB;
        FakeTarget onC;
        Rig r;
        Rig other(r.shared);
        Rig active(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        const PlaylistRef c = r.add("C");
        onB.ref = b;
        onC.ref = c;
        r.session.setTarget(&onB);
        other.session.setTarget(&onC);
        r.host.watched = {b, c};
        r.host.activate(a);
        r.settle();
        other.settle();
        active.settle();
        CHECK(isCurrent(r, b) && isCurrent(other, c) && isCurrent(active, a), "B, C and A on screen, A active");
        r.resetCounts();
        other.resetCounts();
        active.resetCounts();

        r.host.setSelection(b, {{0, 5}});
        r.host.setFocusItem(b, 3);
        r.settle();
        CHECK_EQ(r.rowsSeen.size(), 2, "B's: the panel on B took both");
        CHECK(other.rowsSeen.empty(), "the panel on C neither");
        CHECK(active.rowsSeen.empty(), "nor the panel on A");

        r.resetCounts();
        other.resetCounts();
        active.resetCounts();
        r.host.setSelection(c, {{2, 6}});
        r.host.setFocusItem(c, 4);
        r.settle();
        CHECK_EQ(other.rowsSeen.size(), 2, "C's: the panel on C took both");
        CHECK(r.rowsSeen.empty(), "the panel on B neither");
        CHECK(active.rowsSeen.empty(), "nor the panel on A");

        // One turn, each playlist's focus: each once, in its own panel.
        r.resetCounts();
        other.resetCounts();
        active.resetCounts();
        r.host.setFocusItem(c, 7);
        r.host.setFocusItem(b, 8);
        r.host.setFocusItem(a, 9);
        r.settle();
        CHECK_EQ(r.rowsSeen.size(), 1, "one turn: B's once");
        CHECK_EQ(other.rowsSeen.size(), 1, "C's once");
        CHECK_EQ(active.rowsSeen.size(), 1, "A's once");

        // C made active: its changes come from the panels' own callback now, B's still from the bound one.
        r.host.activate(c);
        r.settle();
        other.settle();
        active.settle();
        CHECK(isCurrent(active, c) && isCurrent(other, c) && isCurrent(r, b), "C active, the panel on B still on B");
        r.resetCounts();
        other.resetCounts();
        active.resetCounts();
        r.host.setFocusItem(b, 10);
        r.host.setFocusItem(c, 11);
        r.settle();
        CHECK_EQ(r.rowsSeen.size(), 1, "C active: B's focus, once, in the panel on B");
        CHECK_EQ(other.rowsSeen.size(), 1, "C's in the bound panel on C");
        CHECK_EQ(active.rowsSeen.size(), 1, "and in the panel following it");
    }

    g_context = "bound routing: nothing watched, the panels' own callback's as before";
    {
        Rig r;
        Rig other(r.shared);
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        r.openSettled(a);
        other.settle();
        r.resetCounts();
        other.resetCounts();
        r.host.setSelection(a, {{0, 3}});
        r.host.setFocusItem(a, 2);
        r.host.setSelection(b, {{0, 3}});
        r.settle();
        other.settle();
        CHECK_EQ(r.rowsSeen.size(), 2, "every panel on the active playlist takes its changes");
        CHECK_EQ(other.rowsSeen.size(), 2, "the other one too");
        CHECK(r.session.takesChangeIn(std::nullopt, false), "with no ref, as the fan-out passes none, nothing watched");
        CHECK(!r.session.takesChangeIn(a, true), "and never a bound one");
    }

    g_context = "bound routing: flush first, a bound change queued before a bound edit in its turn";
    for (const FakeEvent event : {FakeEvent::SelectionChanged, FakeEvent::FocusChanged}) {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.settle();
        r.resetCounts();

        r.host.hostEventIn(b, event);
        r.host.insertTracks(b, kTracks, fakeAlbumTracks(5, kGroupSize, "new"));
        r.pump();
        CHECK_EQ(r.rowsSeen.size(), 1, "handled once");
        CHECK_EQ(r.rowsSeen.empty() ? 0 : r.rowsSeen[0], kTracks + 5, "on the rows after the edit");
        CHECK_STR(logOf(r.shared, {"flush", "open", "edit", fakeEventName(event)}),
                  std::string("flush edit ") + fakeEventName(event), "its flush first");
        CHECK_EQ(r.edits, 1, "and the hop after it had nothing left");
        r.completeEverything();
    }

    g_context = "bound routing: a removal that takes B's focus";
    {
        FakeTarget target;
        Rig r;
        const PlaylistRef a = r.add("A");
        const PlaylistRef b = r.add("B");
        target.ref = b;
        r.session.setTarget(&target);
        r.host.watched = {b};
        r.host.activate(a);
        r.host.setFocus(b, 4);
        r.settle();
        r.resetCounts();

        r.host.removeTracks(b, 3, 6);
        r.pump();
        CHECK(r.lastFlush && r.lastFlush->boundRemovals == 1 && r.lastFlush->removals == 0, "a bound removal");
        CHECK_EQ(r.rowsSeen.size(), 1, "the focus change taken");
        CHECK_EQ(r.rowsSeen.empty() ? 0 : r.rowsSeen[0], kTracks - 3, "on the rows after the removal");
        r.completeEverything();
    }
}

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
        tableL();
        tableM();
        tableN();
        tableMiss();
        tableQ();
        tableR();
        tableV();
        tableLanded();
        tableO();
        tableS();
        tableT();
        tableU();
        tableW();
        tableP();
        propertyP5();
        tableFlushFirst();
        tableInFlight();
        tableX();
        tableWindowEdits();
        tableFullEdits();
        tableOwnReorder();
        tableSortMark();
        tableBudgets();
        tableFailures();
        tablePatchedLists();
        tableWiredProperties();
        tableClean();
        tableBound();
        tableBoundRouting();
        tableShowingSwitch();
        testClassifyOpen();
        testLandingPrecedence();
        testCenterLifetime();
        testLandingRules();
        testPersisting();
        testAnchorDrift();
        g_context = "every table";
        CHECK_EQ(g_fakePatchMismatches, 0, "every patched list was the playlist it was made for (E1)");
    }
    TEST_MAIN_END();
}
