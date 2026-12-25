//
//  PlaylistCallbacks.mm
//  foo_simplaylist_mac
//
//  Callback handlers for playlist and playback events
//

#import "PlaylistCallbacks.h"
#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistController+Binding.h"
#import "../Core/AlbumArtCache.h"
#include "BackgroundLayoutBuilder.h"
#include "FinderOpenPolicy.h"
#include "LayoutCache.h"
#include "LibrarySelectionSort.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "../Core/CoreNames.h"
#include "../Core/ShutdownGate.h"
#include "PlayingPlaylistGuard.h"
#include "PlayRouterService.h"
#include "PlaylistKindsService.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#include "SourceHost.h"
#import "StatusHost.h"
#import "WelcomeCoordinator.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif
#import <chrono>
#import <mutex>
#include <optional>
#include <unordered_map>
#include <vector>

// Global controller storage - NSHashTable with weak memory properly supports ARC zeroing
static std::mutex g_controllersMutex;
static NSHashTable<SimPlaylistController *> *g_controllers;

// Snapshot the registry so handlers run OUTSIDE the (non-recursive) mutex:
// a handler that re-enters register/unregisterController on the same thread
// would deadlock, and mutating the table mid-enumeration would throw. The
// returned array holds strong references, keeping controllers alive while
// their handlers run.
static NSArray<SimPlaylistController *> *copyControllers() {
    std::lock_guard<std::mutex> lock(g_controllersMutex);
    return g_controllers.allObjects ?: @[];
}

// Cheap pre-dispatch check so global callbacks skip list copies and main-queue
// hops when no SimPlaylist panel exists.
static bool hasControllers() {
    std::lock_guard<std::mutex> lock(g_controllersMutex);
    return g_controllers.count > 0;
}

// What the active playlist's item callbacks and the metadb's have said since the panels last heard
// (speed design 8.4). Main thread, as the callbacks are. Its hop is armed by the first note and runs
// the flush. The metadb's tracks wait beside it, as Core has no handles.
static std::shared_ptr<metadb_handle_list> g_changedTracks;
static simplaylist::PlaylistChangeFlush g_changes([] {
    dispatch_async(dispatch_get_main_queue(), ^{
        g_changes.hopArrived();
        SimPlaylistCallbackManager::instance().flushPendingNow();
    });
});

// The bound callback (D207), defined below: made with the first playlist a bound panel shows and deleted with the last
// one, and in shutdownCallbacks, so it exists only while a bound panel shows a playlist. Main thread.
class simplaylist_bound_playlist_callback;
static simplaylist_bound_playlist_callback *g_bound_playlist_callback = nullptr;

// What setWatched has been told: the playlist each bound panel shows, by panel, and how many panels show each one. Main
// thread, as setWatched and the callbacks are. Made once and never destroyed, so a panel let go of at exit still finds
// it.
struct WatchedPlaylists {
    std::unordered_map<const void *, simplaylist::PlaylistRef> byPanel;
    std::unordered_map<simplaylist::PlaylistRef, size_t, simplaylist::PlaylistRefHash> panels;
};
static WatchedPlaylists &watchedPlaylists() {
    static WatchedPlaylists *watched = new WatchedPlaylists();
    return *watched;
}

// The active playlist, for a selection or focus change the panels' own callback heard: only a bound panel reads it, to
// know the change is in the playlist it shows, so with no bound callback, and no bound panel showing a playlist, it's
// none, and no call is made. Reads only.
static std::optional<simplaylist::PlaylistRef> activeRefForBoundPanels() {
    if (!g_bound_playlist_callback) return std::nullopt;
    return simplaylist::SdkPlaylistHost().activePlaylist();
}

