# Shell hosting

How SimPlaylist behaves when JL Shell hosts it, or when its own layout line carries the shell's parameters. This describes
the code as it is after phase 5's build; the design is `code-reviews/2026-11-05-v2/p5-design.md`, and what every JL
component owes a host is `knowledge_base/15_SHELL_READINESS.md` at the repo root.

What the sandbox's panels runs showed in the real host is marked [measured] with its date. Everything else is read in code,
some of it pinned by the unit tests named here. None of it has been tried by hand in the app.

Where the code is:

| File | What it does here |
|---|---|
| `Core/PanelHostParams.{h,mm}` | Parses the parameters once; `panelBackground`, `settingsForView`, `showsHeader`, `headerAccent`, `showsBand` |
| `Core/ColumnFitter.{h,mm}` | The stored column list, the display list the header and the view draw, and the fill |
| `UI/SimPlaylistController.mm` | `-initWithParameters:`, `-applyBackground`, `-layoutHeaderAndScrollView` (the header also goes by the display style: hidden in Rows and Grid) |
| `UI/SimPlaylistColumnsController.mm` | Hands the display list to the header and the view, locks the fill column's handle, refills per drag tick |
| `UI/SimPlaylistHeaderBar.mm` | `lockedColumnIndex`; the header's fill through `fb2k_ui::headerBackgroundColorForGlass` |
| `UI/SimPlaylistRoleBand.mm` | A bound panel's band, filled as the header is, and the panel's stack (W7) |

## The parameters

