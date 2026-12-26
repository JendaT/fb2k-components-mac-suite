# Status line host

Another component's one line of status, in a small pill at a playlist panel's bottom right, and its operations in a
popover on a click. SimPlaylist is the host, the API is `shared/jl_status_api.h`, and Intake is the first provider. This
describes the code at 5326b8ff. The design is `code-reviews/2026-11-05-v2/p9s-design.md`: its corrections C1-C10 win
over its sections, and D1-D14 below are its decisions. Three-digit D numbers are the project's decision log.

**Untested in the app.** Only the probe's dummy provider has run against this code, in the sandboxed foobar2000 (the
status trial, [OPEN_PATH_PROBE.md, "Status line"](OPEN_PATH_PROBE.md#status-line)). What it showed is marked [measured]
with its date. Intake's real provider hasn't run against it, and nothing here has been tried by hand. Everything else is
read in the code, some of it pinned by the unit tests named here.

Where the code is (paths under `src/` unless they start with `shared/` or `Tests/`):

| File | What it does here |
|---|---|
| `shared/jl_status_api.h` | The API. Intake's header, taken byte for byte (C1); SimPlaylist never edits it |
| `Core/StatusLineModel.h` | The rules, plain C++ with no SDK and no Foundation |
| `Integration/StatusHost.{h,mm}` | The host: enumeration, the callback adapter, reads, the timer, the quit's stop |
| `core/simplaylist/fb2k/PanelControllerStatus.cpp` | The panel's side: draw order, facts for the rule, the pill, its delegate |
| `UI/SimPlaylistStatusPill.{h,mm}` | The pill |
| `UI/SimPlaylistStatusPopover.{h,mm}` | The popover |
| `UI/SimPlaylistPanelList.mm` | Tells the controller (`firstDrawn`) once that the first `drawRect:` has ended |
| `Integration/PlaylistCallbacks.mm` | The switch and playlist-set hooks, and the quit's stop in `shutdownCallbacks` |
| `Integration/OpenPathProbe.mm` | The dummy provider and the status trial, probe builds only (D12) |

## The contract

In short, from `shared/jl_status_api.h`:

- **The service**: a component registers a `jl_status_provider`, with four calls: `status_line`, `status_items`,
  `register_status_callback` and `unregister_status_callback`.
- **Main thread**: the host makes all four calls on main. `status_line` and `status_items` must be cheap and never
  block: no I/O, no metadb queries, no lock held across the call. `status_line` is O(1).
- **`status_line(out)`**: true shows `out`; false shows nothing, and `out` is ignored. The text is one line of UTF-8
  that already holds any "12/40". `done`/`total` drive an optional bar (0/0: none). `icon` is a `jl_icon_id` from
  `jl_decorator_api.h`, and `state` colours the line.
- **`status_items(out)`**: called only while the host's list is open. Running and queued items first, then ended ones,
  newest first. Each has a stable `id`, a `title`, a `detail`, a `state`, `done`/`total`, and `started_ms`/`ended_ms` in
  Unix epoch milliseconds (0: not started, not ended).
- **Callbacks**: from any thread, at any rate. The host marshals them to main and coalesces them. It has no timer of its
  own, so a provider fires whenever `status_line`'s answer changes, a result line's expiry included, and always answers
  the current truth.
- **Callback lifetime**: `unregister_status_callback` doesn't wait for a call in flight, so the host keeps its callback
  valid after unregistering it. A provider takes several callbacks and tolerates the unregister of an unknown one.
- **Several providers**: the host shows the first, in enumeration order, whose `status_line` returns true.
- **ABI**: the structs are frozen for v1. `jl_status_state` is append-only, and a host shows a value it doesn't know as
  running. Anything more needs a new interface with its own GUID.

What the host does with what it reads (`Core/StatusLineModel.h`'s `lineFrom` and `itemFrom`):

- **Text** (the line, and each item's title and detail; `sanitizeLine`): controls become spaces (C0, DEL, C1, U+2028 and
  U+2029), runs of spaces become one, and the ends are trimmed. Ill-formed UTF-8 becomes U+FFFD. At most 1024 bytes are
  kept, cut on a code-point boundary. The pill then truncates the tail to fit its width.
- **Unknown values**: a state above 3 reads as running. An icon this build doesn't know draws nothing.
- **The choice** (C2): the first provider that answers true is chosen, and no later one is asked. Its line shows only
  when it has something to show: text, a known icon, or `total > 0`. A chosen line with nothing to show shows no pill.
- **The bar**: only when `total > 0`, filled to `min(1, done / total)`. n/0 gets no bar.
- **Throws**: every provider call runs inside `runGuarded`, which writes a console line on a throw. A throw from
  `status_line` counts as false, and one from `status_items` as no items.
- **Compile-time check** (C1): `StatusHost.mm` static_asserts the model's `State` and `Icon` values, its known-icon
  count and the header's field types against the header.

## Lifetime and enumeration (D2)

- **One host per process**, never destroyed.
- **Nothing is asked before the first draw.** A panel's view tells its controller when its first `drawRect:` has ended,
  on both return paths, drawing nothing itself. The controller takes the next draw order (a global counter from 1, never
  reused) and, for the process's first draw, queues one main hop to the host.
- **That hop enumerates** `jl_status_provider` once. With providers it registers one callback adapter with each, writes
  `[SimPlaylist] N status provider(s) registered` to the console, adds its `SimPlaylistViewRevealedNotification`
  observer, and makes the first read. A hop for a panel the registry doesn't have (the probe's detached shot panels),
  with no registered panel drawn yet, hands the turn to the next first draw.
- **The adapter** is one object, given to every provider and never freed, because a provider may still call it after the
  unregister.
- **With providers**, every later panel's first draw queues a hop too, and the host applies the panel rule again.

[measured 2026-11-24] One `status_enum`, after the first draw, finding the one provider; no provider call before the
first draw.

## Coalescing (D4, D5)

- **One hop at a time**: the adapter's `on_status_changed`, on any thread, queues a main hop only when none is pending
  (an atomic flag). A flood of callbacks is one queued block.
- **At most one read per 250 ms after the first** (`Coalescer`): on main, the first change after a quiet 250 ms is read
  in that same hop. A change sooner arms one `dispatch_after` at the last read plus 250 ms, and later changes wait for
  it. The timer carries a generation number, so a timer armed before the quit does nothing.
- **A read** asks each provider's `status_line` in enumeration order until one answers true, then applies the panel
  rule. While the popover is open, the same read also takes the shown provider's `status_items` (D9).
- **Panel changes** go through the coalescer too: the pill moves at once with its last line, and the re-read takes its
  turn.
- **Redraws (D5)**: the pill asks for a redraw only when its line (text, done, total, icon, state) or its stale flag
  changed, when its size changed, or when the appearance changed. Its layer redraws only on `setNeedsDisplay`.

[measured 2026-11-24] 150 callbacks at 50 Hz over 2985 ms gave 13 reads, the bound ⌈ms/250⌉+1. No list draw met the
pill's frame (`list_draws=0`), and no provider call was off main. The `nocoalesce` control (interval 0) fails the
storm's check, as it must.

## The panel rule (D6-D8, C3)

One pill per process. A panel is a candidate (`panelCandidate`) when it is registered
(`SimPlaylistCallbackManager_controllers()`), has drawn once, is visible (its window visible, no hidden ancestor) and
isn't `jl_chrome=none`. The best candidate gets the pill (`chosenPanel`), ranked by:

1. shows the active playlist: follows it, or its current playlist is the active one (D7);
2. follows the active playlist;
3. sits in the key window;
4. drew first.

With no candidate showing the active playlist, the same order picks the best bound or role panel, so the status stays
reachable. With no candidate there is no pill. The host reads the active playlist once per evaluation
(`SdkPlaylistHost().activePlaylist()`), and no fact waits on a load. So between two plain panels, the one in the key
window wins, then the one that drew first. A plain panel beats a panel bound to the active playlist, whatever window
either is in.

**When it is applied (D8):**

- at every read;
- after the active playlist's switch and the playlist set's change, one hop after their panels' handlers;
- at a panel's first draw, once there are providers;
- one hop after a controller's dealloc;
- one hop after `SimPlaylistViewRevealedNotification` (a hidden shell page selected, a tab put back);
- when the popover closes;
- when the pill's panel goes away (C3). The pill sees an ancestor hidden (`viewDidHide`) or itself leaving its window
  (`viewWillMoveToWindow:` with nil, `viewDidMoveToWindow` with none). It hides at once, its popover closes, and the
  rule runs one main hop later, once the panel reads as gone.

Key-window changes and a window's minimize aren't observed. A minimized window's panel isn't visible, so it loses the
pill at the next of the events above and gets it back the same way.

A panel keeps its pill view, hidden, after the pill moves on. At most one pill shows.

[measured 2026-11-24] With `Scripts/layouts/status-panels.txt` (a chrome-none panel and panels bound to the 10k and 50k
fixtures), after the trial fix in ccc1a0b4: a scratch playlist's pill on a bound panel (the fallback), each fixture's on
its own panel, never on the chrome-none panel, one pill, no scroll frame moved. With `bound-mixed.txt`: the plain panel
kept the pill with the 10k fixture active; C3's step (the popover open on the plain panel, its root hidden) closed the
popover and moved the pill to the bound panel within one hop, and showing the root again moved it back.

## The pill (D11)

- **Where**: a layer-backed view in the panel's root, above the scroll view, at the clip's bottom right (`pillFrame`).
  The margin is 6 pt, plus the overlay scroller's thickness on the right and at the bottom when the scroll view's
  scrollers are overlay (legacy scrollers lie outside the clip). It is placed again on the clip's frame changes, on the
  system's scroller style change and on the root's resize. Nothing else in the panel moves.
- **Size**: 20 pt high, the radius half that. The width is what the line needs (8 pt padding at each end, the glyph, a
  4 pt gap, the text; at least 48 pt of content with a bar), rounded up, at least 20 and at most min(320, 0.6 x the
  clip's width). It hides when the clip is narrower than 160 pt or lower than 60 pt.
- **Text**: the monospaced-digit system font at `fb2k_ui::kStatusBarFontSize` (11 pt), one line, truncated at the tail,
  the full text in the tooltip. `textColor()`, or `secondaryTextColor()` when stale.
- **Glyph**: the line's icon through `UI/IconGlyphs.h`, centred when there is no text. Secondary text colour while
  queued or running, system green once succeeded, system red once failed.
- **Fill**: `headerBackgroundColor(None)` at 0.94 alpha with a 1 pt `separatorColor()` border, the same in classic,
  glass and shell. Colours resolve in `drawRect:`, so dark mode follows.
- **Bar** (when `total > 0`): 2 pt high, inset 8 pt at each side, 3 pt above the bottom. The track is the separator
  colour, the fill the accent colour, or green or red once ended. The text centres in the band above it.
- **Mouse**: only the capsule takes the mouse (`hitTest:`), so a corner of its frame is the list's. A click opens the
  popover; a Control-click or right-click does nothing, and there is no menu. It never takes first responder.
- **Wheel and drags** (D11): a wheel event goes to the list view's `-scrollWheel:`, Ctrl-resize included. The pill
  registers the list view's dragged types and forwards each drag call to it. The list reads the location in window
  coordinates, so a drop should land where it would without the pill (untested).
- **Accessibility**: a button labelled "<text>, <state word>" (the state word alone with no text);
  `accessibilityPerformPress` opens the popover.
- **No animation.**

[measured 2026-11-24, display on] The pill's centre hit the pill and a point inside its frame's corner hit the list; a
wheel on the pill scrolled the list; the pill's dragged types were the list view's; 20 pt high, at least 6 pt from the
clip's right and bottom, above the scroll view, with nothing moved.

### Clipping (a5448a76)

The pill sets `clipsToBounds = YES`. From macOS 14 a view doesn't clip unless told, and AppKit backs a drawing view with
a content layer wider than the view. The pill is anchored at its right, so a narrower line moves its origin right, and
that layer kept the wider line's right end past the new edge: only the bounds are drawn again. The status trial's images
showed "50" and a full bar right of "Probe 3/10", left over from the storm's "Probe 150/150". The mechanism, and why
`renderInContext:` can't show it, are in
[TROUBLESHOOTING.md](../../../docs/TROUBLESHOOTING.md#stale-pixels-beside-a-layer-backed-view-after-it-shrinks).
`Tests/SimPlaylistStatusPillTests.mm`'s `testNothingOutsideItsFrame` composites the root's layers with `CARenderer`
after the trial's lines and requires every pixel outside the pill's frame to be what the panel showed with no pill.
Without the fix it fails: 183 pixels differ outside the frame after a hide and show, 185 after a narrowing while shown.

## The popover (D9, D10)

- **Opening**: a click or an accessibility press on the shown pill. The host reads the shown provider's `status_items`
  first, so the popover opens at its size with them. It can't open on a pill that is hidden or not in a window.
- **What it is**: a transient `NSPopover` above the pill, 340 pt wide, rows x 36 + 12 pt high, at most 360 pt (one row's
  height with no items). A view-based table with no header and no selection. It retains nothing of the host or the
  controller (C3).
- **Closing**: any press outside it (a click on the pill closes it and doesn't open it again), Escape, the pill hiding
  (no line, or no room), the pill's panel going away or moving to another window, the rule finding its panel no longer a
  candidate, and the quit.

### While it is open (D9)

- The pill stays on its panel. The rule leaves it there while that panel is still a candidate. When it isn't any more
  (hidden, gone, its window not visible), the popover closes, the rule applies and the line is read again.
- Every read refreshes the rows with the shown provider's items. `reloadData` keeps the scroll offset. No timer runs, so
  the rows change only when the provider fires or a panel changes.
- A fresh line from the same provider replaces the shown one. Anything else (a false, a line with nothing to show,
  another provider answering first) keeps the last line, dimmed (stale), and the popover keeps listing the same
  provider.
- On close the rule applies again and the line is read again, through the coalescer. A stale line can stay up to 250 ms.

Why: Intake's result line expires after 10 s, and the list being read shouldn't vanish under the cursor. A transient
popover closes at any outside click, so it can't linger.

### Rows (D10)

- The shown provider's items, in its order. At most 100 rows: with more than 100 items, the first 99, then "and N more".
  With none: "No operations to show."
- **Left**: the state's glyph in the state's colour (queued `circle_open`, running `circle_left_half`, succeeded
  `check`, failed `cross`). Then the title (12 pt) over the detail (11 pt, secondary).
- **Right**: "done/total" when `total > 0`, over the time. A 2 pt bar at the bottom when `total > 0`.
- **Times are absolute**, so no timer is needed. Running with a start: "Started 14:03". Ended with an end: "Done 14:05"
  or "Failed 14:05", plus " · 2:10" when the start is known and not after the end (floored, m:ss under an hour, then
  h:mm:ss). Otherwise the state word alone. The clock is `NSDateFormatter`'s short time, with the short date too when it
  isn't today.
- **Accessibility**: each row reads "title, detail, state, progress, time", leaving out what is empty.

[measured 2026-11-24] Opened by `accessibilityPerformPress` with three items: 3 rows, refreshed by the next fires; the
line hidden while open kept it shown and stale; the close then hid the pill.

## Quit

`shutdownCallbacks` calls `simplaylistStopStatusForQuit()` right after `stopWelcome()`. It sets the quitting flag,
clears the has-providers flag, invalidates an armed timer, removes the reveal observer and closes the popover (its close
finds the host stopped). Then it unregisters the adapter from each provider inside `runGuarded` and drops the providers.
No provider is called after that.

The adapter stays. A provider still calling it finds the host stopped and queues nothing, and a hop already queued does
nothing. The host also counts as stopped once `hostIsShuttingDown()` is true.

[measured 2026-11-24] The trial's last step stops the host as the quit does, while the run loop still runs (C4), then
fires the provider's saved callback 20 times from a background queue: no provider call after the stop, no read, no pill
draw. The real quit's stop ran too (the host's stop count 1 after the trial, 2 at exit). The `noguard` control, which
skips the quitting flag, fails exactly its own checks.

## With no provider, the panels draw as before (D3, C7)

- The first registered panel's first draw sets its draw order and queues the one hop. It enumerates, finds none, and
  returns: no console line, no adapter, no observer.
- From then on, other panels' first draws only set their draw order. The switch, playlist-set, dealloc and reveal hooks
  return after one atomic check, before any `dispatch_async` (C7).
- No pill view is ever made (D3), so no subview, observer or notification is added to a panel. The view's drawing code
  is unchanged; its only addition is the first-draw call after `drawRect:` has drawn.
- With providers whose lines are all false, no pill view is made either, so the panels still draw the same. The host's
  hooks and reads run, though.

[measured 2026-11-24, b0d98a48] The no-provider run: no read, no pill view, `panel_hops=0`, `first_draw_hops=1`. C6's
pixel comparison of the classic, styles and roles shot sets against 09661567 (before the host) found no difference, and
the shot sets' identity hashes were unchanged.

## How it is checked

- **Unit tests**: `Tests/StatusLineModelTests.cpp` (every rule: the coalescer at 250 ms and at 0, the panel rule, the
  reducer, text, rows), `Tests/SimPlaylistStatusPillTests.mm` and `Tests/SimPlaylistStatusPopoverTests.mm` (window-less,
  plus the composited clipping check). `Scripts/check_sdk_free.sh` compiles the model, the pill, the popover and the
  controller's `+Status` header without the SDK.
- **Sandbox**: the status trial and its verdict, in [OPEN_PATH_PROBE.md, "Status line"](OPEN_PATH_PROBE.md#status-line).
  The gate runs' numbers are in `DEVLOG.md`, "The status line host in the sandbox (P9-S; D327, D328)".
- **Release gate** (C5): `nm <release binary> | grep -cE 'spl_probe|[Pp]robe_?[Ss]tatus|nocoalesce'` must be 0. The
  probe-only counters, readers and controls are named to match.

## Not done or not tested

- **Intake's real provider**: the 10 s result expiry, a slow dry run staying until its late answer, and callbacks from
  its own threads. Not run.
- **Hands-on**: the pill and popover in light, dark, glass and JL Shell (the sandbox's images are the only look so far),
  a drop onto the pill, and VoiceOver pressing the pill (only `accessibilityPerformPress` has run).
- **Several providers**: only one has ever been registered.
- **S10**: once intake's header is on main, SimPlaylist's copy is checked against it with `cmp` and taken if it changed.
  2.0 doesn't ship the pill before that.
- **Out of scope**: item actions, more than one pill, a pill in `jl_chrome=none` panels, animation, and a Preferences
  switch to hide the pill (not for 2.0: it shows only while a provider has something to say).