// Shared fan-out for every event forwarder below: skip the main-queue hop
// when no panel exists, then run the per-controller block against a strong
// snapshot of the registry on the main queue.
//
// The flush-first rule: what the item and metadb callbacks noted goes to every panel before any
// handler here runs. Each of them reads the rows or what's in them: a switch or a change to the set of
// playlists opens or keeps a position, the selection and the focus are row indexes, a new track
// and a stop set the playing row, and the queue's numbers go by track. Without it, which of
// their block and the flush's hop came first would decide whether they read the rows from
// before an edit the host has already made. One place, so a handler added here gets it too.
// There's no ensure-visible handler: nothing subscribes to it (D45).
static void dispatchToControllers(void (^perController)(SimPlaylistController *)) {
    if (!hasControllers()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Queued before on_quit, running after it. A handler could start new workers.
        if (simplaylist::hostIsShuttingDown()) return;
        SimPlaylistCallbackManager::instance().flushPendingNow();
        for (SimPlaylistController *c in copyControllers()) {
            // Per panel: one failing panel must not terminate the host, nor stop
            // the remaining panels from being notified.
            simplaylist::runGuarded("Callback handler", ^{
                perController(c);
            });
        }
    });
}

// Callback manager implementation
SimPlaylistCallbackManager& SimPlaylistCallbackManager::instance() {
    static SimPlaylistCallbackManager manager;
    return manager;
}

void SimPlaylistCallbackManager::registerController(SimPlaylistController* controller) {
    std::lock_guard<std::mutex> lock(g_controllersMutex);
    if (!g_controllers) {
        g_controllers = [NSHashTable weakObjectsHashTable];
    }
    [g_controllers addObject:controller];
}

void SimPlaylistCallbackManager::unregisterController(SimPlaylistController* controller) {
    {
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        [g_controllers removeObject:controller];
    }
    // Outside the lock: the last watch's going deletes the bound callback.
    setWatched(controller, std::nullopt);
}

void SimPlaylistCallbackManager::onPlaylistSwitched() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaylistSwitched];
    });
    // After the panels' hop, so the status pill's rule reads what their handlers opened (p9s-design S5). Nothing is queued
    // with no status provider (C7).
    simplaylistStatusQueuePanelsChanged();
}

// The playlist a playlist_callback_single event is about, which is the active one. A null ref on a
// host without playlist_manager_v5, where no playlist has one: the refresh copes with that as it
// does with no playlist.
static simplaylist::PlaylistRef activeRefForNote() {
    simplaylist::SdkPlaylistHost host;
    return host.activePlaylist().value_or(simplaylist::PlaylistRef());
}

static std::vector<simplaylist::IndexRange> rangesOf(const bit_array &mask, t_size count) {
    return simplaylist::rangesOfMask(count, [&mask](bool value, size_t begin, size_t end) {
        return (size_t)mask.find_first(value, begin, end);
    });
}

// These run inside the host's callback, which may only read playlists. No panel, nothing to note,
// as no hop was made for one before either.
void SimPlaylistCallbackManager::onItemsAdded(t_size base, t_size count) {
    if (!hasControllers()) return;
    const t_size now = playlist_manager::get()->activeplaylist_get_item_count();
    g_changes.noteInserted(activeRefForNote(), base, count, now >= count ? now - count : 0);
}

void SimPlaylistCallbackManager::onItemsRemoved(const bit_array &mask, t_size oldCount, t_size newCount) {
    if (!hasControllers()) return;
    g_changes.noteRemoved(activeRefForNote(), rangesOf(mask, oldCount), oldCount, newCount);
}

void SimPlaylistCallbackManager::onItemsReordered(const t_size *order, t_size count) {
    if (!hasControllers()) return;
    g_changes.noteReordered(activeRefForNote(), simplaylist::reorderedSpan(order, count), count);
}

void SimPlaylistCallbackManager::onItemsModified(const bit_array &mask) {
    if (!hasControllers()) return;
    const t_size count = playlist_manager::get()->activeplaylist_get_item_count();
    g_changes.noteModified(activeRefForNote(), rangesOf(mask, count), count);
}

void SimPlaylistCallbackManager::onItemsReplaced(const bit_array &mask) {
    if (!hasControllers()) return;
    const t_size count = playlist_manager::get()->activeplaylist_get_item_count();
    g_changes.noteReplaced(activeRefForNote(), rangesOf(mask, count), count);
}

void SimPlaylistCallbackManager::onMetadbChanged(metadb_handle_list_cref changed) {
    if (!g_changedTracks) {
        g_changedTracks = std::make_shared<metadb_handle_list>(changed);
    } else {
        g_changedTracks->add_items(changed);
    }
    g_changes.noteTracksChanged();
}

bool SimPlaylistCallbackManager::changesPending() const {
    return g_changes.hasPending();
}

