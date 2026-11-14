//
//  PlaylistCallbacks.mm
//  foo_simplaylist_mac
//
//  Callback handlers for playlist and playback events
//

#import "PlaylistCallbacks.h"
#import "../UI/SimPlaylistController.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/ConfigHelper.h"
#include "BackgroundLayoutBuilder.h"
#include "LayoutCache.h"
#include "../Core/FinderOpenDetector.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/PlaylistChangeFlush.h"
#include "../Core/ShutdownGate.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif
#import <atomic>
#import <chrono>
#import <mutex>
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
    std::lock_guard<std::mutex> lock(g_controllersMutex);
    [g_controllers removeObject:controller];
}

void SimPlaylistCallbackManager::onPlaylistSwitched() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaylistSwitched];
    });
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
    const std::shared_ptr<const metadb_handle_list> changedTracks = std::move(g_changedTracks);
    g_changedTracks.reset();
    // Queued before on_quit, running after it. A refresh could start new workers.
    if (simplaylist::hostIsShuttingDown()) return;
    NSArray<SimPlaylistController *> *panels = copyControllers();
    if (panels.count == 0) return;
    // Once a flush, ahead of every panel's refresh and lookup of the changed tracks, as each panel's
    // handler marked them ahead of its own before. a = how many events of that kind this flush took; h_metadb's a is the
    // tracks in all its notes, and b the notes.
    if (changes->insertions > 0) SPL_MARK(h_added, (int32_t)changes->insertions);
    if (changes->removals > 0) SPL_MARK(h_removed, (int32_t)changes->removals);
    if (changes->reorders > 0) SPL_MARK(h_reordered, (int32_t)changes->reorders);
    if (changes->modifications > 0) SPL_MARK(h_modified, (int32_t)changes->modifications);
    if (changedTracks) SPL_MARK(h_metadb, (int32_t)changedTracks->get_count(), (int32_t)changes->trackChanges);
    for (SimPlaylistController *c in panels) {
        // The same changes for every panel, and one failing panel doesn't stop the others.
        simplaylist::runGuarded("Callback handler", ^{
            [c applyPlaylistChanges:changes changedTracks:changedTracks];
        });
    }
}

void SimPlaylistCallbackManager::onSelectionChanged() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleSelectionChanged];
    });
}

void SimPlaylistCallbackManager::onFocusChanged(t_size from, t_size to) {
    NSInteger f = (from == SIZE_MAX) ? -1 : from;
    NSInteger t = (to == SIZE_MAX) ? -1 : to;
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handleFocusChanged:f to:t];
    });
}

void SimPlaylistCallbackManager::onPlaybackNewTrack(metadb_handle_ptr track) {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaybackNewTrack:track];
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

    // Other tracks in the same places: a modify, as far as groups go.
    void on_items_replaced(const bit_array& mask,
                           const pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry>& data) override {
        SimPlaylistCallbackManager::instance().onItemsModified(mask);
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
        // Before anything, whatever the tracks and whether or not a panel exists: no layout put before this is
        // clean after it (S21). From a display hook too, as what a title formats to is what detection reads.
        simplaylist::advanceMetadbEpoch();
        // With fromhook the file is as it was, and only what a title formats to has changed. First, as
        // what's in memory outlives every panel.
        if (!fromhook) [AlbumArtCache tracksDidChange:items];
        if (!hasControllers()) return;  // skip the list copy when no panel exists
        SimPlaylistCallbackManager::instance().onMetadbChanged(items);
    }
};
static simplaylist_metadb_callback* g_metadb_callback = nullptr;

// Playing-playlist guard
//
// foobar2000 tracks the "active playlist" (shown in the UI) and the "playing
// playlist" (where the next track comes from when the current one ends)
// independently. On the Mac, browsing a library viewer (ReFacets) mirrors the
// selection into a hidden playlist and redirects the playing playlist to it,
// so finishing a track jumps playback to the browsed selection. There is no
// SDK callback for playing-playlist changes, but the redirect is detectable:
// get_playing_item_location() still reports the playlist the current track is
// actually playing from. When it disagrees with get_playing_playlist(), point
// continuation back. See docs/playing-playlist-guard.md.
//
// set_playing_playlist must not be called from inside a playlist callback
// (callbacks may only read playlist state), so checks are deferred to the
// main queue. A low-frequency timer backstops redirects that don't touch
// playlist contents (e.g. re-clicking the same ReFacets selection).

