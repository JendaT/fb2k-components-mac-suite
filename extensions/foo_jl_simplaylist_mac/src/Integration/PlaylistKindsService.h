//
//  PlaylistKindsService.h
//  foo_simplaylist_mac
//
//  SimPlaylist's reader of jl.playlist.kinds (display-profiles design A.6, I4), and the reads a panel's kind needs
//  (A.2, I7). The key is the suite's contract, shared/jl_playlist_kinds.h; plorg writes its linked family, and
//  markSavedRadio the radio one (S50).
//
//  - Start: one main-queue hop after on_init, from SimPlaylistCallbackManager::initCallbacks, as the router starts (D230).
//    It logs jl_kinds::versionName() once, registers the configStore notify on the key and reads it.
//  - A panel that resolves a kind before that hop reads the key then (D19: every on_init, the probe's pins among them,
//    has run before any panel exists), so a linked playlist is right from its first draw.
//  - The key is read again at every playlist switch and on the browsing-changed event (refreshPlaylistKinds), at most
//    once a main-queue turn, and one hop after the notify (playlistKindsChanged), once however many came. A text equal
//    to the last read isn't parsed again (core/simplaylist/KindMarks.h's KindsMap). When the marked playlists change, every panel
//    hears SimPlaylistSettingsChangedNotification one hop later, never from inside the caller (an open), and re-resolves
//    its pin (A.4 case a). A0 found that an in-process write notifies a hop later; the reader is correct without it.
//  - What the Browser holds (S50) decides between the search view and a radio. A panel on it asks again in the flush that
//    brings it the change (-[SimPlaylistController refreshBrowserKind]); the search strip, which may have no panel,
//    hears SimPlaylistBrowserKindChangedNotification, one hop after the change (noteBrowserContent).
//  - The reader itself is core/simplaylist/PlaylistKindsReader.h.
//  - Reads go through simplaylist_config's shared reads, so a probe's overlay and pins answer them.
//  - Quit: the notify is released in shutdownCallbacks, after the router stops, and nothing is read or posted after.
//
//  The owner key reads (jl.browsing.owner.browser, .nowplaying) and the kind keys (linked_display_style,
//  search_display_style, radio_display_style) are made only when a kind needs them (KindStyle.h's panelKind and
//  resolveKindPin): a classic launch, no marks and Browsing off, reads neither (A.8). A probe build counts every read: "# kinds_idle" at quit.
//
//  Main thread throughout.
//

#pragma once

#include "simplaylist/KindMarks.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/PlaylistKindsReader.h"
#include "../Core/CoreNames.h"

#include <cstdint>
#include <optional>
#include <string_view>

namespace simplaylist {

// What the functions here go through.
JL_HIDDEN PlaylistKindsReader &playlistKindsReader();

// From SimPlaylistCallbackManager::initCallbacks: the notify and the first read one main-queue hop later (D230).
void startPlaylistKinds();

// In SimPlaylistCallbackManager::shutdownCallbacks: the notify released; nothing is read or posted from here on.
void stopPlaylistKinds();

// The key may have changed: the configStore notify, or a probe trial's overlay write (D230). One hop later it is read
// again, once however many came.
void playlistKindsChanged();

// A playlist just saved from a radio (S50): its mark, of the radio family, into the key, the other marks kept. Written only
// when the text changes; the reader has it one hop later. Main, never from inside a playlist_manager call.
void markSavedRadio(const PlaylistRef &saved, std::string_view kind);

// The key read again now, once a main-queue turn: a playlist switch (the adopt, A.4 case b) and the browsing-changed
// event. A change to the marked playlists posts SettingsChanged one hop later.
void refreshPlaylistKinds();

// What a panel shows, resolved (A.2, A.3): its kind and the style its settings take. role is its jl_bind role, shown the
// playlist it shows (none for none), layout its jl_style. Reads the key first if nothing has read it yet.
KindPin resolvePanelKindPin(KindRoleBind role, const std::optional<PlaylistRef> &shown, std::optional<DisplayStyle> layout);

// The kind of what the Browser shows, for the search strip's icons: Radio while it holds one, else Search. Reads nothing but
// the cached mode with Browsing off.
PlaylistKind browserKind();

// Some playlist's tracks changed (the item events of every playlist, PlaylistCallbacks.mm), or a playlist, which may be the
// Browser, was made or removed. With Browsing on, one hop later
// and once however many came, browserKind is read, and SimPlaylistBrowserKindChangedNotification posted when it isn't what
// it was; with it off nothing. Reads only at the hop, so it may be called from inside a playlist callback.
void noteBrowserContent();

#if SIMPLAYLIST_PROBE
// What the reader has read since launch, for "# kinds_idle" (A.8) and the kinds trial: the key's reads, the kind keys'
// and the owner keys'; its SettingsChanged posts; what the resolutions found; and the controllers' adopts.
struct PlaylistKindsCounts {
    uint64_t keyReads = 0;
    uint64_t styleReads = 0;
    uint64_t ownerReads = 0;
    uint64_t posts = 0;
    size_t linked = 0;              // the linked playlists the last read gave
    size_t linkedMost = 0;          // the most any read gave
    bool browsingSeen = false;      // a resolution found Browsing on
    uint64_t searchResolved = 0;    // resolutions that gave the search view
    uint64_t linkedResolved = 0;    // and a linked playlist
    uint64_t adopts = 0;            // opens' adopts whose pin changed (-adoptStyleForOpen:)
    uint64_t adoptsApplied = 0;     // those that applied a style
};
PlaylistKindsCounts playlistKindsCounts();
// The controller's adopt, for the counts: the pin changed, and whether a style was applied.
void notePlaylistKindsAdopt(bool applied);
// An owner key read outside the reader: browserHoldsRadio's (PlayRouterService.mm).
void notePlaylistKindsOwnerRead();
#endif

}  // namespace simplaylist