void SimPlaylistCallbackManager::flushPendingNow() {
    const simplaylist::PlaylistChangesPtr changes = g_changes.take();
    if (!changes) return;
    // Only a flush with something to take, to every return (P9S-F).
    SPL_SCOPE(cb_flush);
    const std::shared_ptr<const metadb_handle_list> changedTracks = std::move(g_changedTracks);
    g_changedTracks.reset();
    // Queued before on_quit, running after it. A refresh could start new workers.
    if (simplaylist::hostIsShuttingDown()) return;
    NSArray<SimPlaylistController *> *panels = copyControllers();
    if (panels.count == 0) return;
    // Once a flush, ahead of every panel's refresh and lookup of the changed tracks, as each panel's
    // handler marked them ahead of its own before. a = how many events of that kind this flush took; h_metadb's a is the
    // tracks in all its notes, and b the notes. The h_* item marks count the panels' own callback's notes, the bound
    // callback's are b_edits (D207, flushMarkCounts).
    [[maybe_unused]] const simplaylist::FlushMarkCounts marks = simplaylist::flushMarkCounts(*changes);
    if (marks.added > 0) SPL_MARK(h_added, (int32_t)marks.added);
    if (marks.removed > 0) SPL_MARK(h_removed, (int32_t)marks.removed);
    if (marks.reordered > 0) SPL_MARK(h_reordered, (int32_t)marks.reordered);
    if (marks.modified > 0) SPL_MARK(h_modified, (int32_t)marks.modified);
    if (marks.boundEdits > 0) SPL_MARK(b_edits, (int32_t)marks.boundEdits);
    if (changedTracks) SPL_MARK(h_metadb, (int32_t)changedTracks->get_count(), (int32_t)changes->trackChanges);
    // The metadb's tracks as Core sees them, made once for every panel: never changed once made, so they can share it
    // (only the sets mergeChangedTracks makes grow in place).
    const simplaylist::ChangedTracksPtr changed =
        changedTracks ? simplaylist::makeChangedTracks(changedTracks) : nullptr;
    for (SimPlaylistController *c in panels) {
        // The same changes for every panel, and one failing panel doesn't stop the others.
        simplaylist::runGuarded("Callback handler", ^{
            [c applyPlaylistChanges:changes changedTracks:changed];
        });
    }
}

void SimPlaylistCallbackManager::onSelectionChanged() {
    const std::optional<simplaylist::PlaylistRef> ref = activeRefForBoundPanels();
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleSelectionChangedInPlaylist:ref bound:NO];
    });
}

void SimPlaylistCallbackManager::onFocusChanged(t_size from, t_size to) {
    NSInteger f = (from == SIZE_MAX) ? -1 : from;
    NSInteger t = (to == SIZE_MAX) ? -1 : to;
    const std::optional<simplaylist::PlaylistRef> ref = activeRefForBoundPanels();
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleFocusChanged:f to:t inPlaylist:ref bound:NO];
    });
}

void SimPlaylistCallbackManager::onBoundSelectionChanged(const simplaylist::PlaylistRef &ref) {
    const std::optional<simplaylist::PlaylistRef> captured = ref;
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleSelectionChangedInPlaylist:captured bound:YES];
    });
}

void SimPlaylistCallbackManager::onBoundFocusChanged(const simplaylist::PlaylistRef &ref, t_size from, t_size to) {
    NSInteger f = (from == SIZE_MAX) ? -1 : from;
    NSInteger t = (to == SIZE_MAX) ? -1 : to;
    const std::optional<simplaylist::PlaylistRef> captured = ref;
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleFocusChanged:f to:t inPlaylist:captured bound:YES];
    });
}

void SimPlaylistCallbackManager::onBoundRenamed(const simplaylist::PlaylistRef &ref) {
    const simplaylist::PlaylistRef captured = ref;
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaylistRenamed:captured];
    });
}

void SimPlaylistCallbackManager::onPlaybackNewTrack(metadb_handle_ptr track) {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaybackNewTrack];
    });
}

void SimPlaylistCallbackManager::onPlaybackStopped() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaybackStopped];
    });
}

void SimPlaylistCallbackManager::onQueueChanged() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleQueueChanged];
    });
}