static std::atomic<bool> g_playingGuardActive{false};
static std::atomic<bool> g_playingGuardCheckPending{false};
static NSTimer* g_playingGuardTimer = nil;

static void runPlayingPlaylistGuardCheck() {
    if (!g_playingGuardActive) return;
    // From its timer, or a hop after any playlist's edit: what it says is the playing playlist redirected, which no
    // list operation does (SPL_CONSOLE_ASIDE).
    SPL_CONSOLE_ASIDE();
    // Cheap config check first — this runs from a 2 s repeating timer, so do
    // not touch the playback/playlist SDK state when the feature is disabled.
    if (!simplaylist_config::getConfigBool(simplaylist_config::kKeepPlayingPlaylist,
                                           simplaylist_config::kDefaultKeepPlayingPlaylist)) return;
    // Reached from an NSTimer block and from a main-queue block, neither of
    // which is exception-transparent: an escaping SDK exception would terminate
    // the host instead of skipping one check.
    try {
        auto pm = playlist_manager::get();
        t_size itemPlaylist = SIZE_MAX, itemIndex = SIZE_MAX;
        if (!pm->get_playing_item_location(&itemPlaylist, &itemIndex)) return;
        t_size playingPlaylist = pm->get_playing_playlist();
        if (playingPlaylist == itemPlaylist) return;
        if (itemPlaylist >= pm->get_playlist_count()) return;

        pfc::string8 thief = "<none>";
        if (playingPlaylist < pm->get_playlist_count()) {
            pm->playlist_get_name(playingPlaylist, thief);
        }
        pm->set_playing_playlist(itemPlaylist);
        pfc::string8 restored;
        pm->playlist_get_name(itemPlaylist, restored);
        FB2K_console_formatter() << "[SimPlaylist] Kept playback in \"" << restored
                                 << "\" (playing playlist was redirected to \"" << thief << "\")";
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Playing-playlist guard check failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Playing-playlist guard check failed";
    }
}

static void schedulePlayingPlaylistGuardCheck() {
    // Single test-and-set: a separate load + store lets two callbacks both see
    // false and schedule the check twice.
    bool expected = false;
    if (!g_playingGuardCheckPending.compare_exchange_strong(expected, true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_playingGuardCheckPending = false;
        runPlayingPlaylistGuardCheck();
    });
}

// Watches all playlists (unlike simplaylist_playlist_callback above, which is
// active-playlist only) so the check fires when the hidden selection-mirror
// playlist is rewritten during library browsing.
class simplaylist_playing_playlist_guard : public playlist_callback_impl_base {
public:
    simplaylist_playing_playlist_guard() : playlist_callback_impl_base(
        flag_on_items_added |
        flag_on_items_removed |
        flag_on_items_replaced
    ) {}

    void on_items_added(t_size p_playlist, t_size p_start, metadb_handle_list_cref p_data, const bit_array& p_selection) override {
        schedulePlayingPlaylistGuardCheck();
    }

    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        schedulePlayingPlaylistGuardCheck();
    }

    void on_items_replaced(t_size p_playlist, const bit_array& p_mask, const pfc::list_base_const_t<t_on_items_replaced_entry>& p_data) override {
        schedulePlayingPlaylistGuardCheck();
    }
};

static simplaylist_playing_playlist_guard* g_playing_playlist_guard = nullptr;

// Library selection sort
//
// ReFacets refills its hidden selection playlist in its own order (albums A-Z)
// on every click, so a sort made from the Sort menu lasts only until the next
// selection. With the option on, the playlist is re-sorted by the user's
// pattern each time its contents change. The SDK has no API that names the
// library viewer's playlist; the name below is the one the Mac host uses.
//
// The sort is deferred to the main queue (callbacks may only read playlist
// state) and coalesced, so a clear-then-add refill sorts once. It reorders
// items only, and on_items_reordered is not watched, so it cannot re-trigger
// itself.

static const char* const kLibrarySelectionPlaylistName = "Library Viewer Selection";
static std::atomic<bool> g_librarySortActive{false};
static std::atomic<bool> g_librarySortPending{false};

