//
//  PanelCommands.h
//  foo_simplaylist_mac
//
//  What a panel does to the host's playlist when the user acts on the list on screen, through
//  PlaylistEditHost: the selection push and its focus echo, the press's track, the host's
//  selection and focus read for the view, undo and redo, the double click's play, the queue and
//  the remove, the context menu's sort, reverse and randomize, a column header's sort (p9-design
//  P9-7: its order worked out off main through the host, one undo point and one reorder), a drag's
//  capture and its drop in this process, and the drops from elsewhere: foobar2000 paths, locations
//  and URLs.
//  Each was the controller's, the menu's or the view's, and moved verbatim: the same checks, the
//  same host calls in the same order, quirks kept (BACKLOG.md, "Found in the phase 4 design read").
//  No SDK and no view: tests/PanelCommandsTests.cpp drives it against tests/FakePlaylistHost.h.
//
//  The panel's playlist is its target (p7-design 3.3, D206): a bound panel's names a playlist whichever one is
//  active, and acts on it by identity. With no target, which is every panel but a bound one, it's the active
//  playlist, and every command reads and does exactly what it did before the seam.
//
//  With Browsing on (p7-design W15, D216, D222, D223), Play and Space in the router's Browser play through its fork into
//  Now Playing, and Q in either role playlist queues the tracks themselves; Show in Browser (W16) fills the Browser from
//  any other playlist. Nothing here takes a track out of the Browser (S43, K1): a remove there does nothing, and a Move
//  between it and another playlist copies. In mode 0 the host's role reads none, Show doesn't apply, and each makes today's
//  host calls.
//
//  Main thread only. One a panel, owned by its controller through a shared_ptr, which the hops and the sort's answer
//  look at weakly.
//

#pragma once

#include "ColumnSort.h"
#include "FocusEcho.h"
#include "PlaylistActionPlan.h"
#include "PlaylistEditHost.h"
#include "PlaylistRef.h"
#include "SelectionModel.h"
#include "common/Base.h"
#include "common/Collections.h"
#include "common/Executor.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// What a drag from a panel picked up, at drag start (M5, D18): at the drop there's nothing else to check against,
// since the paths the drag archives aren't one a track and carry no subsong. tracks's k-th track was at indices[k] in
// source when the drag began.
struct DragCapture {
    TrackListPtr tracks;                // one of the host's own lists, so it can be inserted as it is
    std::vector<size_t> indices;        // ascending, one a track
    std::optional<PlaylistRef> source;  // the playlist they came from, found again by ref at the drop
};

// A track as a press holds it, to know it again after the playlist changes: the playlist and the track.
struct PressedPlaylistTrack final : PressedTrack {
    PressedPlaylistTrack(PlaylistRef r, TrackListPtr t) : ref(std::move(r)), track(std::move(t)) {}
    bool same(const PressedTrack &other) const override;  // the same playlist and the same host track
    size_t hash() const;                                  // equal for two that are the same

    const PlaylistRef ref;
    const TrackListPtr track;  // one track, one of the host's own lists
};

// What the context menu's Sort submenu shows, read as the menu is built.
enum class SortMenuState {
    Hidden = 0,  // the gate fails, or the playlist has fewer than two tracks: nothing to order
    Disabled,    // shown, every entry disabled: the lock forbids reordering, so each would do nothing
    Enabled,
};

// How a column header's sort ended (p9-design P9-7, P9-D11), as sortByColumn's completion is told. The numbers are the
// sort_apply mark's.
enum class ColumnSortEnd {
    Sorted = 0,      // one undo point, then one reorder
    AlreadyInOrder,  // the order changed nothing, or there was nothing to order: no host write at all
    Refused,         // the lock refuses reordering, at the click or once the order came back
    NoPattern,       // the pattern compiled to nothing
    Dropped,         // the playlist changed while its order was worked out: nothing written
    Cancelled,       // another sort of this panel took its place, or the host stopped it
    Gone,            // no playlist past the gate at the click, or not the same one when the order came
};

class PanelCommands : public std::enable_shared_from_this<PanelCommands> {
public:
    using PlaylistSource = std::function<std::optional<PlaylistRef>()>;