// Convenience functions
void SimPlaylistCallbackManager_registerController(SimPlaylistController* controller) {
    SimPlaylistCallbackManager::instance().registerController(controller);
}

void SimPlaylistCallbackManager_unregisterController(SimPlaylistController* controller) {
    SimPlaylistCallbackManager::instance().unregisterController(controller);
}

NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_controllers() {
    return copyControllers();
}

#if SIMPLAYLIST_PROBE
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_probeControllers() {
    return copyControllers();
}
#endif

// Playlist callback implementation - created at runtime, not static init
class simplaylist_playlist_callback : public playlist_callback_single_impl_base {
public:
    simplaylist_playlist_callback() : playlist_callback_single_impl_base(
        flag_on_items_added |
        flag_on_items_removed |
        flag_on_items_reordered |
        flag_on_items_selection_change |
        flag_on_item_focus_change |
        flag_on_items_modified |
        flag_on_items_replaced |
        flag_on_playlist_switch
    ) {}

    void on_items_added(t_size base, metadb_handle_list_cref data, const bit_array& selection) override {
        SimPlaylistCallbackManager::instance().onItemsAdded(base, data.get_count());
    }

    void on_items_removed(const bit_array& mask, t_size old_count, t_size new_count) override {
        SimPlaylistCallbackManager::instance().onItemsRemoved(mask, old_count, new_count);
    }

    void on_items_reordered(const t_size* order, t_size count) override {
        SimPlaylistCallbackManager::instance().onItemsReordered(order, count);
    }

    void on_items_selection_change(const bit_array& affected, const bit_array& state) override {
        SimPlaylistCallbackManager::instance().onSelectionChanged();
    }

    void on_item_focus_change(t_size from, t_size to) override {
        SimPlaylistCallbackManager::instance().onFocusChanged(from, to);
    }

    void on_items_modified(const bit_array& mask) override {
        SimPlaylistCallbackManager::instance().onItemsModified(mask);
    }

    // Other tracks in the same places: a modify, as far as groups go, that ends a header sort's mark (P9-D14).
    void on_items_replaced(const bit_array& mask,
                           const pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry>& data) override {
        SimPlaylistCallbackManager::instance().onItemsReplaced(mask);
    }

    void on_playlist_switch() override {
        SPL_MARK(cb_switch);
        SimPlaylistCallbackManager::instance().onPlaylistSwitched();
    }
};

// Pointer - created in on_init, destroyed in on_quit
static simplaylist_playlist_callback* g_playlist_callback = nullptr;

// Metadb IO callback — fires whenever foobar2000 reads/updates tags for any
// metadb_handle, including background reads on first playback of a previously
// unanalyzed file. Uses metadb_io_callback_dynamic_impl_base which auto-
// registers in its constructor and unregisters in the destructor.
class simplaylist_metadb_callback : public metadb_io_callback_dynamic_impl_base {
public:
    void on_changed_sorted(metadb_handle_list_cref items, bool fromhook) override {
        SPL_BEGIN(metadb_cb);
        // Before anything, whatever the tracks and whether or not a panel exists: no layout put before this is
        // clean after it (S21). From a display hook too, as what a title formats to is what detection reads.
        simplaylist::advanceMetadbEpoch();
        // With fromhook the file is as it was, and only what a title formats to has changed. First, as
        // what's in memory outlives every panel.
        if (!fromhook) [AlbumArtCache tracksDidChange:items];
        if (!hasControllers()) {  // skip the list copy when no panel exists
            SPL_END(metadb_cb, (int32_t)items.get_count(), fromhook ? 1 : 0, 0);
            return;
        }
        SimPlaylistCallbackManager::instance().onMetadbChanged(items);
        SPL_END(metadb_cb, (int32_t)items.get_count(), fromhook ? 1 : 0, 1);
    }
};
static simplaylist_metadb_callback* g_metadb_callback = nullptr;

