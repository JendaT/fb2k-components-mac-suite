//
//  PanelCommands.cpp
//  foo_simplaylist_mac
//
//  See PanelCommands.h.
//

#include "PanelCommands.h"

#include "DragSourceCheck.h"
#include "OpenPathMarks.h"
#include "ReorderPlanner.h"

#include <algorithm>
#include <numeric>

JL_COMPONENT_BEGIN(simplaylist)

// An index set's indices below itemCount, as runs: from its ranges, O(ranges). Indices past the end are left out.
static std::vector<IndexRange> runsWithin(const IndexSet &indices, size_t itemCount) {
    std::vector<IndexRange> runs;
    for (const IndexSet::Range &range : indices.ranges()) {
        if ((size_t)range.begin >= itemCount) break;
        runs.push_back({(size_t)range.begin, std::min((size_t)range.end, itemCount)});
    }
    return runs;
}

// Every index of these runs, in order.
static std::vector<size_t> positionsOf(const std::vector<IndexRange> &runs) {
    std::vector<size_t> positions;
    for (const IndexRange &run : runs) {
        for (size_t i = run.begin; i < run.end; i++) positions.push_back(i);
    }
    return positions;
}

// Ascending indices, one a track, as runs.
static std::vector<IndexRange> runsOfSorted(const std::vector<size_t> &indices) {
    std::vector<IndexRange> runs;
    for (size_t index : indices) {
        if (!runs.empty() && runs.back().end == index) {
            runs.back().end = index + 1;
        } else {
            runs.push_back({index, index + 1});
        }
    }
    return runs;
}

// A drop's index as the host takes it: before the track there, or at the end (nullopt) when it's negative.
static InsertionPoint insertionPoint(int64_t insertionIndex) {
    return insertionIndex >= 0 ? InsertionPoint((size_t)insertionIndex) : std::nullopt;
}

// True if the playlist holds tracks's k-th track at positions[k], for every k, by identity (allStillInPlace,
// DragSourceCheck.h). One read of every place, which is null when the playlist is gone or a place is past its end.
static bool tracksInPlace(PlaylistEditHost &host, const PlaylistRef &ref, const std::vector<size_t> &positions,
                          const TrackList &tracks) {
    if (positions.size() != tracks.count()) return false;
    const TrackListPtr now = host.tracksAt(ref, positions);
    if (!now) return false;
    return allStillInPlace(positions, host.itemCount(ref),
                           [&](size_t k, size_t) { return now->identity(k) == tracks.identity(k); });
}

// The focus index a panel last pushed to the host in each playlist, and the panel's commands that pushed it, for
// telling the echo apart in focusEchoIn (D208). Set at the push, cleared by the first focus change there that differs.
// One value a playlist and no count of pending echoes: a count stays pending when a push fires no callback, and then
// swallows the next external change. The pusher by a number no other commands are ever given, so a closed panel can't
// match a new panel allocated at the same address. Made once and never destroyed, so nothing at exit tears it down
// under a late call. Main thread only.
static FocusEchoPushes &focusPushes() {
    static FocusEchoPushes *pushes = new FocusEchoPushes();
    return *pushes;
}

// The last number given to commands as their pusher. Main thread only, as commands are made there.
static FocusPusher g_lastFocusPusher = kNoFocusPusher;

bool PressedPlaylistTrack::same(const PressedTrack &other) const {
    const auto &pressed = static_cast<const PressedPlaylistTrack &>(other);
    return pressed.ref == ref && pressed.track->identity(0) == track->identity(0);
}

size_t PressedPlaylistTrack::hash() const {
    return PlaylistRefHash()(ref) ^ (size_t)track->identity(0);
}

PanelCommands::PanelCommands(Setup setup)
    : m_setup(std::move(setup)), m_host(*m_setup.host), m_pusher(++g_lastFocusPusher) {}

PanelCommands::~PanelCommands() {
    // Its answer then finds these commands gone and does nothing.
    if (m_sortJob) m_sortJob->cancel();
}

// The panel's playlist: the target's, or with none the active one, as every read here was before the seam (D205).
std::optional<PlaylistRef> PanelCommands::panelPlaylist() const {
    return m_setup.target ? m_setup.target() : m_host.activePlaylist();
}

