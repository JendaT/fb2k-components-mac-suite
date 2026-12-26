# Shell hosting

How SimPlaylist behaves when JL Shell hosts it, or when its own layout line carries the shell's parameters. This describes
the code as it is after phase 5's build; the design is `code-reviews/2026-11-05-v2/p5-design.md`, and what every JL
component owes a host is `knowledge_base/15_SHELL_READINESS.md` at the repo root. "Try JL Shell" below is P9's card that
installs the shell and switches the window to it and back (`code-reviews/2026-11-05-v2/p9-design.md`, P9-9 and P9-10).

What the sandbox's panels runs showed in the real host is marked [measured] with its date. Everything else is read in code,
some of it pinned by the unit tests named here. None of it has been tried by hand in the app.

Where the code is:

| File | What it does here |
|---|---|
| `Core/PanelHostParams.{h,mm}` | Parses the parameters once; `panelBackground`, `showsHeader`, `headerAccent`, `showsBand` |
| `core/simplaylist/ColumnWidths.{h,cpp}` | The stored column list, the display list the header and the view draw, and the fill |
| `core/simplaylist/fb2k/PanelController.cpp` | `-initWithParameters:`, `-applyViewSettings`, `-layoutHeaderAndScrollView` (the header also goes by the display style: hidden in Rows and Grid) |
| `core/simplaylist/PanelColumns.h` | Hands the display list to the header and the view, locks the fill column's handle, refills per drag tick |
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

The controller calls `panelBackground` with the stored Glass preference, host parameters and macOS Reduce transparency
setting. `-applyViewSettings` updates the list, header, band, scroll view and optional blur together on load, on style
or preference changes and when the system accessibility settings change.

| Glass background | Host | Panel fills its background | Panel owns a blur layer | Highlights |
|---|---|---|---|---|
| Off | Classic | Yes | No | No |
| On | Classic | No | Yes | Yes |
| Off | Shell | No | No | No |
| On | Shell | No | No | Yes |

Reduce transparency overrides every row. The panel draws a solid background and disables its blur and highlights.
The stored preference stays intact.

With a transparent panel, Tinted adds a 15% accent to the column header. `jl_chrome=minimal` drops that tint.
The shell provides the backdrop for either Glass preference. Highlights follow the preference independently.

`PanelHostParamsTests` checks the table and accessibility override. `SimPlaylistHeaderBarTests` and
`SimPlaylistViewAlbumColorsTests` exercise the two finishes over the same transparent background.

## Columns fill the width

In the shell the columns always fill the panel's width, for display only. In classic nothing changes: columns with the
stretch flag (`autoResize`, 1.6.x's `auto_resize` key; the default layout sets it on Title and Artist) share the panel's
width as before. The column menu's Stretch "<name>" to Fill item, in both hosts, sets or clears that flag on the stored
column and saves it with the layout. The fit shares by current width, so where other stretch columns already fill the
panel a tick moves nothing until the clip's width next changes. Where the tick's fit does change the column (it takes the
spare width when nothing else stretches, or shrinks it when the columns overflow the panel), unticking keeps the fitted
width, so a tick and untick there replaces the stored width, in both hosts.

**Two lists** (`columns::Fitter`). The stored list is the panel's shown columns (`PanelColumns::shown()`): the layout's own objects less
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
`PanelColumns.cpp`, an SDK file no suite runs, so no test pins them):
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
panel asks the router for its playlist is `core/simplaylist/RolePanelPlan.h`'s table (tests in `RolePanelPlanTests`):

