# Display styles

Phase 6 (`V2_PLAN.md` §3.3): one global Display Style setting with three values. **List** is today's look and the default.
**Rows** (experimental) has tall rows with the group's cover in each. **Grid** (prototype) has one tile per group and opens a
group's tracks under its row of tiles. Switching style never detects again: it derives the rows again from the groups
already in memory and keeps the same track in view. This describes the code as built. The design is
`code-reviews/2026-11-05-v2/p6-design.md` (D185), its decisions D166-D184 and the run's D186-D196 are in
`code-reviews/2026-11-05-v2/decisions.md`, and how it was built is in `docs/DEVLOG.md`, Y1 to Y16.

Elsewhere:

- `docs/VIEW_BOUNDARY.md`: the view's protocols, the frame and the gates, Rows' and Grid's methods among them.
- `docs/ART_LOADING.md`, "Sizes per display style": what each style asks the art cache for.
- `docs/OPEN_PATH_PROBE.md`: the styles trial ("Trial kind styles"), the styles shot set ("Styles sets"), the style pin
  ("Settings: the config overlay") and `--style` ("Display style" under Timing).
- `docs/SHELL_HOSTING.md`, "jl_chrome": the column header is hidden in Rows and Grid, whatever `jl_chrome` says.

## Where the code is

| File | SDK | What it does |
|---|---|---|
| `Core/DisplayStyle.h` | no | The value, the loader's accept and clamps, Rows' and Grid's constants, `styledViewSettings`, `anchorAcrossStyles`, `anchorAtOrBelowTop` |
| `Core/GroupLayout.{h,mm}` | no | `DisplayPolicy::displayStyle` and `deriveStyledDisplayLayout`, which `deriveDisplayLayout`'s first line returns into for Rows and Grid |
| `Core/GridLayout.h` | no, and no Foundation | Grid's geometry: columns, tile rows, the open block, hit tests, anchors, key moves, drops, the art window, the detection window's points per track |
| `Core/GroupColumnShown.h` | no | The group column the panel shows: 0 in Rows and Grid, never stored, no gesture |
| `Core/DisplayStyleOptions.h` | no | The nine choices of the menu and the Preferences box, `applyChoice`, `choiceMatches`, the key writes |
| `Core/StylePreview.h` | no | The live preview's session and pin, and the pin a run of committed switches keeps (D190) |
| `UI/SimPlaylistView+Styles.h` | no | The view's style state (a class extension, Grid's as one `GridViewModel`) and each style's entry points (a category per style) |
| `UI/SimPlaylistView+Rows.mm`, `UI/SimPlaylistView+Grid.mm` | no | Rows' and Grid's draws, art plans, art marks; Grid's hosting of the core's viewport, input and drops. The rules are `core/simplaylist`'s `RowsViewModel`, `GridViewModel` and `GridPaintRules` |
| `UI/SimPlaylistView+ListParts.h`, `UI/SimPlaylistViewDrawing.h` | no | List's private methods the style files reuse (declarations only), and copies of the file-static drawing helpers they need |
| `UI/SimPlaylistView+Links.{h,mm}` | no | The Artist and Album links in List and Rows, none in Grid (unified-search S43, K6); what the Rows file draws of them it asks from here |
| `UI/SimPlaylistView+Edit.{h,mm}` | no | In-place tag editing (S47) in List and Rows, none in Grid. Rows' title and artist lines are texts of their own beside its columns: `BrowserLinks::kTitleLinePlace` and `kArtistLinePlace`, placed by `rows_cellForIndex:place:text:` |
| `UI/SimPlaylistStyleMenu.{h,mm}` | no | The Display Style submenu and the standalone menu; the menus' delegate, which drives the preview |
| `UI/SimPlaylistController+Styles.{h,mm}` | header no, .mm yes | The menu's host: the preview steps, the pin, the commit's key writes |
| `Integration/SimPlaylistSettingsLoader.mm` | yes | Reads the three keys; `storeDisplayStyleKeyWrite`, the one key mapping the menu and Preferences write through |
| `UI/SimPlaylistPreferences.mm` | yes | The Display Style box |

## The model

**One raw group model, three derived layouts.** Detection builds one `GroupLayout` per playlist, as before. The style is a
field of the derive's policy, not of the groups, so a switch changes what is derived from them and never what was detected.

- **The settings.** `SimPlaylistSettings` has three fields in its kLayout block: `displayStyle` (0 List, 1 Rows, 2 Grid),
  `rowsGroupHeaders` (1 light, 0 none) and `gridTileSize` (0 small, 1 medium, 2 large). They are kLayout whether their
  style is showing or not, and none is in `groupSpec()`, so no style change is kGrouping (D169). `sizeof` went from 136 to
  160; both `static_assert`s and `diffSettings`' field table hold it.