std::optional<PlaylistRef> PanelCommands::gatedPlaylist() const {
    const std::optional<PlaylistRef> current = m_setup.playlist();
    if (!current || panelPlaylist() != current) return std::nullopt;
    return current;
}

bool PanelCommands::allows(const PlaylistRef &ref, LockFilter filter) const {
    return lockAllows(m_host.lockMask(ref), filter);
}

void PanelCommands::logLine(const std::string &line) const {
    if (m_setup.log) m_setup.log(line);
}

// ---- The selection push

void PanelCommands::pushSelection(const IndexSet &indices, std::function<int64_t()> focusAfterHop) {
    // The indices belong to the playlist on screen, which can trail the active
    // one; pushing them into a different playlist would select arbitrary rows
    // there.
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;

    const size_t itemCount = m_host.itemCount(*gated);
    if (itemCount == 0) return;

    // Deferred one turn of main, where the host has to be called.
    m_setup.hop([weak = weak_from_this(), selectedIn = *gated, itemCount, indices, focus = std::move(focusAfterHop)] {
        // Re-validate after the hop: a switch or an add/remove in between means
        // the captured indices no longer name the same tracks. A tab moving doesn't
        // change that, so the playlist is looked up again by ref.
        const std::shared_ptr<PanelCommands> self = weak.lock();
        if (!self) return;
        PlaylistEditHost &host = self->m_host;
        if (self->gatedPlaylist() != selectedIn || host.itemCount(selectedIn) != itemCount) return;

        // Push focus with the selection, or the next rebuild reads the host's
        // old focus back over the view's. Read after the hop, not before it:
        // Cmd+click sets focus only after notifying.
        const int64_t focusIndex = focus();
        if (focusIndex >= 0 && (size_t)focusIndex < itemCount && host.focusItem(selectedIn) != (size_t)focusIndex) {
            focusPushes().pushed(selectedIn, focusIndex, self->m_pusher);
            host.setFocusItem(selectedIn, (size_t)focusIndex);
        }

        // Indices past the end are left out.
        host.setSelection(selectedIn, runsWithin(indices, itemCount));
    });
}

// ---- The focus echo

FocusEchoAction PanelCommands::focusEchoIn(const std::optional<PlaylistRef> &ref, int64_t to) const {
    // From outside: panels later in this fan-out then see nothing pushed there, which they treat the same way.
    if (!ref) return focusEchoAction(kNoPushedFocus, false, to);
    return focusPushes().actionFor(*ref, m_pusher, to);
}

FocusEchoAction PanelCommands::focusEcho(int64_t to) const {
    return focusEchoIn(m_setup.playlist(), to);
}

void PanelCommands::forgetPushedFocusIn(const std::optional<PlaylistRef> &ref) {
    if (ref) focusPushes().forget(*ref);
}

void PanelCommands::forgetPushedFocus() {
    focusPushes().forgetAll();
}

// ---- The press

// The track at that index in the playlist on screen, only while it's the active one, as a user action's rows are
// only that playlist's then. At a rebuild that's a switch the playlist on screen isn't active any more, so a press
// held across it goes.
std::shared_ptr<const PressedPlaylistTrack> PanelCommands::pressedTrackAt(int64_t index) const {
    if (index < 0) return nullptr;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return nullptr;
    TrackListPtr track = m_host.tracksAt(*gated, {(size_t)index});
    if (!track || track->count() != 1) return nullptr;
    return std::make_shared<PressedPlaylistTrack>(*gated, std::move(track));
}

// ---- The host's selection and focus

std::optional<IndexSet> PanelCommands::hostSelection() const {
    const std::optional<PlaylistRef> playlist = panelPlaylist();
    if (!playlist) return std::nullopt;
    // One run a stretch of selected tracks, so select-all on a large playlist is one range.
    IndexSet selection;
    for (const IndexRange &run : m_host.selection(*playlist)) selection.add({(int64_t)run.begin, (int64_t)run.end});
    return selection;
}

int64_t PanelCommands::hostFocus() const {
    const std::optional<PlaylistRef> playlist = panelPlaylist();
    if (!playlist) return -1;
    const std::optional<size_t> focus = m_host.focusItem(*playlist);
    return focus ? (int64_t)*focus : -1;
}