| Browsing | The role's playlist | Band | The panel asks for it (ensure, PanelOpen) |
|---|---|---|---|
| not known yet (before the router's start hop) | - | empty | no |
| off | - | "Browsing is off" [Turn On…], which opens Preferences' Behavior page at "Browsing and Search" (since U2-2, a page of its own since S47; 2.0, where Browsing was hidden, said "Browsing isn't available yet" with no button, D250, P9-D4) | no: nothing is read or made (D226) |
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
- **The buttons.** [Turn On…] opens Preferences at the Behavior page (`SimPlaylistShowBehaviorPage`), only while
  Browsing is offered (none while it is hidden, D250). [Create] calls
  `ensure(UserAsked)`, which makes the role's playlist at the end whatever was recorded. [Save] (W17) copies the playlist
  into a new one at the end, named after the label the band shows, or "Browser copy" or "Now Playing copy" with none
  (`roleSaveName`), untagged and never activated (the router's `save`), and the band says "Saved as …" for 3 s.
- **When it reads again for playback (W17).** A Now Playing panel reads its band on every new track and stop, for
  "Playing from"; one more read then, where the playing item is.
- **The echo (W17, D225).** Any panel showing the Browser, a role panel or an Active one on it, marks the Browser's row Now
  Playing is playing: the playing row's fill at half its alpha and "▷ " in List and Rows, an outlined play badge in Grid.
  `core/simplaylist/RoleReads.h` decides it with the router's `echoIndex`: Now Playing came through the Browser from the Show it still
  has (the same generation, its count), and holds the same track at that item. Read where the playing row is read and on a
  flush naming another playlist; with Browsing off nothing is read.
- **The switch.** `jl.browsing.enabled` (renamed in P9-1, N16; the old key a tester's profile may hold is never read).
  2.0 hid Browsing (D250). Since U2-2 it is offered (`kBrowsingOffered` true in `Core/BrowsingOffered.h`): the router reads
  the switch from the store unless a probe pins it (`Core/BrowsingPrefs.h`, `effectiveBrowsingMode`; `browsingModeRead` in
  `Integration/PlayRouterService.mm`). The Behavior page's "Browsing and Search" card and jl_search's prompt write it through
  `storeBrowsingMode` (checked at 1 only, a click writes 1 or 0). Show in Browser and Option+Return's Show ask
  `browsingOn()`, and since S21 also need a Browser panel in view.

Untested in the app: nothing was launched; the probe's role panels verdict (Browsing off, and the role steps 1, 0, 1) and
the roles trial's part 2 and launch 3 check what the panels show ("Role panels" and "Roles" in OPEN_PATH_PROBE.md), and
`--browsing-hidden` that the old key at 1 doesn't turn Browsing on ("Browsing hidden" there).

### The search element (jl_search, U2)

`jl_search` is a second element (GUID `{27278802-A1B0-41B6-92EA-49B477F2474A}`, name "Search"; unified-search design
2.1-2.6, S34, S35): a search field, a strip with a line per source, and below them an embedded SimPlaylist panel bound to
`role:browser`. Its root has no intrinsic size and hugs at 1, so it never sizes the host's slot (S19). Untested in the app.

| Key | Values | What it does |
|---|---|---|
| `jl_browser` | `embedded` (default), `none` | `none`: no embedded panel; a Show then needs a Browser panel elsewhere, and says so with [Copy Browser Panel Line] |
| `jl_chrome` | `full`, `minimal`, `none` | Passed to the embedded Browser, at most `minimal` (its band stays); `none` also drops the strip's separator |
| `jl_style`, `jl_host`, `jl_slot` | as a panel's | Passed to the embedded Browser |
| `jl_bind` | - | Ignored: the embedded Browser is always `role:browser` |

- **Return with Browsing off**: the strip asks first (design 3.2) with [Not Now] [Turn On Browsing]; nothing is resolved or
  written until the button, which writes `jl.browsing.enabled` alone and then runs the same Return.
- **Cmd+Shift+F** (U2-3's Cmd+F rule, moved by design S37): in a window with a SimPlaylist panel or a `jl_search`,
  whatever has the focus, a `jl_search` visible in the window (in it, the window visible, nothing on the way up hidden, so
  not on a hidden shell page, and not collapsed to no size) gets the focus in its field with the text selected. With
  none, SimPlaylist posts `JLSearchPageRequest` (`shared/jl_search_page.h`, the object the window), which the shell
  answers by showing its `jl_search` page, and tries again on the next run-loop turn; still none, foobar2000's search item
  runs (`UI/SimPlaylistMenuSearch.h`, `Integration/SearchPageShortcut.h`).
- **Cmd+F** (H4, S37): finds in the panel's own playlist, the embedded Browser included (`core/simplaylist/fb2k/PanelControllerFind.cpp`).
  In the element's field it selects the field's text.
- **Show in Browser** (S21): offered, and Option+Return shows, only while some Browser panel is visible in the process: a
  role:browser panel or an embedded one, in a visible window, not hidden and not collapsed to no size.
- **Backspace in a Browser panel** (S43): goes back to the results of the `jl_search` whose Show the Browser still holds:
  the embedded Browser's own element, or for any other Browser panel the one in its window. On a hidden shell page the
  element is reached as Cmd+Shift+F reaches it: SimPlaylist posts `JLSearchPageRequest` and tries once more on the next
  run-loop turn; not shown then, nothing happens. The page has to stay in the window while hidden, as it does now.
- **Panel lines**: the Behavior page's "Browsing and Search" card copies `jl_search`, `simplaylist jl_bind=role:browser`,
  `simplaylist jl_bind=role:nowplaying` and, since B1, `jl_fileinfo`.
- **In JL Shell** (design S36, D501, D503; branch `dev/shell-search`, not released): the Playlist page's third choice,
  "SimPlaylist with Browser" (`playlist_element=jl_search`; called "with Search" before S38), keeps SimPlaylist as the
  Playlist page and adds a Browser page after it. The shell opens on its first page and doesn't remember the selected
  one, hence Browser second. While the Playlist page shows, the Browser page is hidden: Cmd+Shift+F asks the shell to
  show it, and Show in Browser isn't offered, unless another Browser panel is in view. With Browsing on, activating the
  Browser playlist (in Playlist Organizer, say) shows the Browser page, and activating another while it shows goes to
  the Playlist page.

### The File Info element (jl_fileinfo, B1)

`jl_fileinfo` is a third element (GUID `{4B18CCBD-9078-458B-8622-AC21AD27B8D6}`, final; name "File Info", which the shell
uses as its tab title; display-profiles design B.1-B.5): every tag, the technical info and the location of one track, in a
selectable text view with a top row (caption, Copy All, Show in Finder). `Integration/FileInfoElement.mm` matches the exact
name only; `UI/JLFileInfoController.h` is the controller, `UI/JLFileInfoView.h` the SDK-free view,
`Core/FileInfoModel.h` the SDK-free model, `core/simplaylist/fb2k/FileInfoReader.h` the reads and callbacks. Its root has no
intrinsic size and hugs at 1. Untested in the app.

| Key | Values | What it does |
|---|---|---|
| `jl_host` | `shell` | As a panel's: no fill of its own, the shell's card shows through (Reduce transparency fills) |
| `jl_chrome` | `none` | Hides the top row; the context menu keeps every action |
| others | - | Ignored |

- **Which track** (B.2): the active playlist's focus track when selected, else the first selected, else the playing track.
  It reads the selection through `ui_selection_callback` with `flag_no_now_playing`, never acquires a holder, and never
  sets the selection.
- **Cost when absent**: none. The factory is registered; the four callbacks (selection, the active playlist's focus and
  switch, a new track or a stop, metadb changes) exist only from a panel's `loadView` to its release or `on_quit`
  (`fileInfoQuit`), and nothing reads or writes a key but `glass_background` and `display_size` while a panel exists.
- **Hidden** (B.6): a hidden view (a shell tab not selected, `isHiddenOrHasHiddenAncestor`, or no window) only marks
  itself; `viewDidUnhide` and `viewDidMoveToWindow` run the pass. The shell needs nothing more than hiding its tab views.

## A typed jl_host=shell in a classic layout

The layout editor passes whatever the line says, so `simplaylist jl_host=shell` works without the shell. It is harmless
and visible: the panel stays transparent unless Reduce transparency is on, Glass background adds no blur, and
the columns fill the width for display. Nothing it saves differs: the fill is a display copy and the stored widths stay
the user's (read in code; the P5-1 panels run, D156, showed only that no layout adds a prefs key). With the parameter taken off the line, the next instantiate makes a classic
panel.

## Try JL Shell

A full-width card at the bottom of SimPlaylist's Preferences page, "TRY JL SHELL · EXPERIMENTAL" (P9-10, P9-D20). It installs
JL Shell, with Album Art and Playback Controls (P14), through jl_dependency's installer, switches the window to a one-line JL
Shell layout, and puts the user's own layout back. The
SDK has no layout call (`ui_element_mac` has only `instantiate`, `match_name`, `get_name` and `get_guid`; `ui_control` has
nothing about layouts), so a switch is the layout file plus a restart: `docs/macos-layout-switching.md` at the repo root has
the host facts. Opening the page reads three files and asks the gate's `refresh`: no write, no network (P9-D8). Once the page
is in the Preferences window it asks the gate's `refresh` again (`SimPlaylistShellGate`, P9-L): `JLDependencyGate` starts its
2 s poll of another component's install only from an update with a window, and the refresh on open runs before the page has
one, so a card opened during such an install kept saying it was being installed after it ended. Nothing of the trial runs at
launch (P9-D17). Of the card, `on_init` runs only the set manager's `resumeAfterLaunch`: each member's installer removes
bundles an earlier install set aside, if any; it reads the set's resume note (`jl.dependency.simplaylist_set`, one config
read), deletes it and, when it is fresh, checks each member it lists once the main window is up and reopens the page.

| File | SDK | What it does |
|---|---|---|
| `Core/ShellTrial.h` | no | The record (`state.txt`) and its codec, the line a switch writes (`shellLayoutLine`), `layoutUsesShell`, the loaded shell's version from `componentversion` entries, and the mode as a function of the files |
| `Core/ShellTrialFiles.{h,mm}` | no (Foundation, POSIX, CommonCrypto) | The files: reads (no symlink, regular files only, at most 64 KiB), durable writes, Switch and Back with their step order |
| `Core/ShellTrialCard.h`, `Core/PrefsText.h` | no | What the card says and offers for each mode and note; the words, the confirmations and the way back by hand |
| `Core/ShellDependencyRules.h` | no | The shell as a jl_dependency dependency: tag `shell-v`, asset `foo_jl_shell.fb2k-component`, `kShellMinVersion`, `shellServiceAvailable`; the set (P14): its table `kShellSet`, when a member counts as loaded and new enough, the combined state, what a click installs, the flow as a reducer (`shellSetAdvance`), every text of the gate and the sheets, the resume note |
| `Integration/ShellTrialService.{h,mm}` | yes | The profile folder (`core_api::get_profile_path`), which elements resolve, JL Shell's version and every loaded component's `componentversion` entry, the restart (`standard_commands::main_restart`; probe builds count it and never run it), the probe's `Mac.UI.layoutID` read |
| `Integration/ShellDependency.{h,mm}`, `JLComponentInstallerUnit.mm`, `JLDependencyGateUnit.mm`, `JLDependencyPrefix.h` | yes | The set manager, `SimPlaylistShellSetManager`, a subclass of jl_dependency's manager with one installer per member, compiled with prefix `SimPl`, every include of a jl_dependency header under `#pragma GCC visibility push(hidden)` (N10: no `jl_dep::` symbol exported) |
| `UI/SimPlaylistPrefsPage.mm`, `UI/SimPlaylistPreferences.mm` | no / yes | The card's layout, SDK-free; the controller fills it, runs the sheets and the actions |

`shared/jl_dependency/` and `docs/jl-dependency.md` are byte for byte origin/main's (P9-D16).

**The files**, in the profile folder:

| File | What it holds |
|---|---|
| `UI-Layout.txt` | The host's layout. A switch writes the shell line here; Back writes the saved bytes back, or removes it when there was none |
| `simplaylist_shell/UI-Layout.saved.txt` | The layout before the switch, byte for byte. Stays after Back until the next switch replaces it |
| `simplaylist_shell/state.txt` | The record: version, the saved copy's SHA-256 and size, whether a layout existed, the written line's SHA-256, the time. Removed last by Back |
| `simplaylist_shell/UI-Layout.shell-edited.txt` | The layout Back found in place and kept before restoring: an edited shell layout, or a changed classic one |
| `simplaylist_shell/UI-Layout.saved.previous.txt` | The older saved copy a Switch from LayoutChanged kept (N17), one slot |

The folder sits outside `simplaylist_layout/`, so the layout cache's sweeps never touch it, and nothing makes it before the first
switch. Every write goes to a temp file in the same folder, `F_FULLFSYNC` (plain `fsync` where the volume refuses), a rename, an
`fsync` of the folder and a read-back compare (N9). A switch writes the saved copy, then `state.txt`, then the line. If the line
fails before its rename, `state.txt` goes again and the card says nothing was changed; after the rename the record stays, and the
card says the layout was written but couldn't be checked. Back checks the saved copy against the record, keeps a layout that is
neither the line nor the saved one, writes the saved bytes (or removes `UI-Layout.txt` when none existed), and removes `state.txt`
last. A crash between any two steps
leaves files whose mode is safe to act on, which the sandbox's fault runs showed for each step ("Shell trial" in
`docs/OPEN_PATH_PROBE.md`).

**The line** is `jl_shell` alone, one line with no newline, whatever is installed (D347, which supersedes P9-D18's line of
the elements that resolve). The shell picks its layout and panels from its own Preferences page (Display › JL Shell), leaves out
the elements that don't resolve, and keeps its frame meter off unless the line says `meter=1`. The shell passes a hosted panel
only `jl_host` and `jl_slot`, so a SimPlaylist page there follows the global display style.

**The mode table** (`shellTrialMode`, from the files alone; the card's row from `shellCardRow`):

| Mode | When | Card | Switch | Back |
|---|---|---|---|---|
| Ready | no record; the layout doesn't use the shell | "JL Shell <version> is installed…" and [Switch to JL Shell…], only when `jl_shell` resolves; otherwise the install gate alone | yes | no |
| OwnLayout | a record, and the layout is the saved one: a switch that never wrote the line, or a Back that crashed before removing `state.txt` (N7) | as Ready, no note | yes, replacing the record | no |
| AlreadyShell | no record; the layout already uses the shell | "This window already uses JL Shell…", no button | no | no |
| InShell | the layout is the line the switch wrote | "Using JL Shell since <date>…", "JL Shell isn't loaded…" when it doesn't resolve, the way back by hand; [Back to My Layout…] [Show Saved Layout in Finder] | no | yes |
| InShellEdited | the layout uses the shell and is neither the line nor the saved one, or there's no layout where one was saved | as InShell, plus "Going back keeps that version as UI-Layout.shell-edited.txt", or, with no layout, that it was removed and there's nothing to keep (P9-L) | no | yes, keeping the layout first when there is one |
| LayoutChanged | the layout doesn't use the shell and is neither the line nor the saved one: the user changed a classic layout after a record was left behind (a manual restore, a crash, a `state.txt` that couldn't be removed) (N17, D297) | "Your layout changed since the last trial" and what each button keeps; [Switch] when `jl_shell` resolves, [Back], [Show Saved Layout in Finder] | yes, keeping the older saved copy as `UI-Layout.saved.previous.txt` first | yes, keeping the current layout as `UI-Layout.shell-edited.txt` first |
| BackupDamaged | the record can't be read, or the saved copy is missing or doesn't match it | the saved layout doesn't match its checksum; [Show in Finder] | no | no |
| Error | `UI-Layout.txt` can't be read: a symlink, not a regular file, over 64 KiB, unreadable | "Couldn't read the current layout: <reason>", no button | no | no |

After the page's own action a note comes first: `main_restart()` returned false ("Layout switched. Quit and reopen foobar2000
to finish.", or restored), or Back restored the layout but couldn't remove `state.txt` (RecordNotRemoved), with [Restart
foobar2000]. Switch and Back confirm in sheets on the Preferences window, and the Switch sheet, the (?) and the InShell row carry
the way back by hand with the profile's real paths, worked out at run time and shown only in the app (N8): quit foobar2000, copy
`simplaylist_shell/UI-Layout.saved.txt` over `UI-Layout.txt`, then delete `simplaylist_shell/state.txt`. When there was no
`UI-Layout.txt` before the switch (the record's `existed=0`) it says to delete `UI-Layout.txt` instead, as Back does (P9-L): the
InShell row goes by the record, and so does the (?) whenever `state.txt` decodes, in every mode but LayoutChanged, BackupDamaged
and Error included (P9-L2); the Switch sheet, the (?) with no record, and the (?) in LayoutChanged, which offers Switch and
where a record's `existed=0` followed by hand would delete the user's own classic layout (P9-L3), go by whether `UI-Layout.txt`
is there now, which the switch will record. In OwnLayout both rules agree: its layout is there exactly when the record's
`existed` says. A launch guard that restores after a crashed shell launch is not built (N8, question 7). N8 skipped it
because Switch is offered only once `jl_shell` resolves; D440 (P17) amends that: the install's restart question may switch
before the shell has loaded once. A shell that then fails to load is the case the design already meets: the resume note
reopens the page with the InShell row ("JL Shell isn't loaded"), Back and the way back by hand. A shell that crashes while
hosting is the same risk with or without the amendment, as resolving never proved hosting.

**The install** (P14: a set of components). One click installs what JL Shell's default layout needs from the suite and isn't
there yet, with one confirmation, the downloads in sequence and one restart:

| Member | Component file | Tag | Asset | Minimum | Loaded when |
|---|---|---|---|---|---|
| JL Shell | `foo_jl_shell` | `shell-v` | `foo_jl_shell.fb2k-component` | `kShellMinVersion` (0.2.0, the design's example: it must be the shell's first release) | `jl_shell` resolves (N14) |
| Album Art | `foo_jl_album_art` | `albumart-v` | `foo_jl_album_art.fb2k-component` | 1.2.0 (the Hero view) | its `componentversion` entry |
| Playback Controls | `foo_jl_playback_controls` | `playback-controls-v` | `foo_jl_playback_controls.fb2k-component` | 0.2.0 (the stacked bar) | its `componentversion` entry |

Not by an element name for the companions: `playback-controls`, with a hyphen, is foobar2000's own element. A member is
available when it is loaded and its version is at least the minimum: the loaded version from its `componentversion` entry,
else the bundle's on disk, and loaded alone when neither can be read. Per member the state is jl_dependency's `gateState`; the
set's follows the core's order: Working while the set runs, Available when every member is, another dependent's lock
(BusyElsewhere, "A suite component is being installed from <holder>...", one `lockHolder` call: the lock is one file for every
component), the last failure, then any member Missing, any TooOld, otherwise RestartPending. A click installs the Missing and
TooOld members in table order, plus those foobar2000 did not load after the last install's restart; a member waiting for a
restart is skipped.

`simplaylistShellDependency()` returns `SimPlaylistShellSetManager`, a subclass of jl_dependency's `JLDependencyManager`. The
shared gate reads only the manager's public properties (`state`, `message`, `progress`, `installedNote`, `descriptor`) and calls
only its public methods (`refresh`, `startInstallFromWindow:`, `restartFoobar`, `cancel`, `openReleasesPage`); the subclass
overrides all of them and `needsGate` and `resumeAfterLaunch`, none calling super, so `shared/jl_dependency/` stays as it is
(P9-D16). Its descriptor's `displayName` is the list of members a click installs, so the gate's button reads "Install JL Shell,
Album Art and Playback Controls...". The superclass's `initWithDescriptor:` isn't in its header: a category declares it, and
`simplaylistShellDependency()` checks that the selector exists before calling it; if it ever doesn't, it falls back to
jl_dependency's own manager for JL Shell alone and says so in the console.

The flow is `shellSetAdvance`, a pure reducer the manager feeds with what happened and follows. Each member's release is looked
up in table order (`JLComponentInstaller lookUp`); a companion whose release isn't found is left out and named in the
confirmation, and stays Missing afterwards; JL Shell's own lookup failing fails the set before anything is downloaded. Then one
confirmation (P17) shows a table as the alert's accessory view (`SimPlaylistShellSetConfirmView`, frame-based, 340 to 420 pt
wide): a row per member with its name, its version ("1.0.1 → 1.2.0" for an update) and its size, the asset and the release's
tag as each cell's tooltip, and a skipped member's row across the version and size columns; under it a note with the
repository and the checksum, the folder on one line cut in the middle, and the restart. The note's wrapping lines carry a
word joiner after each hyphen and slash, so the repository's name and "SHA-256" never break mid-word. While it is up the gate shows Working, "Waiting for confirmation...", and a second click does
nothing. Then the installs, one after another, each step shown as "Album Art (2 of 3): Downloading" on a bar across the set (an
installer's unknown fraction stays unknown). A failure stops the rest and names the member; members installed before stay
installed and show as waiting for a restart, so Try Again installs only what is still missing. Cancel asks the step in flight to
stop, and the run stops once it reports back, whatever it reports: an install already moving its bundle into place finishes.
After each member installed, the resume note is written again; after the last, one restart question names every member waiting.
Where the card's row would offer Switch (a mode a switch may start from) and JL Shell resolves or waits for this restart, the
question offers the switch with it (P17, D440, `shellSwitchOfferedWithRestart`): [Switch and Restart] (Return), [Restart
Only], [Later] (Esc), with the way back by hand as the card's Switch sheet gives it. Not when JL Shell was among the members
foobar2000 did not load when the run started: that reinstall gets a plain restart first. Otherwise [Restart Now], [Later].
The resume note is written again just before either restart, so a sheet left up past the note's ten minutes still reopens the
page. Switch and Restart is the card's own path, ShellTrialService's `performShellSwitchAndRestart()`; anything but Done is
said in a sheet and nothing restarts, the gate still offering its restart. Then `SimPlaylistShellSwitchedNotification` lets an
open page lay its card out again, with the card's note when the restart didn't run (the gate's own notification can't: the
page skips a layout while the gate keeps its height). The restart is `restartForShellTrial()` (P9-D19, no `/usr/bin/open`
fallback); when it doesn't run the gate says to quit and reopen.

The resume note is the core's format (`jl_dep::encodeResume`) under SimPlaylist's own key, `jl.dependency.simplaylist_set`,
inside jl_dependency's config domain that the probe's footprint check reads, and apart from the core's `jl.dependency.resume`
that Waveform Seekbar uses: component `foo_jl_shell`, dependent SimPlaylist, the page, and in the version field every member
waiting for a restart, this run's and earlier ones', as `<component file> <version>` joined by `;`. At launch it is deleted on
read, then checked fresh (ten minutes), then acted on: after 1.5 s each member it lists is checked available; the gate says "JL
Shell 0.2.0, Album Art 1.2.0 and Playback Controls 0.2.0 installed.", or fails with "Installed, but foobar2000 did not load
Album Art.", and Try Again then reinstalls exactly those members; the page reopens. There is no compatibility with the note of
the single-member flow: Try JL Shell has never been released.

The network is jl_dependency's installer's own, off main, only after a click on Install: the GitHub API and the release's
download hosts, drafts and prereleases skipped, a SHA256SUMS check, an archive listing, a tree walk and codesign, installed with
`rename(2)` under a lock in `<profile>/.jl-install/`. The gate's fallback text names the releases page and Preferences ›
Components; its Open Releases Page opens the repository's releases page.

**What the companions must provide** (D420: their releases come after the shell's release script, with its SHA256SUMS upload,
is on main): Album Art 1.2.0 and Playback Controls 0.2.0 as normal releases, neither draft nor prerelease, tagged as the table
says, with their asset and SHA256SUMS; Playback Controls' entries in `release_component.sh` and `package.sh` (its folder is
`foo_jl_playback_controls_ext`, its tag prefix `playback-controls-v`), added on dev/playback-controls after the shell merges.

**What the shell must provide** before the card can install it (p9-design section 5; nothing of it is on main or on any branch
yet, checked 2026-11-20):
1. The shell component committed (the spike is untracked).
2. `SHELL_VERSION` in `shared/version.h`.
3. `release_component.sh`'s entries (`COMPONENT_MAP`, `VERSION_MAP`, `DISPLAY_NAME_MAP`) and `package.sh`'s, and `--latest=false`
   for the shell: the script runs `gh release create` without it, so a shell release would become the repository's Latest.
4. The SHA256SUMS upload on main (787b75c, on dev/bpm only today): jl_dependency refuses a release without it.
5. A normal release, neither draft nor prerelease, tagged `shell-v<version>` with `foo_jl_shell.fb2k-component` and SHA256SUMS:
   an ad hoc signed bundle whose executable is `foo_jl_shell` and whose `CFBundleShortVersionString` is at least `kShellMinVersion`.
6. The `FB2KUpdateSource` Info.plist key.
7. A stable element name `jl_shell`, matched with its aliases ("JL Shell", "jl-shell", "foo_jl_shell"), that builds its
   window from a bare `jl_shell` line, taking the layout from its own Preferences (D347, built for 0.2.0 in P11 and not yet
   measured in the app; 0.1.3 read the regions from the line); the page instantiating SimPlaylist with
   `jl_host=shell jl_slot=page`; and `componentversion` naming the file `foo_jl_shell`.
   [measured 2026-11-19 and 2026-11-20, D301, D303, D306] The daily 0.1.3 build, added to a run copy, resolved as `jl_shell`,
   reported version 0.1.3 under that file name, and hosted SimPlaylist with `host=1 slot=page`.

Items 1-5, whether a shell release may become Latest, and the order (the shell's release, then the card's live install check,
then SimPlaylist 2.0) need the user's approval (D251).

Untested in the app: the card, the sheets, a real switch and restart, and the install, which has nothing to fetch until the
shell's, Album Art's and Playback Controls' releases exist. The sandbox has run the switch and Back in the real host (R2 held: the host keeps an outside write to
`UI-Layout.txt` through its quit) and lays the card out in every mode; `main_restart()`'s return on the Mac and whether its quit
rewrites the file are hands-on checks (N14).

## Not done yet

- `jl_slot`: parsed, no presentation per slot.
- `jl_bind`: `guid:{…}` binds a panel (W5), and from W7 a band above its column header names the playlist ("The band"
  above); Preferences' Layout Lines box copies a playlist's line. From W14 the role binds show the play router's playlists
  ("Role panels" above); "Playing from …", Save and the echo come with W17.
- `jl_theme`: no theme service exists. When one lands, the title and subgroup text attribute dictionaries in
  `SimPlaylistPlanPainter.h`, static today and correct because they hold dynamic system colours, have to be rebuilt per view on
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
- `docs/OPEN_PATH_PROBE.md`, "Shell trial": Try JL Shell's switch and Back in the real host, three launches on a run copy with
  JL Shell added, R2, and a fault run for each step of both. "Preferences": the card laid out in every mode, light and dark.
- Tests: `ShellTrialTests` (the record, the line, `layoutUsesShell`, every mode and the card's rows), `ShellTrialFilesTests`
  (round trips byte for byte, the write order, each crash point, refusals, in a temporary folder), `ShellDependencyTests` (the
  release pick and the gate's rules on fixture JSON), `SimPlaylistPrefsPageTests` (the card fits in every mode).