// Watches the *set* of playlists, and since S21 every playlist's items.
//
// The controller holds its playlist by ref, so numbers shifting costs it nothing. What it needs
// from these is the case where another playlist has become active: creating and activating, or
// removing the active one, fires one of these before the switch.
//
// on_playlist_created fires for creation, on_playlists_removed for deletion (after the fact) and
// on_playlists_reorder for drag-reordered tabs.
//
// Dirty marks (speed design 8.5): an item event on any playlist marks it in the layout cache, so a switch
// back takes its entry as clean only if nothing has changed the list since the read its put went by.
// The active playlist too, which the design left out: its panels put what they make of the change, from a
// read after it, and that clears the mark, but a switch, a quit or a panel closing before a span or
// validation lands leaves what's stored from before the change, and so does a flush that is also a switch
// (S20). The same events the panels' own callback notes, with on_items_removing left out, as
// on_items_removed follows it. on_items_modified_fromplayback isn't one: it's a stream's dynamic info,
// which detection doesn't read. Added, removed and replaced items move the playlist's set mark too (S43).
class simplaylist_playlist_set_callback : public playlist_callback_impl_base {
public:
    simplaylist_playlist_set_callback() : playlist_callback_impl_base(
        flag_on_playlist_created |
        flag_on_playlists_reorder |
        flag_on_playlists_removed |
        flag_on_items_added |
        flag_on_items_reordered |
        flag_on_items_removed |
        flag_on_items_modified |
        flag_on_items_replaced
    ) {}

    void on_items_added(t_size p_playlist, t_size p_start, metadb_handle_list_cref p_data, const bit_array& p_selection) override {
        simplaylist::markPlaylistItems(p_playlist);
        simplaylist::noteBrowserContent();
    }

    void on_items_reordered(t_size p_playlist, const t_size* p_order, t_size p_count) override {
        simplaylist::markLayoutDirty(p_playlist);
        simplaylist::noteBrowserContent();
    }

    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        simplaylist::markPlaylistItems(p_playlist);
        simplaylist::noteBrowserContent();
    }

    void on_items_modified(t_size p_playlist, const bit_array& p_mask) override {
        simplaylist::markLayoutDirty(p_playlist);
    }

    void on_items_replaced(t_size p_playlist, const bit_array& p_mask, const pfc::list_base_const_t<t_on_items_replaced_entry>& p_data) override {
        simplaylist::markPlaylistItems(p_playlist);
        simplaylist::noteBrowserContent();
    }

    void on_playlist_created(t_size p_index, const char* p_name, t_size p_name_len) override {
        SimPlaylistCallbackManager::instance().onPlaylistSetChanged();
        simplaylist::noteBrowserContent();
    }

    void on_playlists_reorder(const t_size* p_order, t_size p_count) override {
        SimPlaylistCallbackManager::instance().onPlaylistSetChanged();
    }

    void on_playlists_removed(const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        SimPlaylistCallbackManager::instance().onPlaylistSetChanged();
        simplaylist::noteBrowserContent();
    }
};

static simplaylist_playlist_set_callback* g_playlist_set_callback = nullptr;

// The playlist a bound callback event is about, if a bound panel shows it and it isn't the active one: the active
// playlist's events are the panels' own callback's, so none is heard twice. Reads only.
static std::optional<simplaylist::PlaylistRef> boundRefOf(t_size playlist) {
    if (playlist == playlist_manager::get()->get_active_playlist()) return std::nullopt;
    const std::optional<simplaylist::PlaylistRef> ref = simplaylist::SdkPlaylistHost().refAt(playlist);
    if (!ref) return std::nullopt;
    const auto &panels = watchedPlaylists().panels;
    return panels.find(*ref) != panels.end() ? ref : std::nullopt;
}

// The playlists bound panels show (D207, p7-design 3.2), while another one is active. Their item events are noted for
// the next flush, flagged bound, as the panels' own callback notes the active playlist's, in the same accumulator, so a
// turn's events keep their order when a watched playlist becomes active; the flush counts them in b_edits and in no h_*
// mark. Their selection and focus changes go to every panel, marked bound, through the same flush-first fan-out, and
// only a bound panel showing that playlist takes them (PlaylistViewportSession::takesChangeIn). A rename of a watched
// playlist goes to every panel too, the active one's included, as the panels' own callback hears none, and only a band
// on that playlist reads its name again (W7, -[SimPlaylistController handlePlaylistRenamed:]). Only reads inside, as the
// SDK asks of every playlist callback (playlist.h, playlist_callback). Made and deleted by setWatched, deleted in
// shutdownCallbacks: no bound panel showing a playlist, no callback.
class simplaylist_bound_playlist_callback : public playlist_callback_impl_base {
public:
    simplaylist_bound_playlist_callback() : playlist_callback_impl_base(
        flag_on_items_added |
        flag_on_items_reordered |
        flag_on_items_removed |
        flag_on_items_modified |
        flag_on_items_replaced |
        flag_on_items_selection_change |
        flag_on_item_focus_change |
        flag_on_playlist_renamed
    ) {}