// ---- Undo and redo

// The panel's playlist: with no target the active one, as the SDK's activeplaylist_undo_restore and
// activeplaylist_redo_restore take it; a bound panel's own by identity (D206).
void PanelCommands::undoPanelPlaylist() {
    if (const std::optional<PlaylistRef> playlist = panelPlaylist()) m_host.undoRestore(*playlist);
}

void PanelCommands::redoPanelPlaylist() {
    if (const std::optional<PlaylistRef> playlist = panelPlaylist()) m_host.redoRestore(*playlist);
}

// ---- Play, queue and remove

void PanelCommands::activate(int64_t index, bool preserveQueue) {
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;
    if (index < 0) return;  // Header row or invalid
    // D216: the playlist's role decides, whichever panel shows it. None in mode 0, with nothing read.
    play((size_t)index, *gated, isBrowser(*gated), preserveQueue);
}

// The play past the gate: in the router's Browser its fork into Now Playing, elsewhere the host's default action. The
// queue save and replay wrap either, unchanged: the fork's start in Now Playing flushes the queue as the default action
// does, and comes first, as the fork is made directly (D213). A fork the router didn't run (a place past the Browser's
// end, no Now Playing, one locked) started nothing, so nothing flushed the queue and the replay, which only appends,
// would queue every entry a second time: it's skipped then.
void PanelCommands::play(size_t index, const PlaylistRef &ref, bool fromBrowser, bool preserveQueue) {
    if (preserveQueue && m_host.queueCount() > 0) {
        // Save queue, play track (flushes queue), restore queue next run loop
        const QueueSnapshotPtr savedQueue = m_host.saveQueue();

        if (!startPlay(index, ref, fromBrowser)) return;

        // Restore after default action's async flush completes. Playlists can
        // change in between: the snapshot checks each saved place again. It
        // needs no panel, so the hop holds only it.
        m_setup.hop([savedQueue] { savedQueue->replay(); });
    } else {
        startPlay(index, ref, fromBrowser);
    }
}

// False for a fork the router didn't run, or a place that is gone. What the default action itself did isn't reported.
bool PanelCommands::startPlay(size_t index, const PlaylistRef &ref, bool fromBrowser) {
    if (fromBrowser) return m_host.playFromBrowser(ref, index);
    return m_host.executeDefaultAction(ref, index);
}

void PanelCommands::playPause(int64_t focus, const IndexSet &selection, bool preserveQueue) {
    if (m_host.browsingOn()) {
        const std::optional<PlaylistRef> gated = gatedPlaylist();
        // Read in this order, each only when the one before holds: the role reads every playlist's tag.
        if (gated && isBrowser(*gated) && !m_host.isPlaying()) {
            const size_t count = m_host.itemCount(*gated);
            // An empty Browser has no first track to play: the toggle, as Space always was.
            if (count > 0) {
                size_t index = 0;
                const std::optional<int64_t> firstSelected = selection.first();
                if (focus >= 0 && (size_t)focus < count) {
                    index = (size_t)focus;
                } else if (firstSelected && (size_t)*firstSelected < count) {
                    index = (size_t)*firstSelected;
                }
                play(index, *gated, true, preserveQueue);
                return;
            }
        }
    }
    m_host.togglePlayPause();
}

void PanelCommands::queue(const IndexSet &indices) {
    if (indices.empty()) return;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;
    // The view selection can be stale relative to the playlist - skip
    // out-of-range indices, matching the other selection consumers.
    const size_t itemCount = m_host.itemCount(*gated);
    const bool byHandle = m_host.roleOf(*gated) != PlaylistRole::None;
    const std::vector<size_t> positions = positionsOf(runsWithin(indices, itemCount));
    if (byHandle) {
        // D223: Browser and Now Playing are replaced under position entries, so their tracks go in by handle, in one
        // call, in ascending order. None in mode 0, with nothing read.
        if (!positions.empty()) m_host.queueTracks(*gated, positions);
        return;
    }
    for (size_t position : positions) m_host.queueItem(*gated, position);
}

// ---- Show in Browser