    struct Setup {
        // Held for as long as these commands are. No hop holds it: the selection push's reaches it through a weak
        // pointer to these commands.
        std::shared_ptr<PlaylistEditHost> host;
        // The playlist on screen, which the panel's session holds: asked each time, so no second copy has to be kept in
        // step. None when there's none.
        PlaylistSource playlist;
        // The panel's playlist, asked each time: a bound panel's session's target() (D205), none when it names none.
        // Empty: the active playlist, which is what every panel but a bound one passes.
        PlaylistSource target;
        // Runs a task on main one turn later. The selection push's holds these commands weakly, so once they've gone it
        // does nothing. A queue replay's holds only the saved queue, so it runs even then.
        std::function<void(Task)> hop;
        // A line for the console, as written. Empty: nothing is logged.
        std::function<void(const std::string &line)> log;
    };
    explicit PanelCommands(Setup setup);
    PanelCommands(const PanelCommands &) = delete;
    PanelCommands &operator=(const PanelCommands &) = delete;
    ~PanelCommands();

    // The gate every command passes first: the playlist on screen, while it's the panel's playlist, the target (the
    // active one with none). A user action arrives from AppKit rather than the host, so it can land between the active
    // playlist changing and the panel being told, and the rows on screen aren't the active playlist's then. nullopt when
    // there's none on screen or it isn't the panel's playlist.
    std::optional<PlaylistRef> gatedPlaylist() const;

    // The view's selection, pushed to the host one hop later, and the view's focus with it, or the next open reads the
    // host's old focus back over the view's. Nothing when the gate fails or the playlist is empty. After the hop the
    // gate, the playlist and its count are checked again (a switch or an add or remove in between means the indices name
    // other tracks; a same-count edit isn't seen, a quirk kept), indices past the end are left out, and focus is read
    // then through focusAfterHop, as Cmd+click sets it only after notifying. A focus that's in range and isn't the host's
    // already is pushed first, and remembered as this panel's push in that playlist for focusEchoIn.
    void pushSelection(const IndexSet &indices, std::function<int64_t()> focusAfterHop);

    // What a panel does with a focus change the host reports in a playlist, to: its own push coming back is ignored (the
    // echo is late, so under key repeat the view is already ahead of it, and it mustn't scroll); another panel's push is
    // taken without scrolling; any other index came from outside, which forgets that playlist's push and is taken and
    // revealed. One push a playlist and its pusher, shared by all panels (D40, D208: FocusEchoPushes, FocusEcho.h), so a
    // closed panel's push is never taken for another panel's. nullopt: nothing pushed, from outside.
    FocusEchoAction focusEchoIn(const std::optional<PlaylistRef> &ref, int64_t to) const;
    // The same in the playlist on screen, which every focus change the panels' own callback reports is in while the panel
    // shows the active playlist.
    FocusEchoAction focusEcho(int64_t to) const;
    // Nothing is pushed in that playlist: a panel left it or opened it, or a focus about to be set there has to read as
    // external. nullopt forgets nothing.
    static void forgetPushedFocusIn(const std::optional<PlaylistRef> &ref);
    // Nothing is pushed anywhere.
    static void forgetPushedFocus();

    // What a press holds to know its track again after the playlist changes: the playlist and its track at that index,
    // the same (PressedTrack) as another exactly when both are the same playlist and the same host track. None when the gate
    // fails or there's no track there. It holds the host's track until it's let go of, so a view drops it when a drag
    // ends and at quit.
    std::shared_ptr<const PressedPlaylistTrack> pressedTrackAt(int64_t index) const;

    // The panel's playlist's selection (the target's, the active one with none), a new set the caller keeps. None when
    // there's no such playlist.
    std::optional<IndexSet> hostSelection() const;
    // The panel's playlist's focus, -1 when it has none or there's no such playlist.
    int64_t hostFocus() const;

    // Cmd+Z and Cmd+Shift+Z: the host's undo or redo on the panel's playlist (the target, the active one with none), with
    // no gate, whatever is on screen (a quirk, kept: M8, D45). Nothing when there's no such playlist, or when it has
    // nothing to undo or redo.
    void undoPanelPlaylist();
    void redoPanelPlaylist();