static bool isLibrarySelectionPlaylist(t_size playlist) {
    pfc::string8 name;
    if (!playlist_manager::get()->playlist_get_name(playlist, name)) return false;
    return stricmp_utf8(name, kLibrarySelectionPlaylistName) == 0;
}

static void runLibrarySelectionSort() {
    if (!g_librarySortActive) return;  // a block queued just before shutdown
    // A library viewer's refill brings it, never a list operation (SPL_CONSOLE_ASIDE).
    SPL_CONSOLE_ASIDE();
    if (!simplaylist_config::getConfigBool(simplaylist_config::kSortLibrarySelection,
                                           simplaylist_config::kDefaultSortLibrarySelection)) return;
    // Runs in a main-queue block, which is not exception-transparent.
    try {
        auto pm = playlist_manager::get();
        t_size playlist = pm->find_playlist(kLibrarySelectionPlaylistName);
        if (playlist == SIZE_MAX || pm->playlist_get_item_count(playlist) < 2) return;
        std::string pattern = simplaylist_config::getConfigString(
            simplaylist_config::kLibrarySelectionSortPattern,
            simplaylist_config::kDefaultLibrarySelectionSortPattern);
        if (pattern.empty()) return;
        pm->playlist_sort_by_format(playlist, pattern.c_str(), false);
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Library selection sort failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Library selection sort failed";
    }
}

static void scheduleLibrarySelectionSort(t_size playlist) {
    if (!isLibrarySelectionPlaylist(playlist)) return;
    bool expected = false;
    if (!g_librarySortPending.compare_exchange_strong(expected, true)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        g_librarySortPending = false;
        runLibrarySelectionSort();
    });
}

class simplaylist_library_selection_sorter : public playlist_callback_impl_base {
public:
    simplaylist_library_selection_sorter() : playlist_callback_impl_base(
        flag_on_items_added |
        flag_on_items_removed |
        flag_on_items_replaced
    ) {}

    void on_items_added(t_size p_playlist, t_size p_start, metadb_handle_list_cref p_data, const bit_array& p_selection) override {
        scheduleLibrarySelectionSort(p_playlist);
    }

    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        scheduleLibrarySelectionSort(p_playlist);
    }

    void on_items_replaced(t_size p_playlist, const bit_array& p_mask, const pfc::list_base_const_t<t_on_items_replaced_entry>& p_data) override {
        scheduleLibrarySelectionSort(p_playlist);
    }
};

static simplaylist_library_selection_sorter* g_library_selection_sorter = nullptr;

void SimPlaylistCallbackManager::sortLibrarySelection() {
    runLibrarySelectionSort();
}

// Finder-open override
//
// Opening files from Finder makes the host replace the active playlist: a clear
// to zero items, then an add at base 0. The user's preference can turn that into
// something else:
//   0 = default: do nothing, leave the replacement as-is.
//   1 = append to current: undo the replacement (restoring previous content) and
//       append the imported items to the end of the active playlist.
//   2 = send to named playlist: undo the replacement and add the imported items
//       to a configured target playlist (created on demand).
//
// This lives here and not in a panel so that one replacement runs one override,
// however many panels exist, including none: the preference is global. A second
// run would see the first one's result, and unwind more undo history, add
// another copy, or clear what was just restored.
//
// Every undo and redo raises the same clear and add, whatever edit it undoes, so
// the detector also takes the redo state on either side of them. Without that,
// Cmd+Z would run the override, which unwinds another undo step and adds tracks.
//
// Modifying a playlist isn't allowed inside its callbacks, so the override runs
// a hop later on the main queue. Its own events are suppressed during that run
// and for one more hop, as its playlist_undo_restore raises them too.

static simplaylist::FinderOpenDetector g_finderOpenDetector;
static std::atomic<bool> g_finderOpenPolicyActive{false};

static int64_t finderOpenBehavior() {
    return simplaylist_config::getConfigInt(simplaylist_config::kFinderOpenBehavior,
                                            simplaylist_config::kDefaultFinderOpenBehavior);
}

// Whether the playlist holds these tracks and nothing else, in this order.
static bool playlistHoldsExactly(t_size playlist, metadb_handle_list_cref handles) {
    metadb_handle_list current;
    playlist_manager::get()->playlist_get_all_items(playlist, current);
    const t_size count = current.get_count();
    if (count != handles.get_count()) return false;
    for (t_size i = 0; i < count; i++) {
        if (current[i] != handles[i]) return false;
    }
    return true;
}