// The playlist Show takes its tracks from, when Show applies: the gated one, unless it's the Browser. Read in this order,
// each only when the one before holds: in mode 0 nothing past the mode, and the role reads every playlist's tag.
std::optional<PlaylistRef> PanelCommands::showSource() const {
    if (!m_host.browsingOn()) return std::nullopt;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated || isBrowser(*gated)) return std::nullopt;
    return gated;
}

bool PanelCommands::mayShowInBrowser() const {
    return showSource().has_value();
}

bool PanelCommands::showsBrowser() const {
    if (!m_host.browsingOn()) return false;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    return gated && isBrowser(*gated);
}

// The router's Browser, its resolved owner with Browsing on: None in mode 0, with nothing read past the mode.
bool PanelCommands::isBrowser(const PlaylistRef &ref) const {
    return m_host.roleOf(ref) == PlaylistRole::Browser;
}

bool PanelCommands::show(const IndexSet &indices) {
    const std::optional<PlaylistRef> source = showSource();
    if (!source || indices.empty()) return false;
    // The view's selection can be stale against the playlist: places past the end are left out, ascending, in one call.
    const std::vector<size_t> positions = positionsOf(runsWithin(indices, m_host.itemCount(*source)));
    if (positions.empty()) return false;
    return m_host.show(*source, positions);
}

// Removal is performed directly against the playlist (reliable across UI ports); the view's selection is also
// committed to the host first so foobar2000's own "Edit / Selection / Remove" command and its shortcut operate on
// exactly the same tracks when invoked.
void PanelCommands::remove(const std::function<IndexSet()> &selection) {
    // Empty selection: nothing to remove, so no selection push and no undo point.
    const IndexSet committed = selection();
    if (committed.empty()) return;

    // The indices are row numbers in the playlist on screen. If the active
    // playlist has moved on and the panel has not caught up yet, removing them
    // from the active one would delete unrelated tracks from another playlist.
    const std::optional<PlaylistRef> committing = gatedPlaylist();
    if (!committing) return;

    // S43, K1: no track leaves the Browser this way. Before the selection push, so nothing at all happens.
    if (isBrowser(*committing)) return;

    // Keep the host's active-playlist selection in sync with what's highlighted
    // (the view normally syncs one hop later) so the native
    // "Edit / Selection / Remove" command targets the same tracks.
    m_host.setSelection(*committing, runsWithin(committed, m_host.itemCount(*committing)));

    // Gated again, as the removal always was after that commit.
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;
    const PlaylistRef ref = *gated;

    // Check if playlist is locked
    if (!allows(ref, LockFilter::Remove)) {
        logLine("[SimPlaylist] Cannot remove items - playlist is locked");
        return;
    }

    // Create undo point
    m_host.undoBackup(ref);

    // What goes and where focus lands, planned from the selected playlist indices
    // (not row indices) by PlaylistActionPlan (pure, unit-tested). The view
    // selection can be stale relative to the playlist: out-of-range entries are
    // not removed, and every count comes from what is in range.
    const size_t itemCount = m_host.itemCount(ref);
    const RemovalPlan plan = planRemoval(itemCount, positionsOf(runsWithin(selection(), SIZE_MAX)));
    if (plan.removed == 0) return;

    // The focus set below can equal the last pushed index, and it has to read as
    // external so the list scrolls to it.
    forgetPushedFocusIn(ref);

    // Remove items
    m_host.removeItems(ref, plan.runs);

    // Set focus to the planned position (also selects it); none if nothing is left
    if (plan.focus) {
        m_host.setFocusItem(ref, *plan.focus);
        // Select only the focused item
        m_host.setSelection(ref, {{*plan.focus, *plan.focus + 1}});
    }
}

// ---- Sort, reverse and randomize

SortMenuState PanelCommands::sortMenu() const {
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return SortMenuState::Hidden;
    if (m_host.itemCount(*gated) < 2) return SortMenuState::Hidden;  // nothing to order
    // A lock that forbids reordering (for example an autoplaylist) makes every
    // entry a no-op, so show them disabled rather than fail silently.
    return allows(*gated, LockFilter::Reorder) ? SortMenuState::Enabled : SortMenuState::Disabled;
}

