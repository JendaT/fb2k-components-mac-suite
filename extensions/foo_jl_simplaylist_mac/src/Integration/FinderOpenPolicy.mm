//
//  FinderOpenPolicy.mm
//  foo_simplaylist_mac
//
//  See FinderOpenPolicy.h. Moved from PlaylistCallbacks.mm.
//

#include "FinderOpenPolicy.h"

#include "../fb2k_sdk.h"
#import "../Core/ConfigHelper.h"
#include "simplaylist/FinderOpenDetector.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistActionPlan.h"
#include "../Core/CoreNames.h"
#include "PlayRouterService.h"
#include "SdkPlaylistHost.h"

#include <atomic>
#include <memory>
#include <string>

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
//
// With Browsing on (p7-design D217), a clear of a role playlist never reaches
// the detector: the play router fills the Browser and Now Playing with a clear
// and an add, the same shape as a Finder open, and the override would undo a
// Play or a Show and move its tracks elsewhere. A role playlist is the router's
// resolved owner (K15), so a user's duplicate that carries the tag keeps the
// override like any playlist. Browsing is a cached flag: with it off the role
// is never read.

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
        if (!simplaylist::lockAllows(simplaylist::lockMaskAt(playlist), simplaylist::LockFilter::Add)) {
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
        if (!undoAvailable &&
            !simplaylist::lockAllows(simplaylist::lockMaskAt(playlist), simplaylist::LockFilter::Remove)) {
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
        if (!simplaylist::lockAllows(simplaylist::lockMaskAt(target), simplaylist::LockFilter::Add)) {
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

// Watches all playlists (unlike PlaylistCallbacks.mm's simplaylist_playlist_callback, which is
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
        // D217: reads only (the router's roles), and only with Browsing on.
        if (simplaylist::browsingOn()) {
            const jl_router::Role role = simplaylist::roleOfIndex(p_playlist);
            if (role != jl_router::Role::None) {
                SPL_MARK(finder_role_skip, (int32_t)role, (int32_t)p_playlist);
                return;
            }
        }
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

namespace simplaylist {

void startFinderOpenPolicy() {
    if (!g_finder_open_policy) {
        g_finder_open_policy = new simplaylist_finder_open_policy();
    }
    g_finderOpenPolicyActive = true;
}

void stopFinderOpenPolicy() {
    g_finderOpenPolicyActive = false;
    delete g_finder_open_policy;
    g_finder_open_policy = nullptr;
}

}  // namespace simplaylist
