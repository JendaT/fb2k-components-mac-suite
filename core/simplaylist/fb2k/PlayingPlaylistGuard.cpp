//
//  PlayingPlaylistGuard.cpp
//  foo_simplaylist_mac
//
//  foobar2000 tracks the "active playlist" (shown in the UI) and the "playing playlist" (where the next track comes from
//  when the current one ends) independently. On the Mac, browsing a library viewer (ReFacets) mirrors the selection into a
//  hidden playlist and redirects the playing playlist to it, so finishing a track jumps playback to the browsed selection.
//  There is no SDK callback for playing-playlist changes, but the redirect is detectable: get_playing_item_location()
//  still reports the playlist the current track is actually playing from. When it disagrees with get_playing_playlist(),
//  point continuation back. See docs/playing-playlist-guard.md.
//
//  set_playing_playlist must not be called from inside a playlist callback (callbacks may only read playlist state), so
//  checks wait for the next turn of main. All playlists are watched, so a check follows the hidden playlist being
//  rewritten. A slow timer backstops redirects that don't touch playlist contents (e.g. re-clicking the same ReFacets
//  selection).
//
//  With Browsing on (p7-design D217), continuation pointed at Now Playing is left alone: a Play from the Browser copies it
//  there and starts it, so for a moment the old track still plays elsewhere while continuation already goes to Now
//  Playing. Now Playing is the play router's resolved owner (K15): a playlist that only carries the role tag, a user's
//  duplicate, is guarded as any other.
//

#include "PlayingPlaylistGuard.h"

#include "simplaylist/PlayingGuardDecision.h"
#include "simplaylist/SettingsReader.h"

JL_COMPONENT_BEGIN(simplaylist)

PlayingPlaylistGuard::PlayingPlaylistGuard(Executor &executor, SettingsStore &settings,
                                           std::function<bool(t_size playlist)> isNowPlaying, RunAround around)
    : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_replaced), settings_(settings),
      isNowPlaying_(std::move(isNowPlaying)),
      hop_(executor, [this, around] { around([this] { check(); }); }),
      // Half a second late is fine: a tick with nothing to restore reads the playing location, the playing playlist and the
      // playlist count, and writes nothing (none of it when the option is off).
      timer_(executor.every(
          Millis(2000), Millis(500), [this, around] { around([this] { check(); }); }, WhileTracking::Wait)) {}

void PlayingPlaylistGuard::check() {
    // The config first: this runs every 2 s, so playback and playlists aren't touched when the option is off.
    if (!readKeepPlayingPlaylist(settings_)) return;
    // Nothing above here on the stack catches: an exception would end the host instead of skipping one check.
    try {
        auto pm = playlist_manager::get();
        t_size itemPlaylist = SIZE_MAX, itemIndex = SIZE_MAX;
        const bool hasLocation = pm->get_playing_item_location(&itemPlaylist, &itemIndex);
        const t_size playingPlaylist = pm->get_playing_playlist();
        PlayingGuardInput input{hasLocation, itemPlaylist, playingPlaylist, pm->get_playlist_count()};
        if (playingGuardTarget(input)) input.playingIsNowPlaying = isNowPlaying_(playingPlaylist);
        const std::optional<size_t> target = playingGuardTarget(input);
        if (!target) return;

        pfc::string8 thief = "<none>";
        if (playingPlaylist < pm->get_playlist_count()) pm->playlist_get_name(playingPlaylist, thief);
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

void PlayingPlaylistGuard::on_items_added(t_size, t_size, metadb_handle_list_cref, const bit_array &) {
    hop_.ask();
}

void PlayingPlaylistGuard::on_items_removed(t_size, const bit_array &, t_size, t_size) {
    hop_.ask();
}

void PlayingPlaylistGuard::on_items_replaced(t_size, const bit_array &,
                                             const pfc::list_base_const_t<t_on_items_replaced_entry> &) {
    hop_.ask();
}

JL_COMPONENT_END