void PanelCommands::sortPattern(const std::optional<std::string> &pattern, bool selectionOnly) {
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;
    // Each sort is one undoable step, like the host's own.
    m_host.undoBackup(*gated);

    if (!pattern) {
        // A null pattern is the SDK's documented randomize.
        m_host.sortByFormat(*gated, nullptr, selectionOnly);
    } else if (!pattern->empty()) {
        m_host.sortByFormat(*gated, pattern->c_str(), selectionOnly);
    }
}

void PanelCommands::reverse(bool selectionOnly) {
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;
    // Each sort is one undoable step, like the host's own.
    m_host.undoBackup(*gated);

    const size_t count = m_host.itemCount(*gated);
    const std::vector<size_t> positions =
        positionsOf(selectionOnly ? m_host.selection(*gated) : std::vector<IndexRange>{{0, count}});
    m_host.reorderItems(*gated, planReverse(count, positions));
}

// ---- A column header's sort

ColumnSortState PanelCommands::columnSortState() const {
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated || m_host.itemCount(*gated) < 2) return ColumnSortState::Hidden;
    return allows(*gated, LockFilter::Reorder) ? ColumnSortState::Enabled : ColumnSortState::Disabled;
}

// Its answer, whatever it brings, then has an older number than the latest, and is Cancelled.
void PanelCommands::cancelColumnSort() {
    if (!m_sortJob) return;
    const SortJobPtr running = std::exchange(m_sortJob, nullptr);
    m_sortSerial++;
    running->cancel();
}

void PanelCommands::sortByColumn(const std::string &pattern, bool descending, std::function<void()> willReorder,
                                 std::function<void(ColumnSortEnd)> completion) {
    const auto finish = [completion = std::move(completion)](ColumnSortEnd end) {
        if (completion) completion(end);
    };
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return finish(ColumnSortEnd::Gone);
    const PlaylistRef ref = *gated;
    if (!allows(ref, LockFilter::Reorder)) return finish(ColumnSortEnd::Refused);
    SPL_BEGIN(sort_snapshot);
    const TrackListPtr snapshot = m_host.allTracks(ref);
    SPL_END(sort_snapshot, (int32_t)(snapshot ? snapshot->count() : 0));
    if (!snapshot) return finish(ColumnSortEnd::Gone);
    if (snapshot->count() < 2) return finish(ColumnSortEnd::AlreadyInOrder);
    cancelColumnSort();
    const uint64_t serial = ++m_sortSerial;
    m_sortJob = m_host.startSortOrder(
        snapshot, pattern, descending,
        [weak = weak_from_this(), serial, ref, snapshot, willReorder = std::move(willReorder),
         finish](std::optional<std::vector<size_t>> order) {
            // Steps 5 and 6, on main, once the order is back.
            const std::shared_ptr<PanelCommands> self = weak.lock();
            if (!self) return;
            if (serial != self->m_sortSerial) return finish(ColumnSortEnd::Cancelled);
            self->m_sortJob.reset();
            if (!order) return finish(ColumnSortEnd::Cancelled);
            if (self->gatedPlaylist() != ref) return finish(ColumnSortEnd::Gone);
            SPL_BEGIN(sort_apply);
            const ColumnSortEnd end = self->applySortOrder(*order, ref, *snapshot, willReorder);
            SPL_END(sort_apply, (int32_t)end, (int32_t)snapshot->count());
            finish(end);
        });
    if (!m_sortJob) finish(ColumnSortEnd::NoPattern);
}

ColumnSortEnd PanelCommands::applySortOrder(const std::vector<size_t> &order, const PlaylistRef &ref,
                                            const TrackList &snapshot, const std::function<void()> &willReorder) {
    const TrackListPtr now = m_host.allTracks(ref);
    bool same = now && now->count() == snapshot.count() && order.size() == snapshot.count();
    for (size_t i = 0; same && i < snapshot.count(); i++) same = now->identity(i) == snapshot.identity(i);
    if (!same) {
        logLine("[SimPlaylist] Sort dropped: the playlist changed while sorting");
        return ColumnSortEnd::Dropped;
    }
    if (!allows(ref, LockFilter::Reorder)) return ColumnSortEnd::Refused;
    if (isIdentityOrder(order)) return ColumnSortEnd::AlreadyInOrder;
    m_host.undoBackup(ref);
    if (willReorder) willReorder();
    SPL_BEGIN(sort_reorder);
    const bool reordered = m_host.reorderItems(ref, order);
    SPL_END(sort_reorder, reordered ? 1 : 0, (int32_t)order.size());
    return reordered ? ColumnSortEnd::Sorted : ColumnSortEnd::Refused;
}

