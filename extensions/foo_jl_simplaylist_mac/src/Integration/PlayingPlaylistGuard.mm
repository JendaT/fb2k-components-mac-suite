//
//  PlayingPlaylistGuard.mm
//  foo_simplaylist_mac
//
//  See PlayingPlaylistGuard.h. Moved from PlaylistCallbacks.mm.
//

#include "PlayingPlaylistGuard.h"

#include "../fb2k_sdk.h"
#import <Foundation/Foundation.h>
#import "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlayingGuardDecision.h"
#include "../Core/CoreNames.h"
#include "PlayRouterService.h"

#include <atomic>
#include <optional>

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
//
// With Browsing on (p7-design D217), continuation pointed at Now Playing is left
// alone: a Play from the Browser copies it there and starts it, so for a moment
// the old track still plays elsewhere while continuation already goes to Now
// Playing. Now Playing is the play router's resolved owner (K15): a playlist that
// only carries the role tag, a user's duplicate, is guarded as any other. The
// role is read only for a redirect the guard would undo, and Browsing is a cached
// flag, so with Browsing off (every install: Browsing is built but hidden, D250) nothing more is read.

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
        const bool hasLocation = pm->get_playing_item_location(&itemPlaylist, &itemIndex);
        t_size playingPlaylist = pm->get_playing_playlist();
        simplaylist::PlayingGuardInput input{hasLocation, itemPlaylist, playingPlaylist, pm->get_playlist_count()};
        // D217: a read of the router's roles, only for a redirect it would undo and only with Browsing on.
        if (simplaylist::playingGuardTarget(input) && simplaylist::browsingOn()) {
            input.playingIsNowPlaying = simplaylist::roleOfIndex(playingPlaylist) == jl_router::Role::NowPlaying;
        }
        const std::optional<size_t> target = simplaylist::playingGuardTarget(input);
        if (!target) return;

        pfc::string8 thief = "<none>";
        if (playingPlaylist < pm->get_playlist_count()) {
            pm->playlist_get_name(playingPlaylist, thief);
        }
        pm->set_playing_playlist(*target);
        pfc::string8 restored;
        pm->playlist_get_name(*target, restored);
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

// Watches all playlists (unlike PlaylistCallbacks.mm's simplaylist_playlist_callback, which is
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

namespace simplaylist {

void startPlayingPlaylistGuard() {
    if (!g_playing_playlist_guard) {
        g_playing_playlist_guard = new simplaylist_playing_playlist_guard();
    }
    g_playingGuardActive = true;
    if (!g_playingGuardTimer) {
        g_playingGuardTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                              repeats:YES
                                                                block:^(NSTimer* timer) {
            runPlayingPlaylistGuardCheck();
        }];
        // The check tolerates jitter: a tick with nothing to restore reads the
        // playing location, the playing playlist and the playlist count, and
        // playingGuardTarget finds no target, so it writes nothing (none of it
        // when the option is off); let the system coalesce wakeups.
        g_playingGuardTimer.tolerance = 0.5;
    }
}

void stopPlayingPlaylistGuard() {
    g_playingGuardActive = false;
    [g_playingGuardTimer invalidate];
    g_playingGuardTimer = nil;
    delete g_playing_playlist_guard;
    g_playing_playlist_guard = nullptr;
}

}  // namespace simplaylist