    // The double click: the host's default action on the track at that index. Nothing when the gate fails or the index
    // is negative. preserveQueue is the setting, which the controller reads: with it on and a queue that isn't empty,
    // the queue is saved first and replayed one hop later, as the default action flushes it after the call. The replay
    // needs no panel, so it runs even if these commands have gone by then; an entry goes back at its saved place only
    // while that still holds the same track, and otherwise as the track alone (QueueSnapshot).
    // With Browsing on and the playlist the router's Browser (D216: the playlist's role, whichever panel shows it; K15: the
    // resolved owner), the play is the router's fork into Now Playing (playFromBrowser), never the Browser's default action,
    // with the same queue save and replay around it; a fork the router doesn't run (a place past the Browser's end, no Now
    // Playing, one locked) starts nothing and flushes nothing, so the saved queue isn't replayed over itself. In mode 0 the
    // role reads none and this is today's call.
    void activate(int64_t index, bool preserveQueue);

    // Space (D222). With Browsing on, the playlist on screen the router's Browser (passing the gate) and playback stopped
    // (not playing and not paused): the Browser's track played as a double click plays it (activate),
    // the view's focus if it names a track, else the first selected one, else the first. Otherwise, an empty Browser
    // included (it has no first track), the host's play/pause toggle, with no gate, as Space always did; in mode 0 that's
    // all, with nothing more read.
    void playPause(int64_t focus, const IndexSet &selection, bool preserveQueue);

    // The tracks at these indices added to the queue, in ascending order. Nothing when the gate fails. Indices past the
    // end are left out: the view's selection can be stale against the playlist. In a role playlist with Browsing on, by
    // handle (queueTracks, D223), as Browser and Now Playing are replaced under position entries; elsewhere by position.
    void queue(const IndexSet &indices);

    // Show in Browser (p7-design W16, K14): whether it applies in this panel now. True with Browsing on, the playlist on screen
    // passing the gate, and that playlist not the router's Browser (K15: its resolved owner), which it would fill from itself.
    // In mode 0 false, with nothing read but the mode.
    bool mayShowInBrowser() const;

    // Whether the playlist on screen, past the gate, is the router's Browser (K15: its resolved owner) with Browsing on: the
    // playlist S43's K1 takes no track out of. In mode 0 false, with nothing read but the mode.
    bool showsBrowser() const;

    // Show in Browser: the tracks at these indices of the playlist on screen, in ascending order, put in the router's Browser
    // in place of what it held, after one undo point there (K18), with this playlist's name as the label; the Browser is never
    // made active (K12), so the result shows in a Browser panel's band. Nothing when mayShowInBrowser says false, for no indices,
    // or when every index is past the end (the view's selection can be stale). True only when the Browser took the tracks.
    bool show(const IndexSet &indices);

    // The Delete key and the context menu's Remove: the tracks at these indices, the view's selection at the time,
    // removed. In order: nothing for no indices (no push, no undo point); the gate; nothing in the router's Browser
    // with Browsing on (S43, K1: no push and no undo point either); the indices committed to the
    // host as its selection first, so the host's own Edit / Selection / Remove targets the same tracks; the gate again;
    // a remove lock logs and stops; an undo point, before it's known whether anything goes (a quirk, kept: a remove that
    // does nothing drops redo); planRemoval (PlaylistActionPlan.h), whose stale-last clamp is kept, and nothing more
    // when it takes nothing out; the pushed focus forgotten, so the focus set next reads as external and scrolls; the
    // removal; then focus at the planned place, which is then the only track selected.
    // selection: the view's, asked for once at the start and again for the plan, as the commit's callbacks may bring it up
    // to date.
    void remove(const std::function<IndexSet()> &selection);

    // The context menu's Sort submenu: hidden, shown disabled or shown, from the gate, the track count and the lock.
    SortMenuState sortMenu() const;