// ---- Local drags

std::optional<DragCapture> PanelCommands::capture(const IndexSet &indices) const {
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return std::nullopt;

    DragCapture capture;
    capture.source = gated;
    capture.indices = positionsOf(runsWithin(indices, m_host.itemCount(*gated)));
    if (capture.indices.empty()) return std::nullopt;
    capture.tracks = m_host.tracksAt(*gated, capture.indices);
    if (!capture.tracks || capture.tracks->count() == 0) return std::nullopt;
    return capture;
}

bool PanelCommands::dragIndicesNameActivePlaylist() const {
    // No target: today's payload, whatever is active.
    if (!m_setup.target) return true;
    const std::optional<PlaylistRef> current = m_setup.playlist();
    return current && current == m_host.activePlaylist();
}

void PanelCommands::receive(const DragCapture &capture, int64_t insertionIndex, bool move) {
    if (!capture.tracks || capture.tracks->count() == 0) return;

    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;
    const PlaylistRef dest = *gated;

    // The playlist the tracks came from, by identity: by the drop a number may name another playlist.
    const bool samePlaylist = capture.source == dest;
    const InsertionPoint at = insertionPoint(insertionIndex);

    // S43, K1: a Move between the Browser and another playlist copies. The roles are read for such a Move alone.
    const bool crosses = move && !samePlaylist;
    const bool fromBrowser = crosses && capture.source && isBrowser(*capture.source);
    const bool intoBrowser = crosses && isBrowser(dest);
    const LocalDropAction action = planLocalDrop(move, samePlaylist, m_host.lockMask(dest), fromBrowser, intoBrowser);
    if (action == LocalDropAction::Nothing) return;  // A Move a reorder lock refuses (D36)
    if (action == LocalDropAction::Reorder) {
        if (tracksInPlace(m_host, dest, capture.indices, *capture.tracks)) {
            reorder(capture.indices, dest, at);
            return;
        }
        // The indices would now move other tracks. Copy what was dragged instead.
        logLine("[SimPlaylist] source changed during the drag; tracks copied, not moved");
    }

    const std::optional<size_t> first = insert(*capture.tracks, dest, at);
    if (!first) return;  // Nothing went in, so nothing may come out.

    if (action == LocalDropAction::InsertThenRemove) {
        removeMoved(capture, dest, *first);
    } else if (fromBrowser || intoBrowser) {
        logLine("[SimPlaylist] nothing is moved out of or into the Browser; tracks copied, not moved");
    }
}

// Moves the tracks at sources (ascending, all in range) to before at, or to the end: the permutation planned by
// ReorderPlanner (pure, unit-tested).
void PanelCommands::reorder(const std::vector<size_t> &sources, const PlaylistRef &ref, InsertionPoint at) {
    const size_t itemCount = m_host.itemCount(ref);
    const size_t destIndex = resolveInsertion(at, itemCount);

    const std::vector<size_t> order = planReorder(itemCount, sources, destIndex);
    const size_t adjustedDest = adjustedReorderDestination(sources, destIndex);

    // Dropped where they already are: nothing moves, so no undo point, which would drop redo (as a sort, P9-D12).
    if (!isIdentityOrder(order)) {
        m_host.undoBackup(ref);
        if (!m_host.reorderItems(ref, order)) {
            logLine("[SimPlaylist] Reordering " + std::to_string(sources.size()) + " dropped tracks failed");
            return;
        }
    }

    // Set focus and selection to the moved items at their new position
    m_host.setFocusItem(ref, adjustedDest);
    m_host.setSelection(ref, {{adjustedDest, adjustedDest + sources.size()}});
}

// Inserts the captured tracks before at, or at the end, and selects them. No re-import, so order and subsongs stay
// exact. The first inserted index, or nullopt if nothing went in.
std::optional<size_t> PanelCommands::insert(const TrackList &tracks, const PlaylistRef &ref, InsertionPoint at) {
    if (!allows(ref, LockFilter::Add)) {
        logLine("[SimPlaylist] Playlist drop: destination is locked");
        return std::nullopt;
    }
    return addTracks(tracks, ref, at);
}