static void applyFinderOpenOverride(const GUID &playlistGuid, int64_t behavior, metadb_handle_list_cref handles) {
    auto pm = playlist_manager::get();
    // The event is a hop old and undo history is about to be spent. Go on only if
    // the replaced playlist is still the active one and holds just what was added,
    // or an edit or a second replacement of the same size would be what gets undone.
    // By GUID, as its index may name another playlist by now.
    playlist_manager_v5::ptr pm5;
    t_size playlist = playlist_manager_v5::tryGet(pm5) ? pm5->find_playlist_by_guid(playlistGuid) : SIZE_MAX;
    if (playlist >= pm->get_playlist_count() || playlist != pm->get_active_playlist() ||
        !playlistHoldsExactly(playlist, handles)) {
        FB2K_console_formatter() << "[SimPlaylist] Finder-open override: the playlist changed before the override could run, leaving it as-is";
        SPL_MARK(finder_exit, spl_probe::finder_changed, (int32_t)behavior);
        return;
    }

    bool undoAvailable = pm->playlist_is_undo_available(playlist);

    if (behavior == 1) {
        // Append to current: requires undo to restore previous content
        if (!undoAvailable) {
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override (append): no undo available, leaving replacement as-is";
            SPL_MARK(finder_exit, spl_probe::finder_no_undo, (int32_t)behavior);
            return;
        }
        // Respect the add lock (as every drop handler does) before mutating
        if (pm->playlist_lock_is_present(playlist) &&
            (pm->playlist_lock_get_filter_mask(playlist) & playlist_lock::filter_add)) {
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override (append): playlist is locked for add, leaving replacement as-is";
            SPL_MARK(finder_exit, spl_probe::finder_locked, (int32_t)behavior, 0);
            return;
        }
        // The replacement is still in place if this fails (for example a locked
        // playlist), so appending would leave the tracks in it twice.
        if (!pm->playlist_undo_restore(playlist)) {
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override (append): undo failed, leaving replacement as-is";
            SPL_MARK(finder_exit, spl_probe::finder_undo_failed, (int32_t)behavior);
            return;
        }
        // After undo, append captured items at the end
        t_size endPos = pm->playlist_get_item_count(playlist);
        pfc::bit_array_false selectNone;
        pm->playlist_insert_items(playlist, endPos, handles, selectNone);
        SPL_MARK(finder_exit, spl_probe::finder_acted, (int32_t)behavior);
    } else if (behavior == 2) {
        // Send to named playlist
        // With no undo, only a clear takes the tracks out of the active playlist.
        // If its lock refuses that, adding to the target would leave them in both.
        // Checked before the target is looked up, which may create it.
        if (!undoAvailable && pm->playlist_lock_is_present(playlist) &&
            (pm->playlist_lock_get_filter_mask(playlist) & playlist_lock::filter_remove)) {
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override (send to playlist): no undo available and playlist is locked for removal, leaving replacement as-is";
            SPL_MARK(finder_exit, spl_probe::finder_locked, (int32_t)behavior, 0);
            return;
        }

        std::string targetName = simplaylist_config::getConfigString(
            simplaylist_config::kFinderOpenTargetPlaylist,
            simplaylist_config::kDefaultFinderOpenTargetPlaylist);
        if (targetName.empty()) {
            targetName = simplaylist_config::kDefaultFinderOpenTargetPlaylist;
        }

        // Find or create target playlist BEFORE touching the active playlist,
        // so a missing or add-locked target does not cost the restore.
        t_size target = pm->find_or_create_playlist(targetName.c_str(), pfc_infinite);
        if (target == SIZE_MAX) {
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override: could not find or create target playlist \"" << targetName.c_str() << "\"";
            SPL_MARK(finder_exit, spl_probe::finder_no_target, (int32_t)behavior);
            return;
        }
        // Respect the add lock (as every drop handler does) before mutating
        if (pm->playlist_lock_is_present(target) &&
            (pm->playlist_lock_get_filter_mask(target) & playlist_lock::filter_add)) {
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override: target playlist \"" << targetName.c_str() << "\" is locked for add, leaving replacement as-is";
            SPL_MARK(finder_exit, spl_probe::finder_locked, (int32_t)behavior, 1);
            return;
        }

        // Restore active playlist's previous content if possible
        if (undoAvailable) {
            // As above: on failure the replacement stays, so adding to the target
            // would leave the tracks in both playlists.
            if (!pm->playlist_undo_restore(playlist)) {
                FB2K_console_formatter() << "[SimPlaylist] Finder-open override (send to playlist): undo failed, leaving replacement as-is";
                SPL_MARK(finder_exit, spl_probe::finder_undo_failed, (int32_t)behavior);
                return;
            }
        } else {
            // No undo: clear the active playlist (user's previous content is lost).
            FB2K_console_formatter() << "[SimPlaylist] Finder-open override (send to playlist): no undo available, clearing active playlist";
            pm->playlist_clear(playlist);
        }
        t_size endPos = pm->playlist_get_item_count(target);
        pfc::bit_array_false selectNone;
        pm->playlist_insert_items(target, endPos, handles, selectNone);
        SPL_MARK(finder_exit, undoAvailable ? spl_probe::finder_acted : spl_probe::finder_cleared, (int32_t)behavior);
    }
}