    // The context menu's Sort entries, at the click. selectionOnly is what the menu was built for (two or more tracks
    // picked), and the tracks it moves are the host's selection then, not the menu's (a quirk, kept). Nothing when the
    // gate fails. Otherwise an undo point, so each is one undoable step like the host's own, then the operation. No lock
    // check at the click (a quirk, kept): the menu was built disabled under a reorder lock, and a lock set since then
    // leaves the undo point made and the host refusing the operation.
    // pattern: the host's sort by this title-formatting pattern, among the selected tracks' own places with
    // selectionOnly; none shuffles, the SDK's documented randomize; an empty one makes the undo point and nothing more.
    void sortPattern(const std::optional<std::string> &pattern, bool selectionOnly);
    // The tracks reversed among their own places (planReverse, ReorderPlanner.h): every track, or with selectionOnly the
    // selected ones, the first swapping with the last and so on inward, the others where they are.
    void reverse(bool selectionOnly);

    // A column header's sort (p9-design P9-7): what its menu items and a click may do now. Hidden when the gate fails or the
    // playlist has fewer than two tracks, Disabled when its lock refuses reordering (playlist.h's filter_reorder),
    // Enabled otherwise.
    ColumnSortState columnSortState() const;

    // A column header's sort of the whole playlist by pattern (P9-D11), in this order:
    //   1. the gate (a bound panel sorts its own playlist), else Gone;
    //   2. the lock, else Refused, with no undo point (unlike sortPattern);
    //   3. fewer than two tracks: AlreadyInOrder, with nothing more done;
    //   4. a snapshot of every track (allTracks); this panel's sort still running is cancelled, its completion Cancelled;
    //      the order is worked out off main (startSortOrder), or NoPattern if the pattern compiles to nothing;
    //   5. once it's back on main: cancelled or failed, Cancelled; the gate again, which must give the same playlist, else
    //      Gone; the playlist again, which must hold exactly the snapshot (the same count, the same track by identity at
    //      every place), else Dropped, with one console line "[SimPlaylist] Sort dropped: the playlist changed while sorting";
    //      the lock again, else Refused; an order that moves nothing, AlreadyInOrder, with no undo point;
    //   6. otherwise one undoBackup, then one reorderItems with the order: Sorted (Refused if the host refuses it then).
    // completion runs once, on main: inside this call for 1-4's answers, a later turn for 5-6's. Never after these commands
    // have gone, nor at quit.
    // willReorder, which may be empty, is run on main right before the reorder of step 6, after its undo point, and at no other time:
    // never for an answer that writes nothing. What the panel arms there (P9-8, the session's own reorder) its completion
    // clears.
    void sortByColumn(const std::string &pattern, bool descending, std::function<void()> willReorder,
                      std::function<void(ColumnSortEnd)> completion);
    // This panel's header sort, if one is running: cancelled, its completion Cancelled a later turn.
    void cancelColumnSort();
    // Whether this panel's header sort is out (its order not back yet).
    bool columnSortRunning() const { return m_sortJob != nullptr; }

    // A drag start: the tracks at these indices in the playlist on screen, while the gate holds, with their indices
    // and the playlist, taken now, as by the drop the indices may name other tracks or another playlist. Indices past the
    // end are left out. None when the gate fails or nothing is left. No host write.
    std::optional<DragCapture> capture(const IndexSet &indices) const;

    // Whether a drag's archived payload may carry its indices (D220): true with no target, which is today's payload whatever is
    // active; with a target, only while the playlist on screen is the active one. plorg reads the indices against the active
    // playlist, so a drag from a bound panel whose playlist isn't active archives an empty array, its other keys as they are,
    // and plorg then takes nothing from it. No host write.
    bool dragIndicesNameActivePlaylist() const;