    void on_items_added(t_size p_playlist, t_size p_start, metadb_handle_list_cref p_data, const bit_array& p_selection) override {
        const std::optional<simplaylist::PlaylistRef> ref = boundRefOf(p_playlist);
        if (!ref) return;
        const t_size count = p_data.get_count();
        const t_size now = playlist_manager::get()->playlist_get_item_count(p_playlist);
        g_changes.noteInserted(*ref, p_start, count, now >= count ? now - count : 0, true);
    }

    void on_items_reordered(t_size p_playlist, const t_size* p_order, t_size p_count) override {
        const std::optional<simplaylist::PlaylistRef> ref = boundRefOf(p_playlist);
        if (!ref) return;
        g_changes.noteReordered(*ref, simplaylist::reorderedSpan(p_order, p_count), p_count, true);
    }

    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        const std::optional<simplaylist::PlaylistRef> ref = boundRefOf(p_playlist);
        if (!ref) return;
        g_changes.noteRemoved(*ref, rangesOf(p_mask, p_old_count), p_old_count, p_new_count, true);
    }

    void on_items_modified(t_size p_playlist, const bit_array& p_mask) override {
        noteModified(p_playlist, p_mask);
    }

    // Other tracks in the same places: a modify, as far as groups go, as the panels' own callback takes it.
    void on_items_replaced(t_size p_playlist, const bit_array& p_mask, const pfc::list_base_const_t<t_on_items_replaced_entry>& p_data) override {
        noteModified(p_playlist, p_mask, true);
    }

    void on_items_selection_change(t_size p_playlist, const bit_array& p_affected, const bit_array& p_state) override {
        const std::optional<simplaylist::PlaylistRef> ref = boundRefOf(p_playlist);
        if (ref) SimPlaylistCallbackManager::instance().onBoundSelectionChanged(*ref);
    }

    void on_item_focus_change(t_size p_playlist, t_size p_from, t_size p_to) override {
        const std::optional<simplaylist::PlaylistRef> ref = boundRefOf(p_playlist);
        if (ref) SimPlaylistCallbackManager::instance().onBoundFocusChanged(*ref, p_from, p_to);
    }

    // Whichever playlist is active: the name is read again on main, not taken from here.
    void on_playlist_renamed(t_size p_index, const char *p_new_name, t_size p_new_name_len) override {
        const std::optional<simplaylist::PlaylistRef> ref = simplaylist::SdkPlaylistHost().refAt(p_index);
        if (ref && SimPlaylistCallbackManager::instance().isWatched(*ref)) {
            SimPlaylistCallbackManager::instance().onBoundRenamed(*ref);
        }
    }

private:
    // replaced: on_items_replaced's, whose delta says its tracks moved (P9-D14).
    static void noteModified(t_size playlist, const bit_array &mask, bool replaced = false) {
        const std::optional<simplaylist::PlaylistRef> ref = boundRefOf(playlist);
        if (!ref) return;
        const t_size count = playlist_manager::get()->playlist_get_item_count(playlist);
        if (replaced) {
            g_changes.noteReplaced(*ref, rangesOf(mask, count), count, true);
        } else {
            g_changes.noteModified(*ref, rangesOf(mask, count), count, true);
        }
    }
};