// The insert, once its lock check has passed: an undo point, the selection cleared, the tracks inserted before at, or
// at the end, and selected, and the first focused. The first inserted index, or nullopt if nothing went in, which is
// logged.
std::optional<size_t> PanelCommands::addTracks(const TrackList &tracks, const PlaylistRef &ref, InsertionPoint at) {
    const size_t insertAt = resolveInsertion(at, m_host.itemCount(ref));

    m_host.undoBackup(ref);
    m_host.setSelection(ref, {});
    const std::optional<size_t> first = m_host.insertTracks(ref, insertAt, tracks, true);
    if (!first) {
        logLine("[SimPlaylist] Inserting " + std::to_string(tracks.count()) + " dropped tracks failed");
        return std::nullopt;
    }
    m_host.setFocusItem(ref, *first);
    return first;
}

// The last step of a cross-playlist Move, and the only removal a drop can make. The tracks are in the destination by
// then, so every way out of here but the last leaves them in both playlists: duplicates, not a wrong removal.
void PanelCommands::removeMoved(const DragCapture &capture, const PlaylistRef &dest, size_t firstInserted) {
    // The insert reported success. Read it back before taking anything away.
    const size_t count = capture.tracks->count();
    std::vector<size_t> inserted(count);
    std::iota(inserted.begin(), inserted.end(), firstInserted);
    const bool readBack = tracksInPlace(m_host, dest, inserted, *capture.tracks);
    SPL_MARK(move_readback, readBack ? 1 : 0, (int32_t)count, (int32_t)firstInserted);
    if (!readBack) {
        logLine("[SimPlaylist] dropped tracks not found where they were inserted; tracks copied, not moved");
        return;
    }

    // Resolved again: the insert's callbacks run other components' code. A gone playlist holds nothing in place.
    if (!capture.source || *capture.source == dest ||
        !tracksInPlace(m_host, *capture.source, capture.indices, *capture.tracks)) {
        logLine("[SimPlaylist] source changed during the drag; tracks copied, not moved");
        return;
    }
    const PlaylistRef source = *capture.source;
    if (!allows(source, LockFilter::Remove)) {
        logLine("[SimPlaylist] source is locked for removal; tracks copied, not moved");
        return;
    }

    m_host.undoBackup(source);
    if (!m_host.removeItems(source, runsOfSorted(capture.indices))) {
        logLine("[SimPlaylist] removing from the source failed; tracks copied, not moved");
    }
}

// ---- Drops from elsewhere

void PanelCommands::insertPaths(std::vector<std::string> paths, int64_t insertionIndex) {
    if (paths.empty()) return;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;

    // Check if destination playlist is locked for add
    if (!allows(*gated, LockFilter::Add)) {
        logLine("[SimPlaylist] Cross-playlist drop: destination is locked");
        return;
    }

    // Insert into destination playlist using foobar2000 native paths
    m_host.importPaths(*gated, insertionPoint(insertionIndex), std::move(paths));
}

void PanelCommands::insertLocations(const std::vector<std::string> &paths, const std::vector<uint32_t> &subsongs,
                                    int64_t insertionIndex) {
    if (paths.empty() || paths.size() != subsongs.size()) return;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;

    if (!allows(*gated, LockFilter::Add)) return;

    // Direct handles keep source order and exact subsongs; process_locations would expand cue sheets.
    const TrackListPtr tracks = m_host.tracksFromLocations(paths, subsongs);
    if (!tracks) return;

    addTracks(*tracks, *gated, insertionPoint(insertionIndex));
}

void PanelCommands::importURLs(std::vector<std::string> urls, int64_t insertionIndex, bool keepOrder) {
    if (urls.empty()) return;
    const std::optional<PlaylistRef> gated = gatedPlaylist();
    if (!gated) return;

    // Check if playlist is locked
    if (!allows(*gated, LockFilter::Add)) return;

    // Read in the background, as a synchronous process_location could crash.
    m_host.importURLs(*gated, insertionPoint(insertionIndex), std::move(urls), keepOrder);
}

JL_COMPONENT_END