- **The loader** accepts a style only from the commit where it can draw (List, then Rows at Y4, then Grid at Y9). Any
  other stored value, a later build's style after a downgrade among them, reads as List. The two options clamp
  (`acceptedRowsGroupHeaders`, `acceptedGridTileSize`).
- **`DisplayPolicy.displayStyle`.** `displayPolicy()` copies the setting in one added line. `deriveDisplayLayout`'s first
  line returns `deriveStyledDisplayLayout(raw, policy, estimatedK)` for anything but List, so List's derive body is
  untouched (D170). The styled derive takes the raw layout's own group starts and headers, empties the subgroup arrays,
  gives a zero count and zero padding for every group (the model's precondition), and adds estimated groups every K tracks
  with zero padding, the detected range as List has it.
- **`styledViewSettings(settings)`**, the one fold the view's pixel metrics come from. The identity for List, tested field by
  field (`DisplayStyleTests`). Rows: `rowHeight` 40, 48 or 56 pt by display size, `headerHeight` 25, 28 or 32, and the
  model's header style 0 (light) or 3 (none). Grid: header style 3, List's `rowHeight` kept for the open group's rows. The
  controller passes `styledViewSettings(_settings)` through `-applyViewSettings` with separate background and finish
  flags. It keeps and diffs the settings as loaded and derives with `displayPolicy(_settings)`.
- **`PlaylistLayoutModel` is shared.** Rows feeds it Rows' metrics (D171): a row is a track or a light header, so hit
  testing, keys, selection, drops, the anchor API and the benchmark checksum carry over. Grid feeds it header style 3 with
  no padding and no subgroups (D172), so a model row is a playlist index and every outside user of the row API (the
  selection, the decorations, the controller's focus echo, double-click and Return, the drop's insertion index) works
  unchanged. Only Grid's pixels, hit tests and drawing come from `GridLayout`.

**The switch.** `handleSettingsChanged:` loads the settings and diffs them: kLayout. `applySettings:classes:` captures the
anchor and re-bases it for a style change (below). `applySettings:classes:anchor:` sets the group column (hidden in Rows and
Grid, D173) and lays the column header out (shown iff `showsHeader(host) && styleShowsColumnHeader(style)`) while the view
still has its old rows, then hands the view the styled settings, then `endSettingsChange`: `push(*m_raw)`, the derive,
`applyDisplayLayout`, the anchor applied. No `redetectKeeping`, no duration walk, no read of a track, no cache cleared.
List's column-value cache is kept; Rows' text, its columns' values included, has its own cache (`rowsTextCache`).

## What each style does

| | List | Rows | Grid |
|---|---|---|---|
| Geometry | the model as before | the same model at Rows' metrics | model row = playlist index; pixels from `GridLayout` |
| Column header, group column | shown | hidden | hidden |
| Hit testing | y; the group column by x | List's code, with no group column | `hitTest(x, y)`: a detected tile, the open group's header, an open track, or nothing |
| Covers | the group column | the group's cover in a cell left of every track row (x 6), detected groups only | one per tile; an estimated tile is an outline with nothing looked up |
| Text | the user's columns | title over artist, then Rows' own columns in a band that ends 8 pt from the right edge ("Rows' columns" below); ungrouped text from x 8 | a two-line caption: the group header with its duration and badge. The open group's rows are List's rows with the user's columns |
| Group header | as before | light: header text, duration and badge, a one-device-pixel rule above (none at the document's top). None: no header rows | caption under each tile; the open group's header row |
| Selection | by index | by index, fills from x 0 | by index; a 3 pt accent ring round the cover when all of the group is selected, 1 pt when part is |
| Echo (W17, D225) | the playing row's fill at half its alpha, "▷ " before the first column's text | the same from x 0, "▷ " before the title | an outlined play badge on the group's cover; the open group's rows as List's |
| Keys | as before | List's (Page = visible height over the row height) | Left/Right: the previous or next group. Up/Down: a column up or down, through the open group's tracks a track at a time. Page, Home, End. Cmd+Down opens the focused group, Cmd+Up or Escape closes it. Every other key is List's |
| Click | as before | List's | selects the group (Cmd toggles, Shift extends); a plain click with no drag opens or closes it. A plain press on a tile whose group is all selected, with more selected besides, keeps the selection so a drag carries all of it, and selects the group alone as the mouse comes up with no drag (List's rule for a track). A double-click plays from the group's first track (`activateIndex`) and leaves it open |
| Right-click | as before | as before | on a tile: its group selected unless all of it is, then the menu for the selection |
| Drop | ±32-row boundary scan | the same, bar from x 0 | in a gap: before the next group (a vertical caret); in the open list: List's boundary (a bar); past the last tile: the end |
| Ungrouped playlist | as before | no cells, text from x 8 | every track as a List row, no tiles |
| Detection window | `rowHeight` | Rows' `rowHeight` | `windowPointsPerTrack` (below) |

### Rows' columns

Rows has a column set of its own (unified-search S44, K3): `rows_columns`, beside List's `columns`, over the same catalogue of
custom columns. With nothing stored it is Duration alone, worked out and not written, and Rows draws as it did before K3.

- **The band** (`Core/RowsBand.h`, pure, `RowsBandTests`): the built-in Duration alone is sized to each row's text. Any
  other set has a slot of the stored width per column, 20 to 400 pt and 12 pt apart, the same on every row. In a narrow
  panel columns go from the left until the text has 160 pt; the last one shrinks to 40 pt before it goes too. Duration
  alone never does.
- **The text** comes whole from `rowsTextForIndex:`: title, artist, then a value per column. A built-in column's "?" is
  blank here (`ColumnDefinition`), where List draws "–".
- **When it's read:** a panel loads the set as its style becomes Rows, before the view takes the settings, and a
  `SimPlaylistColumnsChangedNotification` that names one set reloads that set only. A style preview only reads it.
- **Links:** a column that shows only `%artist%` or `%album%` is a link in Rows too, where its text is.
- **Preferences:** the Columns page (`UI/SimPlaylistColumnsPage`) edits both lists; Rows has no header to edit them from.

The look values (cell and text positions, the caption's font, the ring, the play badge) are provisional until the hands-on
look (D168, D189, D193).

## The dispatch table, as built

The view stays one class, SDK-free and the only writer of its frame. Rows and Grid live in their own category files; each
List method that hands over gains one added line, either a first-line guard that returns or an inserted line that doesn't.
This is what `SimPlaylistView.mm` holds against c624231 (91 lines added, none removed or changed).

| Entry point in `SimPlaylistView.mm` | Rows | Grid |
|---|---|---|
| `#import` | `SimPlaylistView+Styles.h` | same |
| `commonInit` | 2 inserted lines: `rowsTextCache`, count limit 1,000 | — |
| `takeSettings:` | 2 appended lines: the style and the tile size | same |
| `clipFrameDidChange:` | — | inserted at the top: `grid_clipFrameWillChange` (the outermost call captures the anchor with the layout built for the old width). Inserted after `updateDocumentSize`: `grid_clipFrameChangeEnded` (scrolls the anchor's item back if the column count changed) |
| `applyDisplayLayout:` | — | inserted, in any style: the open group kept while a detected group still starts at its first track and that index still gives the track it opened on |
| `clearFormattedValuesCache` | appended: `rowsTextCache` emptied | same |
| `calculatedContentSize` | `{0, model height}`: the document is the clip's width | `grid_contentSize`: `{0, GridLayout height}` |
| `yOffsetForRow:`, `rectForRow:`, `rowAtPoint:` | — | `grid_yOffsetForIndex:`, `grid_rectForIndex:`, `grid_indexAtPoint:` |
| new `windowPointsPerTrack` | `rowHeight` | `grid_windowPointsPerTrack` |
| new `reloadGeneration` | the layout generation, for the switch pin (Y14) | same |
| `anchorIndex:offset:` | — | `grid_anchorIndex:offset:`: the hint, else `anchorAt` |
| `scrollToPlaylistIndex:pixelOffset:` | — | inserted at the end: `grid_noteAppliedIndex:offset:` records the hint |
| `drawPlanInRect:` paints `core/simplaylist/RowPaintPlan.h` | the same | the same, the tiles and the open album by `grid_drawTilesOf:inRect:` |
| `prepareArtForDraw` | `rows_prepareArtForDraw` | `grid_prepareArtForDraw` |
| `configuredArtSize` | `rowsArtSide` | `gridCoverSide` |
| `artColumnRectInView`, `markArtColumnOutsideView` | `rows_…`: `ArtColumnMarks` with the cell column | `grid_…`: the visible rect; the full width outside it |
| `tracksMayHaveChanged` | — | 3 inserted lines: the tile press dropped with List's, a double-click's tile dropped, the anchor hint kept only while its index gives its track (D194, D196) |
| `dropPress` | — | inserted: the tile press and the double-click's tile dropped; the anchor hint dropped and its track let go of, and the open group's track, as the quit calls it (a host handle mustn't outlive `on_quit`) |
| `setPlaylistToken:` | — | 3 inserted lines, in any style: the open group closed and its track let go of, the tile press and double-click's tile dropped |
| `mouseDown:` | — | guard: tiles, the open header, estimated tiles. Open rows, gaps and a Ctrl+click fall through to List's body |
| `mouseUp:` | — | inserted first line: a plain single click with no drag on a tile selects its group alone if its press kept a multi-selection, then opens or closes it; List's body then commits a held click and sends a double-click's `activateIndex` |
| `rightMouseDown:` | — | guard for detected tiles |
| `keyDown:` | — | guard: arrows, Page, Home, End, Cmd+Down, Cmd+Up, Escape; with no groups, none of them |
| `invalidateDropIndicatorAtRow:`, `dropRowForInfo:` | — | `grid_invalidateDropIndicatorAtRow:`, `grid_dropRowForInfo:` (`GridLayout::dropTarget`) |
| probe only: `probeRowsInRect:first:last:`, `probeEstimatedGroupInView`, `probeEachArtRectInView:` | `probeEachArtRectInView:` | all three |
| probe only, new | `probeDisplayStyle`, `probeShownRectOfDrawnArt:`, `probeRowsColumnsDrawn` (K3) | `probeGridColumns`, `probeGridTileRect:`, `probeGridArtWanted:visible:bytes:`, `probeGridToggleGroupAt:`, `probeGridOpenStart`, `probeGridGroupStartBeside:` |

Where the code differs from the design's table (p6-design §2.2):

- **Grid's state is one struct ivar**, `GridViewModel` (`core/simplaylist`), not separate ivars (D193). Its group starts are shared by
  `shared_ptr`, copied from the model once per layout generation.
- **Rows' content size** has no floor of its own: `-updateDocumentSize` already sizes no smaller than the clip.
- **Lines the design didn't list:** the open group kept across a push (`applyDisplayLayout:`, from §2.4's text), the tile
  press and double-click resets in `tracksMayHaveChanged`, `dropPress` and `setPlaylistToken:` (D194), the hint's check in
  `tracksMayHaveChanged` (D196), `reloadGeneration` (D190's pin, Y14) and the probe's Grid readouts (Y10, Y11).
  `setPlaylistToken:`'s lines run in every style, so a switch to List and back never finds another playlist's group open.
- **Right-click on a tile** asks the menu for the selection, as List's right-click does (D193). **Escape and Cmd+Up** are
  taken in Grid with nothing open; Cmd+Down, Cmd+Up and Escape move focus only (D193). Keys onto an estimated tile move the
  focus and leave the selection (D194).
- **The data source gained two `@required` methods**: `rowsTextForIndex:` (Y5, asked only by Rows' draw) and
  `prepareDecorationsForGroupRange:` (D194, asked only by Grid's draw, for the badges in its captions and open header, as
  Grid's model has no header rows to name a group).
- **The group column and gesture rules** are a pure header, `GroupColumnShown.h`, so a suite can test them; the columns
  controller (SDK) goes by it (D189).

## The L-rule, and how it was enforced

**List's code was left as it was** for all of phase 6 (D182): zero diff in List's model files, additions only in
`SimPlaylistView.{h,mm}`, `GroupLayout.{h,mm}` and `SimPlaylistRowProvider.mm`. What held it:

- **`Scripts/check_list_paths.sh`** (Y2, C1), a `run_tests.sh` suite from Y2 to Y15, so every `build.sh` and
  `build_probe.sh` ran it. Each guarded file is pinned by its git blob id at c624231, not the commit, as the pre-merge rebase
  rewrites commits and a blob id survives it. 18 files had to hash to their recorded ids; 5 had to show no removed or changed
  line in `diff -U0` against theirs. A negative control of its diff parser runs first. **Y16 took it out of the build's suite
  list** (C1), so phases 7-8 and bug fixes can edit List's code. The script stays, as the record of phase 6's guard, and runs
  by hand: `./Scripts/check_list_paths.sh`. At Y16 it still passes: 18 unchanged, 5 additions only.
- **List's goldens** (`SimPlaylistViewListGoldenTests`, Y2 and its 2x fix), recorded on c624231's product code: List's
  geometry and input as FNV-1a 64 checksums over 96 cases, and a third table at a 2x backing scale. They stay as ordinary
  tests; re-recording takes a logged decision.
- **Same-process round trips:** `SimPlaylistViewRowsTests` and `SimPlaylistViewGridTests` draw List, switch the view to the
  style and back, and hold List's bytes equal.
- **The classic set at every batch tip** (D187, D191, D195, D196): shots 29 of 29 against `s18-tip`, `--listops` the same as
  `p4-base`, the timing, knob, estimated, edits, smoke, shell and panels trials, the benchmark checksum 4419639474.
- **Reading the diff.** Each guard in the table above is one line; the suite counts lines, so what a line does was read.
- **The probe pins List** (D183): the sandbox clones the daily profile, so a run-wide pin answers the three style keys
  with List unless a trial sets them, and the classic shots' `base_settings` has `display_style: 0` outside the set's
  identity (still `1fb6b587a552`).

## Grid's geometry

All in `GridLayout.h`, with the constants from `DisplayStyle.h`. Points, y down.

- **Across.** `columns = max(1, floor((W - 2 margin + minGap) / (side + minGap)))`, margin 16 and minimum gap 16. The spare
  width is spread into the gaps, so the first column starts at the left margin and the last ends at the right one. One
  column has no gap. Cover sides: small 120, medium 160, large 200 pt (D175); a medium column is 176 pt.
- **Down.** A tile row is the minimum gap, the cover, 6 pt, and the caption (two lines of the caption font, plus 4), the
  same height at any width. Under the open group's tile row comes its block: a header (List's row height plus 10), its
  tracks at List's row height, then a 12 pt pad. After the last tile row, the minimum gap.
- **No groups.** Every track is a row at List's row height from y 0, across the width, drawn as List draws an ungrouped list.
- **Estimated groups** are tiles like any other, drawn as outlines: never hit, never opened, never planned for art. Keys can
  focus one.
- **The height changes only** when the column count changes or a group opens or closes. Within a column threshold a width
  change only respaces the tiles and redraws.
- **Costs.** Every query is O(1) but finding a track's group, a binary search over the starts, O(log G). The layout is
  rebuilt lazily when the layout generation, the clip's width, the tile size, the display size, the row height or the
  open group changes.
- **The detection window** (D178): `windowPointsPerTrack` is a tile row's height over (columns × 8), floored so the window
  reads no more than 1,024 tracks after its target (it also reads 64 before and extends to whole groups at both ends). It
  is sized from a one-group layout at the clip's width, so an ungrouped playlist in Grid reads up to the cap (D193).

**The frame rule** (`VIEW_BOUNDARY.md`, "The frame"): no width input changes the height in List and Rows. Grid has two
height triggers, a clip width that crosses a column threshold and a group opening or closing. Both are inside the view,
both size through `-updateDocumentSize`, and both keep the anchor. The session never sees a width (D176).

## Grid's anchor rule

- **Capture** (`-anchorIndex:offset:`). The hint while it holds: the last `-scrollToPlaylistIndex:pixelOffset:` in Grid,
  valid while the viewport's top, the clip's width, the open group and the hint item's own top are as it left them, and
  while its index still gives the same track (`-tracksMayHaveChanged` checks it). A reload that moves nothing doesn't end it
  (D196): the open's last reload once moved the generation after the restore, and a correction that re-flowed the tiles
  then captured another track. Otherwise `anchorAt(top)`: the first item whose top is at or below the viewport's top, at an
  offset of 0 or less. In a tile row that is the first track of its leftmost tile whose group isn't open; the open group's
  tracks are items of their own. With nothing below the top, the last item, at an offset above 0.
- **Restore.** `yOfIndex(index) + offset` through the unchanged `-scrollToPlaylistIndex:pixelOffset:`. A track in a closed
  group lands on its tile row; a track in the open group on its own row. The scroll records the hint.
- **Width change.** `-clipFrameDidChange:`'s first line captures with the layout still built for the old width (outermost
  call only: a scroller showing or hiding re-enters). After `-updateDocumentSize`, if the column count changed, the anchor's
  item is scrolled back to its screen y; if not, only the spacing changed and a held hint takes the new width.
- **Open and close.** The clicked tile row keeps its screen y. An open whose block would end below the view scrolls down
  only as far as keeps that tile row's top in view. A group opened beside the anchor's moves neither the top nor the
  anchor's item, so the hint holds.
- **Across styles** (D177, D190). The controller, not the view: before the re-base it takes the first track at or below the
  viewport's top (`anchorAtOrBelowTop`), then `offset = min(offset − headerGrowth, 0)`, where `headerGrowth` is +H when the
  column header goes away and −H when it comes back. From List or Rows into Grid the track's tile row lands at the top; from
  Grid into List or Rows the track lands at most one tile row below it. The pin a switch takes is kept while the viewport
  stays where the switch left it (`StyleSwitchPin`: top, clip size, document height, `reloadGeneration`), so a run of
  switches with no scroll re-bases from the first anchor and comes back to the same track and offset. A partly hidden top
  row with header or padding rows after it can land up to that header and padding's height off, the track still in view
  (D190). Until the user scrolls, a capture in Grid gives the anchored track rather than its tile row's first track; the
  same tile row lands at the top (D196).
- **The open group** is kept by a push while a detected group still starts at its first track and that index still
  gives the track it opened on (the delegate's track, as a press holds one), else closed; closed on a playlist switch;
  kept across a switch to another style and back. An edit moves no index: one that removes the open group, removes its
  first track, or puts tracks in or takes them out before it closes it, and never shows the group now at that index
  open. The open group isn't followed to its new index. A correction changes no track, so it keeps it.

## The picker, the preview and the pin

- **Where.** A Display Style submenu after Sort in the track menu (v2 and v1 builders), last in the column header menu after
  a separator (the header shows only in List), and in Rows and Grid a standalone menu with the same items on a right-click
  that names no track: empty space with nothing selected, or a panel with no playlist or one that isn't the active one
  (`rightClickMenu`), so Rows and Grid stay switchable. List keeps nothing there (D180). Three sections, each a disabled
  title item (the macOS 12 target has no `sectionHeaderWithTitle:`) with its options indented: List (Classic SimPlaylist)
  with its four header styles in Preferences' Header Display titles; Rows (Experimental) With / Without Group Headers; Grid (Prototype) Small /
  Medium / Large Tiles. One check mark, by the stored settings. No option can reach kGrouping (`DisplayStyleOptionsTests`,
  over 810 stored states).
- **Choosing** writes the style key and its option's key (`storeDisplayStyleKeyWrite`) and posts
  `SimPlaylistSettingsChangedNotification`, as Preferences' Header Display does: every panel applies the kLayout difference
  and none detects. The panel the menu was on already shows the choice, so its own load finds nothing to apply.
- **The live preview** (D179, Y14) runs in the panel itself. `SimPlaylistStyleMenu` is the delegate of every menu it builds:
  `menuWillOpen:` begins or resumes the session and cancels a pending revert; a highlight asks for the preview after 80 ms
  in the run loop's common modes, a later highlight replacing a waiting one; `menuDidClose:` asks for the revert a run-loop
  turn later, which an action or a reopening cancels. The controller's return from a menu it popped asks the style menu
  for the session's end a turn later (`-menuTrackingDidReturn`), which a reopening cancels too, so a menu opened again at
  once keeps its preview. A step is the stored settings with the choice taken
  (`StylePreview::preview`), through `applySettings:classes:anchor:` with the pin's anchor: no config write, no notification,
  so no other panel moves. It marks `SPL_MARK(style_preview, ...)` instead of `settings_applied`, and ends with
  `[window displayIfNeeded]` and `[CATransaction flush]`, C2's fallback, in from the start. A load from another panel
  mid-preview keeps the choice over what's stored (`overlay`). Art goes by the normal plan, held by the 150 ms size hold.
- **The pin.** The right-clicked track (on a header or padding row, its group's first track; in Grid the tile's group
  start), read with `-offsetOfPlaylistIndex:offset:` so it keeps its screen y. From the column header menu, the first
  selected track in view.
  From the empty-space menu, or with no selected track in view, the held switch pin while it holds, else the capture
  (`StyleSwitchPin::heldOr`). The preview never scrolls to a selection off screen. A revert applies the pin exactly. An
  edit to the pin's playlist while the menu is open moves the pin with its tracks, through the deltas the session holds
  its position through (`StylePreview::movePinThrough`), and ends a held switch pin (an edit's refresh isn't a switch's).
  After a switch to another playlist while the menu was open, a step applies no anchor, and neither the commit nor the
  revert keeps the pin held for later switches (`holdCommitted`, `keepThroughRevert`): its index names another track.
- **The columns.** A step from or to List hides or shows the group column, and the fit after it writes stretch widths for the
  new room. So the session holds the columns' widths as it found them, with their room, and puts them back after every step at
  that room (`ColumnFitter -holdWidthsAtRoom:`, `-restoreHeldWidthsAtRoom:`, Y14's fix). Putting them back can bring back a
  horizontal scroller the fit removed (legacy scrollers), which shortens the clip after the anchor was applied; the step
  then applies the anchor again. A session that begins in List holds its horizontal scroll too, which Rows and Grid take
  to 0, and puts it back whenever a step, the revert or a commit lands in List; the header follows. Resting on Rows or
  Grid and leaving the menu leaves List's columns, its viewport and its horizontal scroll as they were.
- **The welcome sheet's preview** (P9-WP, D310). While the welcome sheet is up, each change of its Style or size pop-up is
  shown on every panel that follows the global style, through the same session: the coordinator turns the controls into a
  look, what Done would write for them against the values the sheet read when it showed (`welcomePreviewLook`, the
  display style, and the row size with its row height or the tile size), and gives it to every panel. A panel previewing
  already shows it; a panel in view with no `jl_style` and no menu's session begins its session (owner: the sheet), pinned
  by the column header menu's rule; any other, a `jl_style` panel included, keeps what it shows (`welcomePreviewStep`). A
  session has one owner: a menu opened on a panel the sheet previews on begins nothing, shows nothing and neither reverts
  nor ends the sheet's session, and the sheet's calls leave a menu's session alone. Done writes its keys as before; their
  SettingsChanged finds each previewing panel showing what's now stored (the load keeps the look over it), and the keep
  (`StylePreview::keep`, a commit step) applies nothing, so nothing is drawn again. Skip, Escape, closing the window and the
  quit revert each preview to the pin and write nothing; at the quit before the panels save their positions. A panel that
  lands or comes into view while the sheet is up joins at the next change; one that goes leaves nothing behind. Unlike a
  menu, whose tracking takes every event, the sheet leaves the panels in use while it is up (Preferences' sheet sits on
  the Preferences window; panels in other windows never wait for a sheet). So the pin holds only while its tracks are
  where the last step left them on screen, in a clip of the same size, in the playlist it was read in
  (`StylePreview::pinHolds` with `PinPlace`, D313). After a scroll, a resize, a playlist switch or a regroup that moved the
  pinned track, the next change, the revert or the keep goes by a pin read again where the panel is (`repin`, by the
  column header menu's rule), so no step jumps back to where the session began or applies no anchor in another playlist,
  and Done holds as the switch pin the one read where the panel is. A reload of the rows that moves nothing on screen keeps
  the pin, so Skip still lands exactly where the session began: a regroup that finds the same groups (playback statistics
  noting the playing track) moves only the layout's generation, and one above the view moves the clip's top and the
  document's height while the session holds the viewport's top track to the pixel. The viewport's mark less its
  generation wouldn't do: a regroup between the viewport's top and a selected track's pin moves that track on screen with
  nothing else in the mark changed, so the test reads the pin's tracks themselves (`-offsetOfPlaylistIndex:offset:`). An
  edit moves the pin with its tracks first (`movePinThrough`), so an edit that leaves them where they were keeps it too.
  D190's switch pin keeps the generation in its `ViewportMark`: it isn't moved through edits, and every edit reloads.
  The columns' widths and List's sideways scroll held at the session's start are taken again before each later change,
  the revert and the keep, when something other than a step changed them since the last step: the user's drag of a column
  or sideways scroll on that panel, another panel's or the editor's column change reaching it (a reload of the layout from
  config, `SimPlaylistColumnsChangedNotification`, which lets the hold go), a new room (`ColumnFitter
  -holdAgainIfMovedAtRoom:`, `PreviewOriginHold::follow`). So the next change and the revert don't undo on screen what
  was already saved. The menu's session notes nothing, so its hold never moves.
- **Preferences** (Y15): a Display Style box with a Style pop-up and the Rows and Grid option pop-ups, each enabled only
  while Style is its style, and a note pointing to Display Settings for List's Header Display. Each pop-up writes one key,
  the menu choice's own write, then posts SettingsChanged. No hover preview. From P9-4 the box is the Display Style card,
  with Glass background and the Welcome Sheet… button beside the style; its hint points to Headers and Groups for List's group
  headers and says a panel whose layout line sets `jl_style` keeps its own style. From P10-1 (D339) that card is gone: Display
  Style holds, after the style and its options, List's group headers (Header display, spacing controls, Show album
  duration), the column header (Size, Accent), then Glass background and the Welcome Sheet… button. Header display and both
  spacing pop-ups are enabled only under List, as Rows' and Grid's options only under their style
  (`prefsListHeaderSettingsEnabled`, `-enableSettingsForDisplayStyle:`): `styledViewSettings` replaces Rows' header style
  and height and gives Grid style 3 (no header row), and the styled derive pads no group. Show album duration (Rows' headers,
  Grid's captions), Size and Accent (a bound panel's band in every style) and Glass background stay enabled. The hint now
  says the dimmed settings are the ones the chosen style doesn't use. A panel whose `jl_style` differs from the stored
  style still reads the settings dimmed for the stored one. Rows' and Grid's options and Header display can still be
  changed from that panel's own Display Style menu (D279); Group header spacing and Album spacing only here, with Style
  set to List first, as the menu has no spacing items (accepted, D342).

## The group pattern in Rows and Grid

P9-5 and P9-6 (`docs/GROUP_SUBGROUP_DETECTION.md`, "Group Pattern: Key Versus Header"): a preset's group pattern decides where
groups break, and the header pattern only names each group, from its first track. Nothing in the styles changed for it. The
styled derive takes the raw layout's own group starts and headers, so every style shows the same groups:

- **List**: a group header per group, its text the first track's header, the group's cover from its first track (D174), and
  subgroups as before inside each group.
- **Rows**: with light headers, one header row per group, its duration (when shown) summed over all its tracks; every track row
  carries the group's cover, the first track's. A compilation joined by the pattern shows one cover down all its rows.
- **Grid**: one tile per group (D167), captioned with the first track's header and covered by its art. With the default preset's
  header, `[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]`, a compilation's caption names its first track's album
  artist. Opening the tile lists all the group's tracks.

With the option on there are only fewer groups, so Grid has fewer tiles. The `--group-pattern` trial checks the fixture's
starts in List, Rows and Grid with the option off and on (D301: the same starts in each). It reads the panel's group starts,
not its tiles: one tile per group is D167's rule, not measured here.

Rows and Grid have no column header (D173), so P9-7's header sort has no click there. A list sorted by a track field and then
shown in Grid has mostly one tile per track, as it has one group per track in List (N13).

## What is persisted

| What | Where | Note |
|---|---|---|
| `display_style` (0, 1, 2), `rows_group_headers` (1, 0), `grid_tile_size` (0, 1, 2) | configStore `foo_simplaylist_mac.*`, global | Defaults 0, 1, 1: an updated install has no key and draws List as before. A value this build doesn't accept reads as List; a downgrade ignores the keys |
| List's header style | `header_display_style`, unchanged | The menu's List section writes it, as Preferences does |
| Group column width, columns | unchanged | Rows and Grid show the group column as 0 without storing it; a fit for display is never stored, and the preview puts List's widths back |
| Layout files, scroll anchors (`scroll_anchor.g.<GUID>`), the art store | unchanged | An anchor's offset is in the pixels of the style that saved it; restored in another style it lands within one item |
| Grid's open group, the preview session, the switch pin, hover | not persisted | |

Per-panel and per-playlist styles are not stored anywhere (D166, deferred below).

## Deferred

From the design (§6):

- **Scope.** A per-panel style (`jl_style`, a read-only layout parameter) waits for phase 7, with two panels side by side.
  Per playlist, if it ever comes: configStore rows `display_style.g.<GUID>`, never the layout file (D166).
- **Rows.** Per-track covers and covers on ungrouped playlists (an album key or dedupe in the store); subgroup rows
  (per-kind heights in the model, under the checksum); user-chosen fields; the decoration icon; a queue badge.
- **Grid.** "Always albums" (a kGrouping change); subgroup headers and a cover in the open list; decorations and queue marks
  on tiles; letterboxed covers; per-tile arrival marks; Ctrl+scroll tile zoom; an animated open; several open groups, or the
  open group remembered per playlist; Focus Playing Now opening the playing group; a cover as the drag image.
- **Everywhere.** Type-to-find (none in List either); play-album semantics, which phase 7's play router (D192) replaces the
  double-click's `activateIndex` with.
- **Picker.** Thumbnails inside the menu; a hover preview in Preferences; the empty-space menu in List (D180).
- **Shell.** The grid's art code moved to `shared/` and D146's include removed (N4's second half). `GridLayout.h` is ready.
- **Cleanup.** Deduplicating the copied static drawing helpers in `SimPlaylistViewDrawing.h` and List's copies, now that
  `check_list_paths` no longer runs in the build.
- **Phase 8.** The welcome sheet's style and density choice, reusing `DisplayStyleOptions`.

From the batches:

- **Grid cold covers wait for the network** (D195, D242): the first switch into Grid took 1-11 s until every cover in view
  was drawn when many were never fetched; from the store 0.16-0.2 s. They didn't load serially, as this said before: the
  host's fetches ran 4 at a time and were 96-99% of the time, 0.3-4 s each over the share, while the serial store lane cost
  22-56 ms a switch (`code-reviews/2026-11-05-v2/grid-art-design.md`). From G2 8 cover loads go at once, overscan held to 4,
  on List's art path too (`docs/ART_LOADING.md`); the A/B is in `docs/DEVLOG.md`, 2026-11-17. A cover never fetched can't
  show sooner than its own fetch, so a cold Grid can't meet 300 ms over the share. Decoding store hits off the lane waits
  until a full-screen Grid from the store misses 300 ms.
- **Grid drops have no in-host step** (D193): unit-tested only; the host path after the drop row is List's, which
  `--listops` drives.
- **The look values** of Rows (cell, text positions, header) and Grid (caption, ring, badge, focus ring) wait for the
  hands-on look (D168, D189, D193).
- **Index 0 is not a drop boundary on its own** in Grid, unchanged (D194).
- **Rows' formatting path** (`%title%`, `[%artist%]` and the columns' patterns in the columns controller) has no unit test: it
  needs the SDK (D189). What a column's text becomes (`-rowsDisplayValue:`) is tested in `ColumnDefinitionTests`.
- **`GridLayoutTests`' O(1) counter** counts group-start reads only (D193).
- **A readout note** (D196): in the cold timing trial, `draw_r5` has no item for the seed after the correction; not
  investigated, readout only.

## Not verified in the host

At Y16, from the batches' commits and the tip gates:

- Whether the panel repaints while the menu tracks, so resting on an option previews it (`menu_preview`, P6-D's tip gate; C2:
  with no draw there, choosing applies and resting previews nothing), the order of the item's action, `menuDidClose:` and
  the menu's return, and whether keyboard highlights preview.
- The menus' look, the check mark and indentation, the standalone menu's position, a switch chosen from a menu, and the
  Preferences box's look and enabling (Y13, Y15).
- D190's viewport mark across a switch's own layout pass in the host, and the columns after a hover in a panel whose fixed
  columns are wider than it or after a column drag (Y14 fixes).
- The P6-D review's low fixes, after Y16: the empty-space menu with no active playlist, the pins across a playlist switch
  or an edit while the menu is open, the revert with legacy scrollers (checked on a real view in a scratch harness only)
  and List's horizontal scroll, and a menu reopened before the last one's end.
- Grid's live resize rate (the design's 55 fps hands-on check), Grid at full screen (draw time, art time), and Rows' three
  titleformat scripts on a first draw.
