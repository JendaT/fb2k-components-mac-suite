# Now Playing view — short design

**Intent.** A button in the player bar swaps ShellVanced's main area for a big view of the current
track's cover, on a background tinted from the art (reference: Spotify's Now Playing view). For
looking at the artwork while a set plays.

**Goals**
- Large cover, centred, rounded corners and a soft shadow, sized to fit the area with margins.
- Background: a colour taken from the cover, darkened enough for white text, as a vertical gradient.
- Album name at the top left (white, semibold), like the reference's header.
- Follows playback: cover, tint and title change when the track changes (cross-fade).

**Non-goals.** No Credits card, no Next-in-queue card (the existing Up Next popup covers the
queue). No lyrics. Full screen (approach 3 below) is now built: an expand button in the header's top right
puts the window into macOS full screen with the sidebar and top strip hidden; the button again or Esc restores them.

**Anti-goals.** Hiding the sidebar or player bar; breaking Back/Forward; extra network requests (local
art only, via the same album-art path the album page uses).

**Approaches**
1. *ShellVanced page, opened from a PlayVanced button.* **Chosen.** Sidebar and bar stay, Back works,
   reuses ShellVanced's cover loading.
2. Overlay owned by PlayVanced. Works in any layout, but covers the sidebar, duplicates cover code,
   and Back doesn't close it.
3. Approach 1 plus macOS full screen with the sidebar hidden. Deferred.

**Decided**
- New destination `DestKind::NowPlaying` in `src/Core/ShellCore.h`; it goes into NavHistory like other pages.
- PlayVanced gets a button at the right end of the bar, after volume (SF Symbol in the bar's style). Pressing it posts
  `fb2k.toggleNowPlayingView`. ShellVanced shows the page; pressing again while it is shown goes Back.
- ShellVanced posts `fb2k.nowPlayingViewDidChange` (`userInfo: @{@"visible": @YES/@NO}`) so the
  button shows as active (accent tint) while the page is up.
- Esc or Back closes it. With nothing playing, it shows the last played track; with no track at all,
  a placeholder note on the default background.

**Left to the builder (designer):** exact cover size limits, gradient stops, how the tint colour is
picked (average vs. dominant), the button's symbol, fade timings.