void SimPlaylistCallbackManager::setWatched(SimPlaylistController *controller,
                                            const std::optional<simplaylist::PlaylistRef> &ref) {
    WatchedPlaylists &watched = watchedPlaylists();
    const void *panel = (__bridge const void *)controller;
    const auto held = watched.byPanel.find(panel);
    if (held != watched.byPanel.end()) {
        if (ref && held->second == *ref) return;
        const auto shown = watched.panels.find(held->second);
        if (shown != watched.panels.end() && --shown->second == 0) watched.panels.erase(shown);
        watched.byPanel.erase(held);
    }
    // Once on_quit has begun nothing new is watched: shutdownCallbacks has deleted the callback, or is about to.
    if (ref && !simplaylist::hostIsShuttingDown()) {
        watched.byPanel.emplace(panel, *ref);
        watched.panels[*ref]++;
    }
    if (!watched.panels.empty() && !g_bound_playlist_callback) {
        g_bound_playlist_callback = new simplaylist_bound_playlist_callback();
    } else if (watched.panels.empty() && g_bound_playlist_callback) {
        delete g_bound_playlist_callback;
        g_bound_playlist_callback = nullptr;
    }
}

bool SimPlaylistCallbackManager::isWatched(const simplaylist::PlaylistRef &ref) const {
    const auto &panels = watchedPlaylists().panels;
    return panels.find(ref) != panels.end();
}

void SimPlaylistCallbackManager::onPlaylistSetChanged() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaylistSetChanged];
    });
    // As for a switch: the status pill's rule after the panels' handlers, nothing queued with no status provider.
    simplaylistStatusQueuePanelsChanged();
}

void SimPlaylistCallbackManager::initCallbacks() {
    if (!g_playlist_callback) {
        g_playlist_callback = new simplaylist_playlist_callback();
    }
    if (!g_metadb_callback) {
        g_metadb_callback = new simplaylist_metadb_callback();
    }
    simplaylist::startPlayingPlaylistGuard();
    if (!g_playlist_set_callback) {
        g_playlist_set_callback = new simplaylist_playlist_set_callback();
    }
    simplaylist::startLibrarySelectionSort();
    simplaylist::startFinderOpenPolicy();
    // Its work is one main-queue hop later, after every on_init, the probe's pin among them (D230).
    simplaylist::startPlayRouter();
    // The jl.playlist.kinds reader, the same way: its notify and first read a hop later (display-profiles design A.6).
    simplaylist::startPlaylistKinds();
}

void SimPlaylistCallbackManager::onShutdown() {
    // Save each panel's position before shutdown. Layouts follow in flushLayoutCacheForQuit.
    // Must run on main thread (accesses UI state), and we're already on main in on_quit.
    for (SimPlaylistController *c in copyControllers()) {
        // Runs during on_quit; a throw here would abort the host's shutdown and
        // cost every remaining panel its position.
        try {
            // Like the position: a Ctrl+scroll's width waits 0.3 s for its end, which quitting
            // would skip. A plain config write, with no post: a post's handlers could start
            // workers, and the gate has closed.
            [c storeColumnGestureForQuit];
            [c persistPositionForQuit];
        } catch (const std::exception &e) {
            FB2K_console_formatter() << "[SimPlaylist] Save on shutdown failed: " << e.what();
        } catch (...) {
            FB2K_console_formatter() << "[SimPlaylist] Save on shutdown failed";
        }
        // Outside the try: a failed save must not leave detection running.
        [c cancelGroupDetection];
        [c releaseTracksForQuit];
    }
}

// How long on_quit waits for workers. The wait ends when the last one is out, so a quit
// with nothing out pays nothing. A worker that polls gets out in a host call's time, and
// a settled panel can have a recheck in the host for about 18 s after new covers come
// into view, 36 s after a tag edit, at 143 ms a call on average and up to 547 ms at p90.
// This covers those calls. Only a call that ignores its abort on a slow mount reaches it.
static const std::chrono::milliseconds kWorkerDrainTimeout{1000};