static void runFinderOpenOverride(const GUID &playlistGuid, int64_t behavior, metadb_handle_list_cref handles) {
    if (!g_finderOpenPolicyActive) return;  // a block queued just before shutdown
    g_finderOpenDetector.setSuppressed(true);
    // Runs in a main-queue block, which is not exception-transparent.
    try {
        applyFinderOpenOverride(playlistGuid, behavior, handles);
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Finder-open override failed: " << e.what();
        SPL_MARK(finder_exit, spl_probe::finder_failed, (int32_t)behavior);
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Finder-open override failed";
        SPL_MARK(finder_exit, spl_probe::finder_failed, (int32_t)behavior);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        g_finderOpenDetector.setSuppressed(false);
    });
}

// Watches all playlists (unlike simplaylist_playlist_callback above, which is
// active-playlist only) so an add can be matched to the playlist that was
// cleared, whatever is active by then.
class simplaylist_finder_open_policy : public playlist_callback_impl_base {
public:
    simplaylist_finder_open_policy() : playlist_callback_impl_base(
        flag_on_items_added |
        flag_on_items_removing |
        flag_on_items_removed
    ) {}

    void on_items_removing(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        if (p_new_count != 0) return;
        // Before the clear, so there's no armed state to ask yet. Only a clear of the active
        // playlist with the override on can lead anywhere, and with no note a clear doesn't arm.
        auto pm = playlist_manager::get();
        if (p_playlist != pm->get_active_playlist() || finderOpenBehavior() == 0) return;
        g_finderOpenDetector.noteRemoving(p_playlist, pm->playlist_is_redo_available(p_playlist));
    }

    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        if (p_new_count != 0 || p_playlist != playlist_manager::get()->get_active_playlist()) return;
        g_finderOpenDetector.noteCleared(p_playlist);
        SPL_MARK(finder_arm, g_finderOpenDetector.isArmedFor(p_playlist) ? 1 : 0, (int32_t)p_playlist);
        // An add raised by the same host operation arrives before this block
        // runs; a later, unrelated add does not.
        dispatch_async(dispatch_get_main_queue(), ^{
            g_finderOpenDetector.disarm();
        });
    }

    void on_items_added(t_size p_playlist, t_size p_start, metadb_handle_list_cref p_data, const bit_array& p_selection) override {
        // First, as most adds have no clear before them, and in mode 0 none does.
        if (!g_finderOpenDetector.isArmedFor(p_playlist)) return;
        const bool redoAfter = playlist_manager::get()->playlist_is_redo_available(p_playlist);
        const bool detected = g_finderOpenDetector.noteAdded(p_playlist, p_start, p_data.get_count(), redoAfter);
        SPL_MARK(finder_detect, detected ? 1 : 0, (int32_t)p_start, (int32_t)p_data.get_count());
        if (!detected) return;
        int64_t behavior = finderOpenBehavior();
        if (behavior == 0) return;
        // Stays guid_null on a host without playlist_manager_v5 (since 2.0), which
        // then resolves to nothing, so the replacement stays as-is.
        GUID playlistGuid = pfc::guid_null;
        playlist_manager_v5::ptr pm5;
        if (playlist_manager_v5::tryGet(pm5)) {
            playlistGuid = pm5->playlist_get_guid(p_playlist);
        }
        auto handles = std::make_shared<metadb_handle_list>(p_data);
        dispatch_async(dispatch_get_main_queue(), ^{
            runFinderOpenOverride(playlistGuid, behavior, *handles);
        });
    }
};