    // A drop of a capture from a panel in this process, before the track at insertionIndex, or at the end when it's
    // negative or past the end. move: the drag's operation is Move, not copy. In order: nothing for a capture with no
    // tracks; the gate; planLocalDrop (PlaylistActionPlan.h) on the destination's lock and on whether the source or the
    // destination is the router's Browser with Browsing on, the source compared by ref.
    // - Nothing: a Move inside a playlist whose lock forbids reordering does nothing (D36).
    // - Reorder: a Move inside the playlist reorders the captured tracks, if they're still at their captured places by
    //   identity: an undo point, the permutation (ReorderPlanner.h), then the moved tracks focused and the only ones
    //   selected. If they aren't, the indices would move other tracks: that's logged and the tracks are copied instead.
    // - Insert, and before the rest of a Move from another playlist: an add lock on the destination logs and stops; an
    //   undo point there, its selection cleared, the captured tracks inserted, selected, and the first focused. An insert
    //   that fails logs and stops: nothing went in, so nothing may come out. A Move between the Browser and another playlist
    //   ends here, logged as a copy (S43, K1).
    // - Then, for that Move: the inserted tracks read back by identity where the insert said it put them (the
    //   move_readback mark), and the source found by ref again, as the insert's callbacks run other components' code. It
    //   must be another playlist that still holds the tracks at their captured places, and its lock must allow removal.
    //   Then an undo point on the source and the removal. Every way out before that logs and leaves the tracks in both
    //   playlists: duplicates, never a wrong removal.
    void receive(const DragCapture &capture, int64_t insertionIndex, bool move);

    // The drops from elsewhere, each before the track at insertionIndex, or at the end when it's negative (nullopt to the
    // host). Each reads the gate and the add lock when it lands, and does nothing more when either refuses.

    // A drag payload with no capture: foobar2000 paths from a panel in another process, whose indices name its
    // playlists. Copy only, since paths can't say which of a file's subsongs was dragged. In order: nothing for no paths;
    // the gate; an add lock logs and stops; then importPaths, which reads them in the background and inserts them into
    // this playlist, found by ref when the read is done, in the order an import sorts them (ImportSorter.h).
    void insertPaths(std::vector<std::string> paths, int64_t insertionIndex);

    // foobar2000 locations, each a path and a subsong (the album list's drag). In order: nothing for no paths or counts
    // that differ; the gate; an add lock stops, with nothing logged; the tracks at those locations, as they are, so the
    // order and the subsongs stay exact and no cue sheet is expanded (tracksFromLocations); then, as a local drop's insert
    // does, an undo point, the selection cleared, the tracks inserted and selected, and the first focused. An insert that
    // fails logs.
    void insertLocations(const std::vector<std::string> &paths, const std::vector<uint32_t> &subsongs,
                         int64_t insertionIndex);

    // Files, folders and web URLs (Finder, the cloud browser, a URL string, the TIDAL browser). In order: nothing for no
    // URLs; the gate; an add lock stops, with nothing logged; then importURLs with each URL as given, its
    // absolute string, which reads them in the background and inserts them into this playlist, found by ref when the
    // read is done. keepOrder: the source chose the order (the TIDAL browser), so they go in as given, not sorted.
    void importURLs(std::vector<std::string> urls, int64_t insertionIndex, bool keepOrder);

private:
    std::optional<PlaylistRef> panelPlaylist() const;
    std::optional<PlaylistRef> showSource() const;
    bool isBrowser(const PlaylistRef &ref) const;
    bool allows(const PlaylistRef &ref, LockFilter filter) const;
    void logLine(const std::string &line) const;
    void play(size_t index, const PlaylistRef &ref, bool fromBrowser, bool preserveQueue);
    bool startPlay(size_t index, const PlaylistRef &ref, bool fromBrowser);
    ColumnSortEnd applySortOrder(const std::vector<size_t> &order, const PlaylistRef &ref, const TrackList &snapshot,
                                 const std::function<void()> &willReorder);
    void reorder(const std::vector<size_t> &sources, const PlaylistRef &ref, std::optional<size_t> at);
    std::optional<size_t> insert(const TrackList &tracks, const PlaylistRef &ref, std::optional<size_t> at);
    std::optional<size_t> addTracks(const TrackList &tracks, const PlaylistRef &ref, std::optional<size_t> at);
    void removeMoved(const DragCapture &capture, const PlaylistRef &dest, size_t firstInserted);

    const Setup m_setup;
    PlaylistEditHost &m_host;  // m_setup's
    const FocusPusher m_pusher;
    // This panel's header sort while its order is out (P9-D11), and the number of the latest one asked for: an answer
    // with an older number was cancelled for a newer one.
    SortJobPtr m_sortJob;
    uint64_t m_sortSerial = 0;
};

JL_COMPONENT_END