void SimPlaylistCallbackManager::shutdownCallbacks() {
    // Before anything else, the play router: its lock comes off the Browser and no hop of its runs from here on (K8).
    simplaylist::stopPlayRouter();
    // And the kinds reader: its notify goes, and nothing re-reads or posts from here on.
    simplaylist::stopPlaylistKinds();
    // Then: nothing started from here on reaches the host from a worker. The saves
    // in onShutdown are synchronous and don't go through the gate.
    auto &gate = simplaylist::hostShutdownGate();
    gate.beginShutdown();
    SPL_MARK(gate_closed);
    // Every header sort whose order is out is aborted, so the wait below isn't its timeout (p9-design N3): its abort goes
    // off main, as the art loads' does just below, and its answer finds the gate closed.
    simplaylist::stopHeaderSortsForQuit();
    // Every search session's tasks are cancelled, then Local's searches and builds are aborted and its callbacks go; no
    // search sink or Local hop does anything from here on (unified-search design 5.5).
    simplaylist::search::stopSearchForQuit();
    // The welcome sheet, if it's up, ends as Closed with nothing written, and nothing more is shown (p8-design 4.1, Z5).
    simplaylist::stopWelcome();
    // The status line host: its popover closes, it unregisters from its providers and drops them, and no provider is
    // called from here on (p9s-design S5).
    simplaylistStopStatusForQuit();
    [AlbumArtCache stopLoadsForHostShutdown];
    // Its build sees the flag at its next chunk, and nothing more is looked at.
    simplaylist::stopBackgroundBuilderForQuit();
    onShutdown();
    // Writes already queued hold places in the gate, and this waits for them first. It costs
    // its own timeout, at most, on a disk that has stopped answering.
    simplaylist::flushLayoutCacheForQuit();
    simplaylist::stopPlayingPlaylistGuard();
    delete g_playlist_set_callback;
    g_playlist_set_callback = nullptr;
    simplaylist::stopLibrarySelectionSort();
    simplaylist::stopFinderOpenPolicy();
    delete g_playlist_callback;
    g_playlist_callback = nullptr;
    // The bound panels' callback with the panels' own, and what it watched: a panel let go of later has no watch left,
    // and setWatched makes nothing from here on.
    delete g_bound_playlist_callback;
    g_bound_playlist_callback = nullptr;
    watchedPlaylists().byPanel.clear();
    watchedPlaylists().panels.clear();
    delete g_metadb_callback;
    g_metadb_callback = nullptr;
    // With the callbacks gone nothing more is noted. A hop still queued finds nothing, and the
    // handles go now, on main, not at exit.
    g_changes.take();
    g_changedTracks.reset();

    // Last. No worker waits for main: their hops are all dispatch_async, and a hop
    // holds no place in the gate. If a host call does wait for main inside, this
    // costs the timeout and no more. A worker still in after that leaks what its
    // GateHeld holds instead of releasing it into exit().
    SPL_BEGIN(quit_wait);
    const size_t stillRunning = gate.waitForDrain(kWorkerDrainTimeout);
    SPL_END(quit_wait, (int32_t)stillRunning);
#if SIMPLAYLIST_PROBE
    // The probe's own on_quit writes its last events, and the host decides which of the two
    // comes first. This way the wait reaches the file either way.
    spl_probe::flush(nullptr);
#endif
    if (stillRunning > 0) {
        FB2K_console_formatter() << "[SimPlaylist] " << (unsigned)stillRunning
                                 << " background task(s) still running at quit";
    }
}

// Playback callback implementation
class simplaylist_playback_callback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_starting | flag_on_playback_new_track | flag_on_playback_stop;
    }

    // A playback start and a new track are when the decoder opens and fills its buffer: the background builder
    // pauses then, and for a few seconds after (N1).
    void on_playback_starting(play_control::t_track_command cmd, bool paused) override {
        simplaylist::backgroundBuilderNoteActivity();
    }

    void on_playback_new_track(metadb_handle_ptr track) override {
        simplaylist::backgroundBuilderNoteActivity();
        SimPlaylistCallbackManager::instance().onPlaybackNewTrack(track);
    }

    void on_playback_stop(play_control::t_stop_reason reason) override {
        SimPlaylistCallbackManager::instance().onPlaybackStopped();
    }

    // Unused callbacks
    void on_playback_seek(double time) override {}
    void on_playback_pause(bool paused) override {}
    void on_playback_edited(metadb_handle_ptr track) override {}
    void on_playback_dynamic_info(const file_info& info) override {}
    void on_playback_dynamic_info_track(const file_info& info) override {}
    void on_playback_time(double time) override {}
    void on_volume_change(float newVal) override {}
};

FB2K_SERVICE_FACTORY(simplaylist_playback_callback);

// Playback queue callback - notifies when queue contents change
class simplaylist_queue_callback : public playback_queue_callback {
public:
    void on_changed(t_change_origin origin) override {
        SimPlaylistCallbackManager::instance().onQueueChanged();
    }
};

FB2K_SERVICE_FACTORY(simplaylist_queue_callback);