static simplaylist_finder_open_policy* g_finder_open_policy = nullptr;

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
// which detection doesn't read.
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
        simplaylist::markLayoutDirty(p_playlist);
    }

    void on_items_reordered(t_size p_playlist, const t_size* p_order, t_size p_count) override {
        simplaylist::markLayoutDirty(p_playlist);
    }

    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        simplaylist::markLayoutDirty(p_playlist);
    }

    void on_items_modified(t_size p_playlist, const bit_array& p_mask) override {
        simplaylist::markLayoutDirty(p_playlist);
    }

    void on_items_replaced(t_size p_playlist, const bit_array& p_mask, const pfc::list_base_const_t<t_on_items_replaced_entry>& p_data) override {
        simplaylist::markLayoutDirty(p_playlist);
    }

    void on_playlist_created(t_size p_index, const char* p_name, t_size p_name_len) override {
        SimPlaylistCallbackManager::instance().onPlaylistSetChanged();
    }

    void on_playlists_reorder(const t_size* p_order, t_size p_count) override {
        SimPlaylistCallbackManager::instance().onPlaylistSetChanged();
    }

    void on_playlists_removed(const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {
        SimPlaylistCallbackManager::instance().onPlaylistSetChanged();
    }
};

static simplaylist_playlist_set_callback* g_playlist_set_callback = nullptr;

void SimPlaylistCallbackManager::onPlaylistSetChanged() {
    dispatchToControllers(^(SimPlaylistController *c) {
        [c handlePlaylistSetChanged];
    });
}

void SimPlaylistCallbackManager::initCallbacks() {
    if (!g_playlist_callback) {
        g_playlist_callback = new simplaylist_playlist_callback();
    }
    if (!g_metadb_callback) {
        g_metadb_callback = new simplaylist_metadb_callback();
    }
    if (!g_playing_playlist_guard) {
        g_playing_playlist_guard = new simplaylist_playing_playlist_guard();
    }
    if (!g_playlist_set_callback) {
        g_playlist_set_callback = new simplaylist_playlist_set_callback();
    }
    if (!g_library_selection_sorter) {
        g_library_selection_sorter = new simplaylist_library_selection_sorter();
    }
    if (!g_finder_open_policy) {
        g_finder_open_policy = new simplaylist_finder_open_policy();
    }
    g_finderOpenPolicyActive = true;
    g_librarySortActive = true;
    g_playingGuardActive = true;
    if (!g_playingGuardTimer) {
        g_playingGuardTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                              repeats:YES
                                                                block:^(NSTimer* timer) {
            runPlayingPlaylistGuardCheck();
        }];
        // The check tolerates jitter (get_playing_item_location early-out when
        // idle); let the system coalesce wakeups.
        g_playingGuardTimer.tolerance = 0.5;
    }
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
    // First: nothing started from here on reaches the host from a worker. The saves
    // in onShutdown are synchronous and don't go through the gate.
    auto &gate = simplaylist::hostShutdownGate();
    gate.beginShutdown();
    SPL_MARK(gate_closed);
    [AlbumArtCache stopLoadsForHostShutdown];
    // Its build sees the flag at its next chunk, and nothing more is looked at.
    simplaylist::stopBackgroundBuilderForQuit();
    onShutdown();
    // Writes already queued hold places in the gate, and this waits for them first. It costs
    // its own timeout, at most, on a disk that has stopped answering.
    simplaylist::flushLayoutCacheForQuit();
    g_finderOpenPolicyActive = false;
    g_librarySortActive = false;
    g_playingGuardActive = false;
    [g_playingGuardTimer invalidate];
    g_playingGuardTimer = nil;
    delete g_playing_playlist_guard;
    g_playing_playlist_guard = nullptr;
    delete g_playlist_set_callback;
    g_playlist_set_callback = nullptr;
    delete g_library_selection_sorter;
    g_library_selection_sorter = nullptr;
    delete g_finder_open_policy;
    g_finder_open_policy = nullptr;
    delete g_playlist_callback;
    g_playlist_callback = nullptr;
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