A host hands them at instantiate: the words after the element's name on a layout line (`simplaylist jl_host=shell
jl_slot=main`), or what the shell passes. foobar2000 wraps them as an `NSDictionary` of strings, `Main.mm` unwraps it, and
`-initWithParameters:` parses it with `parsePanelHostParams`, once, before the columns controller is made.

| Key | Values | What SimPlaylist does with it |
|---|---|---|
| `jl_host` | `shell` | The background (below) and the column fill (below). Anything else, or no key: classic |
| `jl_slot` | any text, kept verbatim | Parsed and kept; nothing reads it yet |
| `jl_chrome` | `full`, `minimal`, `none` | The column header (below). Any other value: `full` |
| `jl_bind` | `active`, `role:browser`, `role:nowplaying`, `guid:{8-4-4-4-12 hex}` | `guid:{…}` shows that playlist whichever one is active, and selection, focus, edits, drags, ⌘Z and the panel's commands act on it; once it's removed the panel shows an empty list (phase 7 W5, D205, D206). Selection Properties shows its selection while its list has focus (W6, D209). `role:browser` and `role:nowplaying` (W14) show the play router's Browser or Now Playing with Browsing on, made the first time a panel needs one (D211), and an empty list under "Browsing is off" with it off (D226); they are bound panels too. `active` and anything else follow the active playlist. A malformed `guid:`, a bare GUID with no braces among them (the host keeps the braces, p7-design K1), gives Unknown, which follows the active playlist and logs one console line; any other value Active |

- Anything that isn't a dictionary gives the defaults: a classic panel.
- Keys match exactly; unknown keys are ignored. A key or value that isn't a string is skipped.
- Keyword values compare ASCII case-insensitively.
- Tests: `Tests/PanelHostParamsTests.mm`.

**What the shell sends** [measured 2026-11-14, P5-1 panels run `shell-tabs`, decisions D156]: the shell's tabs mode
(`jl_shell mode=tabs pages=simplaylist,...`) instantiates its SimPlaylist page with `jl_host=shell` and `jl_slot=page`.
That panel read `chrome=full` and `bind=active`, the defaults, there and in P5-3's run, so the page sends no `jl_chrome`
or `jl_bind` other than those.

## The background

From the stored Glass background preference and the host (`panelBackground`). "Fill" is the list, the column header and the
scroll view drawing a background of their own; "own blur" is the `NSVisualEffectView` the panel puts beneath them.

| Glass background | Host | Fill | Own blur |
|---|---|---|---|
| off | classic | yes | no |
| on | classic | no | yes |
| off | shell | no | no |
| on | shell | no | no |

- **In the shell the panel is transparent**: no fill and no blur of its own, glass or not, so what the shell draws behind it
  shows through. The shell owns glass (KB 15 §4.2).
- **The column header's exception.** With no fill, the header draws `fb2k_ui::headerBackgroundColorForGlass`, which is
  nothing except in two cases, in the shell as in classic glass mode: with Header Accent set to Tinted it fills with the
  accent colour at alpha 0.15, and with the system's Reduce transparency on it fills with the colour it has in classic at
  alpha 0.8. `jl_chrome=minimal` drops the tint, so there only Reduce transparency fills it.
- **How it is applied.** `-applyBackground` sets the blur layer, the header's `glassBackground` and the scroll view
  (`fb2k_ui::configureScrollViewForGlass`) from one `panelBackground`. The view gets `settingsForView(_settings,
  _hostParams)`, a copy of the settings whose `glass` means "no fill of its own". The controller keeps the stored preference
  for its diffs, and reads its `glass` only in `-applyBackground`. With a classic host the copy equals the settings.
- [measured 2026-11-15, P5-3, D160] Shell panels print `fill=0 blur=0` at both glass steps; offscreen, 87-94% of the
  list's pixels are alpha 0 where classic has none; the shell set's glass shot equals its non-glass shot, pixel for pixel.
- Tests: `PanelHostParamsTests` (the table, the copy), `SimPlaylistViewDrawTests` (the view's no-fill),
  `SimPlaylistHeaderBarTests` (the header, glass off and on, branching on Reduce transparency).

## Columns fill the width

In the shell the columns always fill the panel's width, for display only. In classic nothing changes: columns with the
stretch flag (`autoResize`, 1.6.x's `auto_resize` key; the default layout sets it on Title and Artist) share the panel's
width as before. The column menu's Stretch "<name>" to Fill item, in both hosts, sets or clears that flag on the stored
column and saves it with the layout. The fit shares by current width, so where other stretch columns already fill the
panel a tick moves nothing until the clip's width next changes. Where the tick's fit does change the column (it takes the
spare width when nothing else stretches, or shrinks it when the columns overflow the panel), unticking keeps the fitted
width, so a tick and untick there replaces the stored width, in both hosts.

**Two lists** (`ColumnFitter`). The stored list is the panel's shown columns (`_columns`): the layout's own objects less
any hidden ones. Scripts, reorder, remove, the chooser and the Stretch item go by those objects, and persistence saves the
whole layout (`_layout`, hidden columns in their places) they belong to. The display list is what the header and the view
draw, with the stored list's order and count, so a display index is an index into the shown columns, not into the saved
layout when it has hidden columns. The columns controller is made with `forceFill` from `jl_host`
(`initWithHost:forceFill:`), before its first load, so the first fit already fills.

- **Classic** (`forceFill` NO): the display list is the stored array itself, and a fit is the stretch fit on it, as before.
- **Shell** (`forceFill` YES): only the fill column is replaced, by a copy.

**The fill column**: the widest left-aligned column by stored width, the first of equals; the last column if none is
left-aligned; none if there are no columns. It is picked only when the panel takes a new column list (`setColumns:`): at
load, on an add, a remove or a reorder, and when another panel's edit or the Custom Columns page reaches it. A drag in this
panel or a resize never moves it.

**Its width**: `MAX(stored width, floor((room - sum of the other stored widths) * scale) / scale)`, where room is the clip
view's width less the group column and the decorator gutter, and scale is the window's backing scale (else the main
screen's, else 2).
- A fit runs the stretch fit on the stored columns first, as classic does, then sets the copy. Stretch columns that
  already fill the panel leave nothing over, so the copy equals the stored width.
- The floor to the device pixel keeps the sum from going a hair over the room, which would bring up a horizontal
  scroller. The gap left is under one device pixel (0.5 pt at 2x).
- When the columns are wider than the room the copy is the stored width, and the list scrolls sideways as in classic.

**Invariants**, each pinned by `Tests/ColumnFitterTests.mm` unless it says otherwise (the last two live in
`SimPlaylistColumnsController.mm`, an SDK file no suite runs, so no test pins them):
- A stored width never takes the copy's slack. Neither a fit nor a refill changes the stored fill width, and the copy is in
  no list the layout is saved from.
- Every display entry but the fill one is the stored object itself. The copy is made from the stored column, with its
  identifier, name, pattern and alignment; only its width is its own.
- The display list object stays the same through fits and refills while the stored set holds, so the header's array is
  never swapped mid-gesture.
- With slack, the display widths sum to no more than the room, and fall short of it by less than one device pixel.
- The fill column's resize handle is locked (the header's `lockedColumnIndex`; `SimPlaylistHeaderBarTests`): no resize
  cursor and no drag on it, since its shown width is stored plus the slack and a drag would store that.
- Each drag tick of another column's divider writes that column's stored width, then refills the copy alone
  (`refillToWidth:`; `ColumnFitterTests` pins only that a refill leaves stored widths alone), then redraws. It never runs the stretch fit, which would write shell-fitted widths into stored
  columns that the drag's end then saves. Classic refits nothing per tick (D148).
- Never swap the header's array inside `didFinishResizingColumn:`. The header's `mouseUp:` pops the resize cursor and then
  calls it with the resize still marked, so a `setColumns:` there would pop the cursor a second time.
- Tests also: `SimPlaylistViewFrameTests` (a forced fitter's display list on a 1,280 pt clip makes the document exactly the
  clip's width, through a drag tick and a wider clip; on a clip narrower than the stored columns the document is as wide
  as the stored columns, and the list scrolls sideways).

**What a drag does in the shell** (designed, untested by hand): a drag of a column left of the fill column moves its
divider with the pointer while the fill column gives up the width. A drag of a column right of it leaves its divider in
place and the fill column gives up the width, so the dragged column grows to its left.

The Stretch item shows in shell panels too: it is the user's saved flag either way. A ticked column there is a stretch
column on the stored objects, fitted and saved as in classic.

## jl_chrome

`showsHeader` and `headerAccent` in `Core/PanelHostParams.h`; `-layoutHeaderAndScrollView` lays the panel out.

| `jl_chrome` | Column header | Accent tint |
|---|---|---|
| `full`, or none given | shown | the Header Accent setting |
| `minimal` | shown, with resize, reorder and the column menu | none |
| `none` | hidden; the list starts at the panel's top | none |

With `none`:
- **That panel has no column menu** (right-click or Ctrl+click on the header), and **no resize or reorder** of its
  columns or of the group column: all of them start on the header, and a hidden view takes no clicks. The hidden header
  stays the columns controller's header, with its frame and columns.
- **Column Header Size changes nothing on screen there**: the scroll view already has the panel's full height, so it
  doesn't move and the list isn't reloaded.
- The column layout is shared, so an edit made in another panel that shows its header still reaches this one, and
  Ctrl+scroll over the list still sizes the group column.

[measured 2026-11-15, P5-3, D160] The `none` panel prints `header_hidden=1` with the scroll view at the panel's full
height at every step, Column Header Size included; the `minimal` panel `header_hidden=0` and `header_accent=0`.

### The header is hidden in Rows and Grid

The column header shows only where `showsHeader(host)` and the display style both allow it: `-showsColumnHeaderFor:` is
`showsHeader(_hostParams) && styleShowsColumnHeader(style)`, and only List shows a column header (`Core/DisplayStyle.h`, D173).
So in Rows and Grid every panel, classic or shell, `full`, `minimal` or `none`, lays out as `none` does: the header is hidden
and the list starts at the panel's top.

- **A switch lays the panel out again.** A change of style that shows or hides the header calls `-layoutHeaderAndScrollView`
  before the view takes the new settings, and the session's settings change counts the moved viewport top as a resize, so the
  anchor's track keeps its screen y where it can (`anchorAcrossStyles`, D177). Back in List, `jl_chrome` decides again.
- **What goes with the header** is as for `none`: no column menu, and no resize or reorder of the columns there. The group
  column is shown as 0 in Rows and Grid, never stored, and takes no gesture, so Ctrl+scroll does nothing there
  (`Core/GroupColumnShown.h`). The Display Style submenu, which List has last in the column menu, stays reachable from the
  track menu and, in Rows and Grid, from a right-click on empty space with nothing selected (D180).
- **The columns.** The group column's 0 fits the columns again, as any group column width does (`-applyGroupColumnWidth:`),
  to the room with no group column; in the shell the fill column takes the spare width there, for display only, as ever.
  Rows draws no columns; Grid's open group draws its tracks as List's rows across the width, with the user's columns.

[measured 2026-11-15, P6-B, D191] The panels trial in Rows prints `style=1` and `header_hidden=1` for both panels.

### The band (W7)

A panel bound by `jl_bind=guid:{…}` has a band above the column header (p7-design D224, `UI/SimPlaylistRoleBand.h`): one line
at the header's height, drawn with the header's background, accent and glass, which names the playlist, or says "Playlist
not found" once it's gone (`Core/RoleBandText.h`). `showsBand` in `Core/PanelHostParams.h` decides it: a guid bind, unless
`jl_chrome=none`, which hides the band as it hides the header. From W14 a role bind has one too (below). Every panel that
shows the active playlist (no `jl_bind`, `active`, a malformed bind) has none, so its frames are as before.

- **The stack.** `-layoutHeaderAndScrollView` lays out through `SimPlaylistLayoutPanelStack`: band, header, scroll view
  from the top. The band shows in every style, so in Rows and Grid the hidden header sits under it and the list starts under
  the band. With no band the function sets exactly the frames the method set before (`SimPlaylistViewFrameTests`).
- **D177's re-base.** `-columnHeaderTopFor:` adds the band, which is on both sides of a style switch and cancels out. Column
  Header Size moves a bound panel's list in every style, as the band takes the new size, so the settings change counts it
  as a moved top there even with the header hidden.
- **What it reads.** One `playlist_get_name` when the panel opens a playlist (the panel side's `showing`, which an empty or
  gone playlist's open reaches too) and when the playlist is renamed (the bound callback's `on_playlist_renamed`, for a
  watched playlist, active or not). It writes nothing.
- **The layout line.** Preferences › SimPlaylist, Layout Lines: a pop-up of every playlist by name (the active one
  selected, read when the page opens) and Copy Line, which puts `simplaylist jl_bind=guid:{…}` on the clipboard
  (`bindLayoutLine`, which the parse reads back to the same playlist).

Untested in the app: nothing was launched; the probe's bound verdicts check `band=name` and `scroll_top` as band plus header.

### Role panels (W14)

`jl_bind=role:browser` and `role:nowplaying` panels get a `RoleTarget` (`Integration/PanelTargets.h`): the play router's
playlist for the role, its resolved owner (K15), with Browsing on, and none with it off. What the band says and whether the
panel asks the router for its playlist is `Core/RolePanelPlan.h`'s table (tests in `RolePanelPlanTests`):

| Browsing | The role's playlist | Band | The panel asks for it (ensure, PanelOpen) |
|---|---|---|---|
| not known yet (before the router's start hop) | - | empty | no |
| off | - | "Browsing isn't available yet", no button, while Browsing is hidden (D250, P9-D4); "Browsing is off" [Turn On…] once it is offered again | no: nothing is read or made (D226) |
| on | found | "Browser" or "Now Playing", with the label of the list it holds (K18); for Now Playing while it plays "Playing from" and the label, plain "Now Playing" with none (W17, D224); [Save] while it has tracks | no |
| on | none, no owner ever recorded | empty, while it's made | yes, one hop later (K17) |
| on | none, its owner recorded and gone | "Browser was removed" or "Now Playing was removed" [Create] | no: a panel open never makes it again (D211) |

- **When it asks again.** The target keeps the router's answer, as the session asks it at every open and flush; it asks
  again on a playlist created, removed or moved (`-handlePlaylistSetChanged`), on the router's "browsing changed" event
  (K4: its start hop and every change of `jl.browsing.enabled`), and after its own ensure. On the event every role panel opens
  what the mode gives, reads its band, and one hop later makes its playlist where the table says so.
- **What it reads.** In mode 0 only the router's cached mode. In mode 1 the router's `find` (every playlist's role property;
  it may write the owner record, as the router's own refresh would), and for the band one origin read, its count, and its
  order hash over the list when the count matches.
- **The buttons.** [Turn On…] opens Preferences at SimPlaylist's page (`ui_control::show_preferences`), only while
  Browsing is offered (none while it is hidden, D250). [Create] calls
  `ensure(UserAsked)`, which makes the role's playlist at the end whatever was recorded. [Save] (W17) copies the playlist
  into a new one at the end, named after the label the band shows, or "Browser copy" or "Now Playing copy" with none
  (`roleSaveName`), untagged and never activated (the router's `save`), and the band says "Saved as …" for 3 s.
- **When it reads again for playback (W17).** A Now Playing panel reads its band on every new track and stop, for
  "Playing from"; one more read then, where the playing item is.
- **The echo (W17, D225).** Any panel showing the Browser, a role panel or an Active one on it, marks the Browser's row Now
  Playing is playing: the playing row's fill at half its alpha and "▷ " in List and Rows, an outlined play badge in Grid.
  `Core/RoleReads.h` decides it with the router's `echoIndex`: Now Playing came through the Browser from the Show it still
  has (the same generation, its count), and holds the same track at that item. Read where the playing row is read and on a
  flush naming another playlist; with Browsing off nothing is read.
- **The switch.** `jl.browsing.enabled` (renamed in P9-1, N16; the old key a tester's profile may hold is never read).
  Browsing is built but hidden (D250): `kBrowsingOffered` (`Core/BrowsingOffered.h`) is false, so the router reads the
  switch as a probe's value when there is one and as 0 otherwise (`Core/BrowsingPrefs.h`, `effectiveBrowsingMode`;
  `browsingModeRead` in `Integration/PlayRouterService.mm`), never from the store. Preferences has no Browsing box (P9-D3);
  its rules (checked at 1 only, a click writes 1 or 0) and the two role layout lines stay in `BrowsingPrefs.h` for the card
  Browsing comes back with (unified search). Show in Browser and Option+Return's Show close by themselves, as both ask
  `browsingOn()`.

Untested in the app: nothing was launched; the probe's role panels verdict (Browsing off, and the role steps 1, 0, 1) and
the roles trial's part 2 and launch 3 check what the panels show ("Role panels" and "Roles" in OPEN_PATH_PROBE.md), and
`--browsing-hidden` that a stored switch at 1 doesn't turn Browsing on ("Browsing hidden" there).

## A typed jl_host=shell in a classic layout

The layout editor passes whatever the line says, so `simplaylist jl_host=shell` works without the shell. It is harmless
and visible: the panel draws no background (what is behind it in the window shows), Glass background adds no blur, and
the columns fill the width for display. Nothing it saves differs: the fill is a display copy and the stored widths stay
the user's (read in code; the P5-1 panels run, D156, showed only that no layout adds a prefs key). With the parameter taken off the line, the next instantiate makes a classic
panel.

## Not done yet

- `jl_slot`: parsed, no presentation per slot.
- `jl_bind`: `guid:{…}` binds a panel (W5), and from W7 a band above its column header names the playlist ("The band"
  above); Preferences' Layout Lines box copies a playlist's line. From W14 the role binds show the play router's playlists
  ("Role panels" above); "Playing from …", Save and the echo come with W17.
- `jl_theme`: no theme service exists. When one lands, the title and subgroup text attribute dictionaries in
  `SimPlaylistView.mm`, static today and correct because they hold dynamic system colours, have to be rebuilt per view on
  a palette change (KB 15 §5 has the theme owner's notes).
- Live resize with the fill on is unmeasured in the shell (59 fps was measured before the fill, shell run 2).
- Hands-on, waiting for an install: Reduce transparency in the shell, legacy scrollers over a clear background, the glass
  toggle while a shell panel exists, a restart into a classic layout showing the stored widths, a panel created mid-playback
  (`p5-design.md` section 7).

## How it is checked

- `docs/OPEN_PATH_PROBE.md`, "Shell run copy": a sandbox run copy with the installed shell component cloned in and a
  layout from `Scripts/layouts/`.
- `docs/OPEN_PATH_PROBE.md`, "Panels": the panels trial, one launch per layout, which prints per panel its parameters,
  fill, blur, header, band, fill column and covers at four steps, and captures the real window without a permission prompt.
- `docs/OPEN_PATH_PROBE.md`, "Shell sets": the reference shots with the shell's parameters.
