//
//  PlayingPlaylistGuard.h
//  foo_simplaylist_mac
//
//  The playing-playlist guard: points continuation back to the playlist the current track plays from when something else, a
//  library viewer, redirects the playing playlist. One for the host, however many panels exist, including none. The
//  decision is simplaylist/PlayingGuardDecision.h. See docs/playing-playlist-guard.md.
//
//  Main thread.
//

#pragma once

#include "LibrarySelectionSort.h"

JL_COMPONENT_BEGIN(simplaylist)

// Watches while it lives, and checks every 2 s. A check still waiting when it goes doesn't run.
class PlayingPlaylistGuard : private playlist_callback_impl_base {
public:
    // isNowPlaying says if a playlist is the play router's Now Playing (D217). Asked only for a redirect the guard would
    // undo.
    PlayingPlaylistGuard(Executor &executor, SettingsStore &settings, std::function<bool(t_size playlist)> isNowPlaying,
                         RunAround around);

private:
    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref tracks, const bit_array &selection) override;
    void on_items_removed(t_size playlist, const bit_array &mask, t_size oldCount, t_size newCount) override;
    void on_items_replaced(t_size playlist, const bit_array &mask,
                           const pfc::list_base_const_t<t_on_items_replaced_entry> &tracks) override;
    void check();

    SettingsStore &settings_;
    const std::function<bool(t_size)> isNowPlaying_;
    MainHop hop_;
    TimerToken timer_;
};

JL_COMPONENT_END
