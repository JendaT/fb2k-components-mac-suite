# Display style by playlist kind, and the File Info element

**Created**: 2026-12-18
**Status**: Draft, revised after one fresh review (1 blocker, 8 important, 9 minor, 1 question; all answered, see "Review findings answered"). Awaits the user's approval.
**Source**: dev/simplaylist at 84f16e78. plorg read at dev/plorg 50b256aa, JL Shell at main.
**Related**: `code-reviews/2026-11-05-v2/u2-hands-on-plan.md` (H6, H8, S6, P2), `docs/design/2026-11-17-unified-search.md` (4.4, S24, section 7)

**Tags:** **[verified]** read in code or an SDK header (file:line). **[inference]** my reasoning. **[unverified]** a sandbox step or hands-on check still has to answer it.

**Paths:** bare `src/...`, `Tests/...`, `Scripts/...` and `docs/...` are under `extensions/foo_jl_simplaylist_mac/`. plorg is `extensions/foo_jl_plorg_mac/` on dev/plorg. The shell is `extensions/foo_jl_shell_mac/`. SDK headers are under `SDK-2026-10-01/foobar2000/SDK/`. Line numbers are HEAD's (84f16e78); the uncommitted Cmd+F work moves `SimPlaylistController.mm` and `SimPlaylistPanelSide.mm` by a few lines. Find code by name.

---

## What will be done

**Part A: each kind of playlist gets its own display style.**
- Playlists come in three kinds:
  - ordinary playlists, called "Main" here;
  - playlists that Playlist Organizer (plorg) links to Traktor or TIDAL, called "Linked";
  - the search results, called "Search view".
- Linked playlists show in Rows by default.
- The search view uses the same style as ordinary playlists until the user picks another one, with three small List/Rows/Grid icons in the search strip, the Display Style menu or Preferences.
- Only the style (List, Rows or Grid) differs by kind. Columns, grouping, sizes and every other setting stay shared.
- Two new pop-ups in Preferences set the Linked style and the Search view style.
- The Display Style menu works as before:
  - On a linked playlist, its style choice sets the Linked style.
  - In the search view, it sets the Search view style.
- plorg tells SimPlaylist which playlists are linked through one shared config key, `jl.playlist.kinds`.
- A small shared header defines the format of that key. It goes to main first.
- First, a sandbox check confirms that a config write inside foobar2000 reaches the reader.
- Possible later extension: full per-kind appearance profiles (columns, grouping, sizes). Not designed here.

**Part B: a File Info panel, built into SimPlaylist.**
- The panel is a new layout element, `jl_fileinfo`.
- It shows a selected track: the focused one if it is selected, else the first selected. With no selection, it shows the playing track. With neither, it shows an empty state.
- It has three sections:
  - Metadata: every tag, including tags with several values.
  - Technical: every info field, including codec, bitrate, sample rate, channels, length and ReplayGain.
  - Location: path, folder, size, modified date and subsong.
- The text is selectable. The panel has Copy and Show in Finder.
- It updates when the selection, the focus, the playing track or the track's tags change.
- Preferences gets a "Copy File Info Panel Line" button next to the other panel lines.
- In JL Shell it is meant to sit as a tab next to Biography in the inspector. That is separate shell work; B.6 says what the shell needs.

## Steps

| # | Part | Where | Size | Depends on |
|---|------|-------|------|------------|
| A0 | Sandbox check: an in-process configStore set, empty set and delete of a string key fire SimPlaylist's `addNotify` | dev/simplaylist, probe build only | small | the Cmd+F work committed (it edits `OpenPathProbe.mm`) |
| A1 | `shared/jl_playlist_kinds.h`: parse, format, tests, a shared-versions case, the nm gate | temporary worktree `dev/playlist-kinds` off origin/main, merged alone | small | A0's answer; the user's approval to merge to main |
| A2a | SimPlaylist: the kinds reader, resolution, the panel's stored-settings function and all its call sites, the switch path, the Search view test without the router, the probe pins, the `kinds` trial's K1-K4, K6-K11 | dev/simplaylist | medium (upper end) | A1 on main; dev/simplaylist rebased after the Cmd+F work is committed |
| A2b | The menu's kind line and writes, the two Preferences pop-ups and the option enable rule, the welcome Begin rule, the strip icons (H6), K5 and the prefs gates | dev/simplaylist | medium | A2a |
| A3 | plorg writes the key (P2) | dev/plorg, rebased onto main | small | A1 on main |
| B1 | `jl_fileinfo` in SimPlaylist: the model, the view, the panel line, tests, the `fileinfo` trial | dev/simplaylist | medium | nothing in A |
| B2 | JL Shell: `inspector=` takes a list (`biography,jl_fileinfo`) | shell branch | small to medium | B1 installed |

**How these fit together:**
- A2a and A2b together are large. They ship together: A2a alone would let a menu choice on a Linked panel write Main's style.
- A1 goes through its own branch because dev/simplaylist is 35 commits ahead of main with unreleased 2.1 work, and `ff-merge.sh` merges a whole branch.
- A2 and A3 don't depend on each other once A1 is on main:
  - If A3 ships first, it writes marks that nothing reads yet.
  - If A2 ships first, it reads a key that nobody writes, so every playlist shows as Main.

---

## Part A: display style by playlist kind

### A.1 Decisions this part rests on

| Label | Decision | Where |
|-------|----------|-------|
| D19 | `on_init` comes before any panel is instantiated. | `src/Integration/OpenPathProbe.mm:1150, :20974-20975` [verified] |
| D177, D190 | When the playlist on screen switches style, the first track at or below the top keeps its screen position. A pin is kept while the viewport stays where the switch left it. | `src/UI/SimPlaylistController.mm:424-447` [verified] |
| D183 | The probe pins the display style keys for a whole run, so the daily profile's style never reaches a trial. | `OpenPathProbe.mm:20886-20941` [verified] |
| D218 | Shared header hygiene: the body sits in `#pragma GCC visibility push(hidden)`, inside an inline namespace `v1`. The header has no mutable statics and a version constant that is bumped on a behaviour change. The nm gate and `check_shared_versions.sh` enforce this. | `shared/JLPlayRouterCore.h:12-20, :83, :98` [verified] |
| D221 | A layout's `jl_style` fixes a panel's style. The style's options (List header style, `rows_group_headers`, `grid_tile_size`) stay global. | `src/Core/DisplayStyle.h:50-60` [verified] |
| D230 | The router starts one main-queue hop after `on_init`, so every `on_init` runs first. A probe write goes to the overlay and fires no configStore notify, so the probe calls the change handler itself. | `shared/JLPlayRouter.h:356-358`; `src/Integration/PlaylistCallbacks.mm:603-604`; `PlayRouterService.mm:224-228` [verified] |
| D241 | The sandbox never loads plorg. | hands-on plan H8 |
| D512 | The probe counts writes separately. | |

### A.2 Kinds, keys and values

| Kind | Which playlists | Its style comes from | Default when the key is missing |
|------|-----------------|----------------------|----------------------------------|
| Main | every other playlist, Now Playing included | `display_style`, as today (`src/Core/ConfigHelper.h:108`) | today's (List) |
| Linked | a playlist that `jl.playlist.kinds` marks `linked:*` | new key `foo_simplaylist_mac.linked_display_style` | Rows (1) |
| Search view | a panel bound `role:browser`, and, while Browsing is on, the Browser playlist in any panel | new key `foo_simplaylist_mac.search_display_style` (H6's name) | "Same as Playlists" |

*Addition 2026-12-24 (unified-search S50):* a fourth kind, **Radio**: the two cases of Search view while the Browser holds a
source's radio (its origin's entity is one, and it still holds that origin's tracks, sorted or not), and a playlist marked `radio:*`. Its key is
`radio_display_style`, default Rows (1), with a pop-up of its own in Preferences. Linked wins over Radio, and Now Playing stays
Main. With Browsing off only the marks count and nothing more is read. A `role:browser` panel then reads the mode, the owner
key and the origin, where it read nothing.

**Values of the two new keys:**
- -1 means "Same as Playlists": the kind follows `display_style`.
- 0, 1 and 2 mean List, Rows and Grid (`src/Core/DisplayStyle.h:31-33`).
- A missing key means the kind's default.
- Any other value reads as the default.

**Writes:**
- Nothing writes a default.
- A key is written only when the user changes it: from Preferences, the Display Style menu or the strip icons.
- Classic runs and opening Preferences write nothing.

**How a panel's kind is decided** [inference, decided here]:

| Case | Kind | Why |
|------|------|-----|
| A role:browser panel (embedded or standalone) | Search view | It shows search results. The Browser panel line exists to show results somewhere else in the window (`src/Core/BrowsingPrefs.h:53`). |
| The Browser playlist in another panel, while Browsing is on | Search view | The results look the same wherever they show. |
| The Browser playlist with Browsing off | Main | With Browsing off it is an ordinary playlist (`kBrowsingNote`, `BrowsingPrefs.h:36`). |
| Now Playing (a role:nowplaying panel, or any panel showing it) | Main | It holds what plays: the user's own music. A layout that wants another style pins `jl_style` on its line. |
| A router playlist that is also marked linked | Search view for the Browser, Main for Now Playing | The router's role wins over a linked mark. |

**Detecting the Browser playlist (I7):**
- The resolution never calls `roleOfIndex` or anything else in the router. `Router::roleOf` resolves both roles, scans every playlist's role property and can write the owner keys (`shared/JLPlayRouterCore.h:781-830`), and none of that belongs inside an open.
- Instead, a playlist is the Browser when both of these hold:
  - Browsing is on: `routerApplied() ? browsingOn() : browsingModeRead() == 1` (`src/Integration/PlayRouterService.mm:200-222`). Before the router's start hop this reads the same mode the router will apply. After it, it reads the cache, with no config read.
  - Its GUID equals the router's owner key `jl.browsing.owner.browser` (`JLPlayRouterCore.h:93`). That is one GUID read through `getSharedConfigGuid` (`ConfigHelper.h:370-455`), overlay-aware, and only while Browsing is on.
- Panels re-resolve on `SimPlaylistBrowsingChangedNotification`, which `hooks.changed` posts after every mode change and after the start hop (`PlayRouterService.mm:134-142`). Every panel already observes it (`SimPlaylistController.mm:286-289`). Each panel re-runs its own fold (A.4 case a). No global SettingsChanged is posted for it.
- **First frame at launch:** the mode and the owner key are config keys, readable before the router's start hop. So a panel showing the Browser at launch with Browsing on opens in the Search view style from its first frame.
  - [inference] If the router then re-links a copy (K3 copies), the owner key changes. The browsing-changed event that follows corrects the panel with one style switch.

### A.3 Resolution, and the one function every path goes through

A panel's style is decided in this order:
1. The panel's `jl_style` pin, if its layout line has one.
2. Else the kind style of the playlist it shows, if that isn't "Same as Playlists".
3. Else `display_style`.

**The one function (C1).** A new controller method gives the settings as stored, as this panel shows them:

```objc
- (simplaylist::SimPlaylistSettings)panelStoredSettings;
```

- It returns `withLayoutStyle(loadSettings(), stylePin)`, where `stylePin` is `jl_style` if the layout has one, else the kind style of the playlist on screen.
- `withLayoutStyle` (`DisplayStyle.h:55-60`) already swaps only the style and keeps its options global. So the kind style is a second pin of the same shape, and no new settings machinery is needed.
- Every site that passes "the stored settings" today takes `[self panelStoredSettings]` instead of `loadSettings()` [verified, all at HEAD]:

| Site | Where |
|------|-------|
| `-loadView` | `SimPlaylistController.mm:200` |
| `-handleSettingsChanged:` | `:415`, as `withLayoutStyle(_stylePreview.overlay([self panelStoredSettings]), _hostParams.style)` |
| `-styleMenuCurrentSettings` (the menu's check mark) | `SimPlaylistController+Styles.mm:50-52` |
| The menu's commit | `Styles.mm:75` |
| The menu's preview | `Styles.mm:120` |
| The welcome sheet's look | `Styles.mm:169` |
| The welcome sheet's keep (Done) | `Styles.mm:190` |
| The revert of a menu or welcome session | `Styles.mm:238` |
| `-adoptStyleForOpen:` (A.4 case b) | new |

**Why every site needs it:**
- `StylePreview::preview`, `revert` and `keep` step to the settings they are given, plus the overlay (`src/Core/StylePreview.h:240-278`).
- Given raw `loadSettings()`, closing the menu on a Linked panel would step it to Main's style. That was the blocker.
- **Order in `-handleSettingsChanged:`:** the kind pin is in the base, the menu or welcome overlay goes over it, and `jl_style` comes last. That is what lets the menu preview other styles on a Linked panel. With only `jl_style` the menu still previews nothing (`Styles.mm:107-110`).
- **Other uses of `_hostParams.style` keep their meaning, "the layout pins it":** the menu's "Set by the layout" (`src/UI/SimPlaylistStyleMenu.mm:63-79`), `panelChoiceKeyWrites`, and the welcome rule.
- **`-loadView`** resolves the kind from `_session->target()` (`src/Core/PlaylistViewportSession.h:283`). If the first open's target differs, its adopt step (A.4 case b) corrects it before anything draws.

### A.4 Switching

**Case (a): the playlist on screen changes style.** Causes:
- a kinds change;
- a Preferences pop-up;
- a menu choice;
- a Browsing change while the panel shows the Browser playlist.

What happens:
- `-handleSettingsChanged:` (or, for the Browsing event, the same fold run from the panel's existing browsing observer) diffs a style change.
- `-applySettings:classes:` runs `isStyleSwitch` with the D177/D190 anchor rule (`SimPlaylistController.mm:424-447`). This is the path a Preferences style change takes today.

**Case (b): a panel switches to a playlist whose effective style differs (I1).**
- `PlaylistViewportSession::open()` runs these steps in order [verified]:
  1. saves the outgoing anchor (`src/Core/PlaylistViewportSession.mm:146-160`);
  2. calls `m_hooks.showing(targetRef)` (`:186`);
  3. loads the incoming persisted anchor (`:192-198`);
  4. reads `groupSpec()` (`:211`) and looks up the cache (`:219-224`).
- **What changes:**
  - The hook gains the open's `switching` flag (computed at `:125-127`): `showing(targetRef, switching)`.
  - On a switch only, `SimPlaylistPanelSide::showing` (`src/UI/SimPlaylistPanelSide.mm:325-341`) calls a new `-adoptStyleForOpen`, which works in this order:
    1. Re-reads the kinds key (A.6). If the text changed, it updates the map and posts SettingsChanged one main-queue hop later, never from inside the open.
    2. Ends a welcome session on this panel if the incoming playlist's style isn't Main's (I2): `_stylePreview.end(Welcome)` and the column-width release, with no step applied. The open in progress shows the new playlist in its own style. The Done keep and the Skip revert then find no session on this panel. If it switches back to a Main playlist while the sheet is up, it joins at the next change, as the welcome policy already allows.
    3. Computes the panel's effective settings with the same fold as `-handleSettingsChanged:`, preview overlay included: `withLayoutStyle(_stylePreview.overlay([self panelStoredSettings]), _hostParams.style)`. A menu session shows its highlighted option on the incoming playlist too. A revert then steps to that playlist's own stored style.
    4. If the display style differs from `_settings`, applies the style-change half of `-applySettings:classes:anchor:` (`SimPlaylistController.mm:457-465`): the group column hidden or shown, `-layoutHeaderAndScrollView`, `-applyViewSettings`.
  - It never calls `beginSettingsChange` or `endSettingsChange`. Inside `showing()`, `endSettingsChange` would push `*m_raw`, which is still the outgoing playlist's (`PlaylistViewportSession.mm:374-381`).
  - **Group column gesture:** `setGroupColumnHidden:` ends a group-column gesture under way, storing it and posting `SimPlaylistColumnsChangedNotification` synchronously (`src/UI/SimPlaylistColumnsController.mm:449-455`, `:470-479`). For the adopt, the columns controller gets `-finishGroupColumnGestureDeferringPost`: it stores the width at once and posts one hop later. So nothing is posted from inside an open.
- *Correction 2026-12-18 (A2a build):* when item 2 ends a welcome session, the adopt also takes the stored display size, row height and tile size, not the display style alone. Otherwise the look's size stays on the incoming playlist, and Done's keep and Skip's revert, which find no session there, never take it off. An open to no playlist passes `switching` false (the session's own rule), so the next real switch adopts against the last pin.
- **A same-playlist refresh** (an edit, a tag change or a library add on the playlist on screen) doesn't adopt. Its style stays what `_settings` holds, preview included. A kinds or settings change that arrived meanwhile reaches the panel through case (a) once its hop runs.
- **Anchors:**
  - A switched-to playlist's persisted anchor was captured in whatever style it last showed in. Usually that is its own kind style.
  - With a `jl_style` panel, or across a Browsing or kinds change while the playlist was off screen, it may come from another style. It then lands on the same track with an offset off by up to a row.
  - This is today's behaviour for a `jl_style` panel and for a Preferences style change made while a playlist is off screen [inference].

**What a playlist switch costs** (corrected):
- One string read of `jl.playlist.kinds`, compared with the last text and parsed only if it differs.
- With Browsing on, one GUID read of the owner key.
- The two style keys only when the incoming kind isn't Main.
- If the style differs, the header layout and view-settings push a Preferences style change does today. The open derives once, as always.
- Nothing calls the router.

**Group cache and background builder are unaffected** [verified]:
- `GroupSpec` holds only the patterns ("Nothing of the display policy is in it", `src/Core/GroupLayout.h:34-38`).
- `buildSpecFor` still sees one spec from every panel (`src/Core/BackgroundBuildPolicy.h:116-123`).

### A.5 Editing (A2b)

**Display Style menu:**
- `panelChoiceKeyWrites` (`src/Core/DisplayStyleOptions.h:145-155`) gains the panel's kind.
- With no `jl_style`, a choice on a Linked or Search view panel writes:
  - the style to that kind's key;
  - the option (header style, Rows group headers, tile size) to its global key, as today.
- `storeDisplayStyleKeyWrite` (`src/Integration/SimPlaylistSettingsLoader.mm:19-36`) gains two `DisplayStyleKey` values.
- The menu host protocol (`src/UI/SimPlaylistStyleMenu.h:42-62`) gains `-styleMenuKindTitle`: nil for Main, otherwise "Linked playlists" or "Search view". The menu shows it as a disabled first line, the way it shows `SimPlaylistStyleMenuLayoutTitle` today.
- On a kind panel the menu offers "Same as Playlists" above List, Rows and Grid (answer 4). It writes -1 to that kind's key, and the check mark sits on it while the key is -1. Hovering it previews the ordinary style. A List, Rows or Grid choice makes that kind stop following Main until "Same as Playlists" is chosen here or in Preferences. A Main panel's menu is unchanged.

**Preferences:**
- Two pop-ups go in the Display Style card (`src/UI/SimPlaylistPrefsPage.mm:1096-1190`), under its Style pop-up:
  - "Linked playlists: Same as Playlists / List / Rows / Grid"
  - "Search view: Same as Playlists / List / Rows / Grid"
- A one-line hint: "Linked playlists are the ones Playlist Organizer links to Traktor or TIDAL."
- **Why the Display Style card and not Browsing and Search:**
  - The style already lives in that card.
  - Linked playlists have nothing to do with search.
  - H6's planned search pop-up in the Browsing and Search card is dropped.
- **Option pop-ups enabled (M1):** today an option pop-up is enabled only while Main's Style pop-up shows its style (`prefsControlEnabled`, `prefsListHeaderSettingsEnabled`, `DisplayStyleOptions.h:259-274`). Both take the set of styles in use instead: Main's, plus each kind's resolved style. With Main in List and Linked in Rows (the default), the Rows options stay editable.
- Each pop-up writes its key and posts SettingsChanged. Panels of that kind follow at once.
- **Gates:**
  - `kPrefsControls` grows from 25 to 27 rows (`src/Core/PrefsControls.h:49-102`).
  - The card table (D492) and its layout report counts change.
  - The prefs trial runs at 3 and 4 columns.
  - Opening Preferences writes 0 keys.

**Welcome sheet:**
- It writes Main's `display_style` only (`src/Integration/WelcomeCoordinator.mm:81-94`), as today.
- `WelcomePreviewPanel.layoutStyle` (`src/Core/WelcomeSheetPolicy.h:307-312`) widens to "the panel's style isn't Main's": a `jl_style` pin, or a kind style other than "Same as Playlists". Such a panel isn't previewed.
- The switch case is handled in A2a's adopt (A.4 case b, item 2).
- *Correction 2026-12-18 (A2a build):* the widening itself landed in A2a, as I2 needs it: without it the sheet's next change begins a preview again on a panel the adopt just took off Main. The controller's `-welcomePreviewPanel` sets `layoutStyle` for a `jl_style` pin or a kind pin away from Main (`pinnedAwayFromMain`); `welcomePreviewStep` is unchanged. Its `WelcomeSheetPolicyTests` row stays with A2b.
- The sheet's size and tile size are global, so they reach such a panel at commit. That is what `jl_style` panels do today.

**Search strip icons (H6):**
- Three icons (List, Rows, Grid) at the right end of the strip's first line in `jl_search`.
- The lit icon is the embedded Browser's effective style. A click writes `search_display_style`.
- `JLSearchController` observes only the browsing notification today (`src/UI/JLSearchController.mm:126-128`). It adds SettingsChanged, so the lit icon follows Preferences, the menu, and Main's style while the value is -1.
- The icons are hidden when the layout pins `jl_style`. `embeddedPanelParameters` passes the pin through (`src/Core/SearchHostParams.mm:42-51`).
- They are in `src/UI/JLSearchStripView.mm`, which the Cmd+F work is editing now.

*Corrections 2026-12-18 (A2b build):*
- The pop-ups' style items reuse the Style pop-up's titles ("List (Classic SimPlaylist)", "Rows (Experimental)", "Grid (Prototype)") after "Same as Playlists", so the three pop-ups name the styles alike.
- The card table (D492) and the layout report's card counts don't change: the two pop-ups and the hint go inside the Display Style card, which keeps its column. Only `kPrefsControls` (27) and the card's height change.
- The menu shows one check mark: on "Same as Playlists" while the kind's key is -1, and then on no option (`menuFollowsPlaylists`).
- The welcome session also ends outside an open (I2): `-applyStoredSettingsFold` ends it, with no step, when the pin it just resolved takes the panel off Main (`welcomeLookEnds`). That covers Browsing turned on with the Browser shown (`handleBrowsingChangedEcho`), a mark, and a kind style chosen. The adopt and the fold share `-endWelcomeLookIfPinnedAway`.
- The strip icons also show with `jl_browser=none`: the lit icon is the search view's style as its panels resolve it (`kindShownStyle`), which is the embedded Browser's when there is one. A click on the lit icon writes nothing, so it never turns "Same as Playlists" into a fixed style by accident.
- Preferences and the strip read the kind keys directly (`loadKindStyle`), not through `PlaylistKindsService`, so `kinds_idle`'s `style_reads` stays a count of the panels' reads.

### A.6 The kinds contract: `jl.playlist.kinds`

**Why a config key and not a playlist property:**
- The SDK has no callback for a property change (`playlist.h:567-617`).
- A duplicated playlist copies its properties (`shared/JLPlayRouterCore.h:29-31`), so the copy would also claim the link.
- A GUID list in one key has neither problem. One writer rewrites it whole, so turning links off clears it.

**Format:**
- An unprefixed configStore string key, `jl.playlist.kinds`.
- One line per mark: `<playlist GUID> <kind>\n`.
- **GUID:** `8-4-4-4-12` hex with no braces. Writers use uppercase, which is what `pfc::print_guid` gives (`pfc/guid.cpp:30-35, :50-71`). Readers accept either case, as `PlaylistRef::parse` does (`src/Core/PlaylistRef.h:47-61`).
- **Kind:** `family:detail`, lowercase ASCII. Defined kinds: `linked:traktor`, `linked:tidal`.
- **Reader rules:**
  - `linked:*` means Linked.
  - An unknown family is ignored. An unknown detail in a known family counts as that family.
  - Lines starting with `#` are comments. Malformed lines are dropped. CRLF is accepted. Duplicate lines collapse into one.
  - One GUID may carry kinds from several families.
  - At most 10,000 lines are parsed; the rest is ignored.
- **No marks:** the writer writes an empty string, configStore's delete idiom (`src/Core/ConfigHelper.h:293-294`). Readers treat a missing or empty key as no marks.

**Writers:**
- Each family has one writer: plorg for `linked`.
- A writer replaces only its own family's lines and keeps the others.
- It writes only when the text differs.

**The change signal (I3).** Before A0, nothing had verified that `addNotify` fires for a write made in the same process:
- the router says so (`shared/JLPlayRouter.h:365-368`);
- `docs/OPEN_PATH_PROBE.md:3113` lists it as not verified;
- the SDK describes `callNotify` as being for off-process changes (`configStore.h:77-78`).

So the design copes either way:
- **A0 runs before A1.** A probe-only launch (`--notify-check`) registers `addNotify` on a probe key, `jl.probe.notify_check`. It then writes it through configStore directly, outside the overlay: set "a", set "b", set "", set "c", delete. After each write it waits two main-queue hops. It prints `# notify_check set=<0|1> change=<0|1> empty=<0|1> delete=<0|1> thread=<main|other>`. The key is gone at the end, so the census delta is nothing.
- **A0's answer (2026-12-18, sandbox launch notify-1, commit 3dda1634):** a first set, a changed value, an empty-string set and a delete each fired the notify once, on the main thread, within two main-queue hops and never inside the write call. So v1 has no `kKindsChangedNotification`; the configStore notify is the change signal, and a reader must not expect it synchronously.
- **The reader is correct without any notify.** It re-reads the key:
  - at every playlist switch (A.4 case b, item 1);
  - on the browsing-changed notification;
  - at the reader's start.

  The notify, or the notification, is the fast path for the playlist already on screen.

**Shared header `shared/jl_playlist_kinds.h`** (pure C++20, no SDK, D218 hygiene, namespace `jl_kinds::inline v1`):

| Item | Purpose |
|------|---------|
| `kKindsKey` | The key's name. |
| `inline constexpr int kPlaylistKindsVersion = 1;` | Exactly this form: `check_shared_versions.sh` greps `^inline constexpr int <constant> = N;` (`Scripts/check_shared_versions.sh:66-75`). |
| `inline std::string versionName()` | Returns `"jl.playlist.kinds (kinds 1)"`. Readers and writers log it once at start. It is the inline function the version library reports, ending in "(kinds N)" as `Tests/SharedVersionsMain.cpp:8-9, :55-58` requires. |
| `struct Mark { std::string guid; std::string kind; }` | One line of the key. |
| `parse(text) -> std::vector<Mark>` | The GUID comes out uppercase. Duplicates, comments and malformed lines are dropped. |
| `format(marks) -> std::string` | Sorted by GUID then kind, every line ends in `\n`, no marks give "". |
| `family(kind)` | The part before the colon. |
| `replaceFamily(currentText, family, mine) -> std::string` | The writer's helper. |
| (`kKindsChangedNotification`) | Not needed: A0 found that every in-process set and delete notifies. |

A change to what the key means takes a new key name, not a version bump (`jl_pasteboard.h:45`'s rule for type strings).

**Gates for A1 (M2):**
- `check_shared_versions.sh` gets a third `check_header` call, tag `kinds`, namespace `jl_kinds`.
- It needs `Tests/SharedVersionsKindsLib.cpp`, which exports `jl_shared_versions_constant` and `jl_shared_versions_name`, the latter returning `jl_kinds::versionName()`. This is the router's `Tests/SharedVersionsLib.cpp` pattern.
- The nm gate's grep becomes `'jl_router|jl_pb|jl_dep::|jl_kinds'` in `docs/OPEN_PATH_PROBE.md:52` and `:4260`.

**SimPlaylist's reader** (`src/Integration/PlaylistKindsService.mm`, new; I4):
- **Start:** one main-queue hop after `on_init`, as the router starts (D230). It registers the notify (`fb2k::configStore::get()->addNotify`, `configStore.h:58`; the router's pattern at `JLPlayRouter.h:532-534`) and reads the key.
- **Early panels:** a panel that resolves a kind before that hop has run reads the key itself at that moment. By D19 every `on_init`, the probe's pins among them, has run before any panel exists. So a linked playlist is right from the first draw.
- **On a signal:** it hops to the main thread and coalesces to one parse per turn. It keeps a map from `PlaylistRef` to family. If the set of marks changed, it posts SettingsChanged, and panels re-resolve their pin (A.4 case a).
- **Reads** go through `getSharedConfigString` (`ConfigHelper.h:370-455`), so the probe overlay covers them.
- **Quit:** the notify is released at `on_quit`, as the router's is (`JLPlayRouter.h:546`).
- **It never writes the key.**

### A.7 What plorg must do (A3, P2)

All changes are in `src/Integration/LinkService.mm` (I5, M3).

1. **Direct key access.** plorg's `plorg_config` helpers prepend `foo_plorg.` (`src/Core/ConfigHelper.h:16`, `:108-137`), so A3 does not use them. It reads and writes the bare key through configStore directly:
   - `fb2k::configStore::get()->getConfigString(jl_kinds::kKindsKey, nullptr)` to read;
   - `setConfigString(jl_kinds::kKindsKey, text)` to write;
   - `setConfigString(jl_kinds::kKindsKey, "")` to clear, configStore's delete idiom.
2. **`-writePlaylistKinds:`** builds the marks from the same set `-linksChanged` builds `g_linkedPlaylists` from (`:526-533`): every link whose `hubGuid` parses. A mark for a deleted hub playlist is harmless, because readers only match GUIDs they show.
   - The kind is `linked:` + `link.kind` (`traktor`, later `tidal`; `src/Core/LinkStore.h:23`).
   - It passes `jl_kinds::replaceFamily(current, "linked", marks)` and writes only if the result differs from `current`.
3. **Call it at the end of `-linksChanged`.** That covers `switchOn` (`:464`), `addLink` (`:1311-1315`), `unlink` (`:1344-1357`) and `relink`.
   - `relink` unlinks and then adds (`:1385-1386`), so it writes twice in one turn. The reader coalesces both into one parse, which finds no change.
4. **Clear** (an empty linked set) whenever links are off:
   - In `-settingsChanged` when `on` is false (`:413-426`). That covers the user's switch-off and a launch with links off. "Only on a difference" keeps it to one write.
   - In `-switchOn`'s three early returns, where links stay off: an old foobar2000, another profile's store, a damaged store (`:430-433`, `:440-447`).
5. **Keep the marks at quit.** `-stop` calls `-switchOff` (`:405-411`), so the clear must not go in `-switchOff`. The next launch then shows linked playlists right from the first draw, before plorg's own start.
6. `hubGuid` is already `pfc::print_guid` text (`:1293`).
7. plorg has only a Traktor remote today. `linked:tidal` is defined for later.
8. plorg reaches main by rebasing dev/plorg onto it (CLAUDE.md), not by merging.

**Known limitation:** uninstalling plorg leaves its marks. Linked playlists keep their Linked style until plorg runs again. SimPlaylist never writes the key.

### A.8 The classic change, said plainly

**What changes:**
- After plorg's update (A3), a playlist plorg links shows in Rows. This happens for every user of plorg's links, with or without `jl_search`.
- Everyone sees the two new pop-ups in Preferences.

**What doesn't change:**
- Unmarked playlists.
- Users without A3, or with links off: no marks, so every panel resolves to Main and its settings load as today.

**Against unified design 4.4** ("no property read or key write"): this still holds. What is new for everyone:
- one notify registration at start;
- one string read of `jl.playlist.kinds` at start and at each playlist switch.

There are no style-key reads and no owner-key reads while no playlist is marked and Browsing is off.

**Gates:**
- The classic set equals the S24 reference:
  - the u-ref-* shot sets and listops at the same launch count;
  - styles 4/4;
  - benchmark checksum 4419639474;
  - census untouched;
  - `# search_idle enumerated=0`;
  - nm 0, with `jl_kinds` added to the grep;
  - `--browsing-hidden` in the set.
- Every launch prints `# kinds_idle key_reads=<n> style_reads=<n> owner_reads=<n>` at quit, as `search_idle` is printed (M7). On classic launches `probe_report.py` requires `style_reads=0` and `owner_reads=0`.
- The prefs reference is recorded again. The only expected difference is the Display Style card's two rows and the counts that follow from them.

### A.9 Tests and probe

**Unit tests (SDK-free):**

| File | Covers |
|------|--------|
| `Tests/PlaylistKindsTests.cpp` | Parse:<br>- valid lines;<br>- either case;<br>- braces rejected;<br>- comments, CRLF and duplicates;<br>- one GUID with two families;<br>- the line cap.<br>Format:<br>- order;<br>- uppercase;<br>- trailing `\n`;<br>- "" for no marks.<br>`replaceFamily` keeps other families and is a no-op for the same set.<br>Unknown family ignored; unknown detail kept.<br>`versionName()`. |
| `Tests/KindStyleTests.cpp` (for `src/Core/KindStyle.h`, new) | Kind of a panel:<br>- role:browser;<br>- Browser GUID equals the owner key, with Browsing on and off;<br>- Now Playing;<br>- linked;<br>- role over mark.<br>The style pin:<br>- `jl_style` first;<br>- -1, a missing key and out-of-range values.<br>Pop-up index to and from value.<br>`panelChoiceKeyWrites` with a kind.<br>The option enable rule over a set of styles (M1). |
| `Tests/StylePreviewTests` (exists) | Revert, preview with no option, and keep, from a kind-pinned base: they return to the kind style, not Main's. |
| `Tests/WelcomeSheetPolicyTests` (exists) | The widened Begin rule. |
| Prefs tests (exist) | 27 rows; the two pop-ups' placement in the Display Style card. |
| `Scripts/check_shared_versions.sh` | The `kinds` case. |

**Probe pins (I4).**
- D183's table in `pinStyleSettings` (`OpenPathProbe.mm:20903-20913`) gains:
  - `linked_display_style` = 1;
  - `search_display_style` = -1.
- `startPlan` (`:20973-20976`) pins `jl.playlist.kinds` to "" with `configOverlay().pinString` (precedent `:13811`).

So the daily profile's marks and kind styles never reach a trial, and a plan sets them per step.

**Trial `kinds` (flag `--kinds`):**
- It writes through the overlay and calls the reader's `kindsChanged()` itself (D230). The sandbox never loads plorg (D241).
- Each step prints `# kind_style panel=<n> playlist=<guid> kind=<main|linked|search> style=<list|rows|grid> pin=<none|layout|kind>`.
- Draws are recorded per panel through the existing `noteStylesDraw` hook (`OpenPathProbe.mm:5951`). A step that says "every draw" checks each draw between the step and settling.

| Step | Part | Does | Expected |
|------|------|------|----------|
| K1 | A2a | Fixture A unmarked, Main in List | List; `style_reads=0`, `owner_reads=0` |
| K2 | A2a | Mark A `linked:traktor` | A goes to Rows through the style switch, with the D177 check as in the styles trial |
| K3 | A2a | Remove the line | Back to List, with the same check |
| K4 | A2a | Switch between marked B and unmarked C, both ways | Every draw is in the target style. One derive. Timing is recorded next to a same-style switch. |
| K5 | A2b | Menu choice "Grid: Medium Tiles" on B | Writes exactly `linked_display_style=2` and `grid_tile_size=1` (D512) |
| K6 | A2a | On B (Rows), open the menu, highlight a List option, close without choosing (the `--menu-preview` driver) | B stays in Rows after the revert; no key written (C1) |
| K7 | A2a | In one turn: add a track to the playlist on screen and mark it linked | The refresh open doesn't adopt; one style switch through case (a); no post from inside the open (the probe counts posts made while an open runs: 0) (I1) |
| K8 | A2a | Welcome sheet up (plan `welcome`), a Main panel previewing; switch it to B, then Done; repeat with Skip | B shows Rows throughout and after; panels on Main playlists keep or revert the look as today (I2) |
| K9 | A2a | `search_display_style=1`, Browsing on, a search-host layout | The embedded Browser is in Rows. A classic panel switched to the Browser playlist is in Rows. A `jl_style=list` panel stays List. |
| K10 | A2a | Browsing off, then on, with a classic panel on the Browser playlist | Main's style when off; the Search view style when on, through case (a) (I7) |
| K11 | A2a | Launch with Browsing pinned on and the Browser active | The first draw is in the Search view style (I7) |

The census stays untouched in every `kinds` launch, because overlay writes don't reach the store. A0's `--notify-check` launch is separate.

*Corrections 2026-12-18 (A2a build):*
- `# kind_style playlist=` names the playlist by the trial's letter (`A`, `B`, `C`, `D`, `browser`, `f10k`, `other`, `none`), not its GUID, as the probe's other lines do. Each step's line is `# kinds_step` (docs/OPEN_PATH_PROBE.md, "Kinds trial").
- Draws are recorded by a new `noteKindsDraw` hook beside `noteStylesDraw`, which only times the first draw of the first panel.
- K6 drives the preview with the styles trial's `probeStylePreviewBegin/Choice/End`, not the `--menu-preview` driver: the same session calls, with no menu to track.
- K8 drives the sheet's look through each controller's `welcomePreviewShow:` and `welcomePreviewEndKeeping:`, as `WelcomeCoordinator` does, with Done's `display_style` written to the overlay; no sheet is shown. A step after the switch (`k8_done_again`) gives the sheet's next look, which must not begin on B.
- K9-K11's Browser is the playlist the host goes back to at launch (D46: base's active one, seeded at the same index so nothing switches), named by the owner key, which `startPlan` pins through the overlay from the plan's `browser_owner` before the router's start hop. The router resolves no Browser (the playlist has no role property) and no role panel makes one (an owner is recorded, D211), so the census stays untouched. The embedded Browser shows no playlist and is checked by its role. K9 and K11 run in the one search launch. (First run a2akinds1 named the 10k fixture, seeded with `--active`, which the host had left by the first draw.)
- "One derive" means one in each switching panel's open (`open_applies`, the `apply_b` spans on main inside the `rebuild` scope): one in the main launch, two at K9's switches, where two panels follow the active playlist. A large list's detection lands later and derives again (`land_applies`, inside `job_land`), as on any open; every other derive fails the check. A step's config writes are named by family (`keys_written`); a switch's are scroll anchors (the outgoing one at the switch, the incoming one at the landing), and no step may write a style, kind style or suite key.

*Correction 2026-12-18 (A2b build):* K5 runs after K6 on B with the overlay on, and adds answer 4's "Same as Playlists": highlighted, B previews Main's List with nothing written; chosen, it writes `linked_display_style=-1` alone and B follows Main; then the keys leave the overlay and B is back in Rows. The probe ends the trial if the overlay doesn't hold each value, and the report's store check lets K5's own two writes through.

---

## Part B: the File Info element (`jl_fileinfo`)

### B.1 Element

- Registered like `jl_search` (`src/Integration/SearchElement.mm:20-45`):
  - a second `ui_element_mac` in SimPlaylist's binary;
  - `match_name` accepts `jl_fileinfo` only;
  - `get_name` returns "File Info";
  - the GUID is minted with uuidgen and final from its first build, since the shell's one-of-each rule keys on it.
- It reads `jl_host` and `jl_chrome` through `PanelHostParams` (`src/Core/PanelHostParams.h:52-60`), for the backdrop (`PanelBackground`). Other keys are ignored.

### B.2 Which track

**Selection:**
- The panel registers `ui_selection_callback_impl_base_ex<ui_selection_manager_v2::flag_no_now_playing>` (`ui.h:263-290`).
- It uses the list `on_selection_changed` passes (`ui.h:234`), not a second `get_selection`. A large selection is copied once.

**Focus (Q1):**
- If the active playlist's focus item (`activeplaylist_get_focus_item_handle`, `playlist.h:355`) is in the selection, the panel shows it.
- Otherwise it shows the first selected track, which is the topmost in playlist order.
- A `playlist_callback_single_impl_base` with `flag_on_item_focus_change` (`playlist.h:572, :604, :720`) re-evaluates when the focus moves without a selection change.
- A bound panel's own selection belongs to a playlist that isn't active. There, the first track is shown.

**Fallback:**
- An empty selection falls back to `playback_control::get_now_playing` (`playback_control.h:38`), then to the empty state.
- The flag lets the panel label the fallback itself. Without it, the core mixes in the playing track silently.

**Caption:** "Selected", "Selected: 3 of 12" (the shown track's place in the selection), or "Playing".

**What it never does:** it never acquires a `ui_selection_holder`, which would compete with SimPlaylist's tracking and its D209 rules (`src/Core/SelectionHolderPolicy.h`). It only reads.

The choice is SDK-free: `pickShownTrack(selectionCount, focusIndexInSelection, hasPlaying)` returns Selection(i), Playing or None, and is unit tested.

### B.3 Data (no file reads on the main thread)

| Section | Source |
|---------|--------|
| Metadata | `get_browse_info_merged(file_info&)` (`metadb_handle.h:145`), which adds browse info to the primary info for streams and reads no file. Else the bool overload `get_info_ref(ptr&)` (`:111`).<br>Then `meta_get_count`, `meta_enum_name`, `meta_enum_value_count`, `meta_enum_value` (`file_info.h:128-134`). |
| Technical | `info_get_count`, `info_enum_name`, `info_enum_value` (`file_info.h:151-155`), plus `get_length` (`:114`) and `get_replaygain` (`:125`). |
| Location | `get_location()`, `get_path()`, `get_subsong_index()` (`metadb_handle.h:43, :159-161`).<br>The native path comes from `filesystem::g_get_native_path` (`filesystem.h:123-125`).<br>Size and modified time come from `metadb_handle_v2::get_stats2` (`:184`) when available, else `get_filestats` (`:60`).<br>Timestamps count 100 ns from 1601 (`file.h:15`). 0 is `filetimestamp_invalid` (`file.h:18`) and means "unknown". |

**When info is missing:**
- Both calls return false when no info is known. The panel then shows the Location section and "Tag info not loaded yet".
- The simplified `get_info_ref()` (`:127`) is not used, because it returns dummy info and can't tell "not loaded".
- The panel never calls `get_full_info_ref`, which reads the file.

*Corrections 2026-12-18 (B1 build):*
- The native path comes from `dragNativePath` (`src/Integration/DragNativePath.h`: `file://` taken off, a `mac-volume://` path's display text), not `g_get_native_path`, which asks the mac-volume resolver and can hold main for about 1 s on a volume that doesn't answer. Show in Finder asks the resolver at the click only (`dragPathAtRead`), as a drag's read does.
- `get_browse_info_merged` alone: it already gives the primary info when there is no browse info, and false when neither is known (SDK `metadb_handle.cpp:62-76`), so the `get_info_ref` fallback adds nothing.
- Size and modified come from `metadb_handle::get_stats2_()`, the metadb's last stats, which the Mac SDK has on the handle itself; no `get_filestats` fallback.

### B.4 Model (SDK-free) and tests

**Files:** `src/Core/FileInfoModel.h/.cpp`.

**Input:** plain structs:
- metas as name plus a value list, in file order;
- info pairs;
- length;
- ReplayGain as optionals;
- path, local or not;
- subsong;
- size and modified time as optionals;
- the shown-track choice and the selection count.

**Output:** `FileInfoView { caption, sections[{title, rows[{name, values}]}], emptyText }`, with these rules:
- **Metadata order:** standard fields first, in a fixed order: title, artist, album artist, album, date, genre, track, disc, composer, comment. Then the rest A-Z. Names are shown as stored.
- **Several values:** one row, with each value on its own line.
- **Long values** (lyrics, cue sheets): the view shows the first 4,000 characters plus "(N more characters)". Copy gives the whole value.
- **Technical:** friendly names for `codec`, `bitrate` (kbps), `samplerate` (Hz), `channels` and `bitspersample`. Other fields are shown as-is. Length is `m:ss` plus samples. ReplayGain is `-6.21 dB` and peak `0.988321`, only the values present.
- **Location:**
  - Path, Folder and File name. A non-file URL shows Path only.
  - Size, for example "38.2 MB (40,123,456 bytes)".
  - Modified, as Unix seconds, absent for timestamp 0. The view formats it with `NSDateFormatter`.
  - Subsong, only when the index is greater than 0.
- **Copy text:** a section title line, then `name<TAB>value` lines. Several values are joined by `; `.

**Tests:** `Tests/FileInfoModelTests.cpp` covers:
- `pickShownTrack`: focus in the selection, focus outside it, no focus, empty selection with and without a playing track. This is where the playing fallback is tested (I6).
- The captions.
- Order, several values, truncation versus copy, friendly names.
- ReplayGain present and partly absent.
- Size formatting; the 1601 epoch conversion; timestamp 0 as absent.
- Subsong; a URL path; the empty state.

*Corrections 2026-12-18 (B1 build):*
- Size is in decimal units, as Finder shows it: 40,123,456 bytes is "40.1 MB (40,123,456 bytes)", not 38.2 MB.
- Track and disc are stored as `tracknumber`, `totaltracks`, `discnumber` and `totaldiscs`; the fixed order uses those four in that place.
- The 4,000 are characters (Unicode code points), cut on a character boundary.
- Copy text puts a blank line between sections.

### B.5 View, updates, Preferences, probe

**View:**
- An `NSScrollView` with one non-editable, selectable `NSTextView`, filled with an attributed string. Selecting across rows and Cmd+C then work without extra code.
- **Fonts and colours:**
  - section titles use `fb2k_ui::headerFont`;
  - names use `secondaryTextColor`;
  - values use `textColor` in `fb2k_ui::rowFont` at the `display_size` variant (`shared/UIStyles.h:176, :217-221`), as SimPlaylist's rows do.
  - Biography uses the same pattern (`extensions/foo_jl_biography_mac/src/UI/BiographyContentView.mm:92-98`).
- **Backdrop:** with `jl_host=shell` there is no fill, so the shell's card shows through. Otherwise SimPlaylist's background, by `panelBackground`.
- **Top row:** the caption, a Copy button and a Show in Finder button.
  - Show in Finder uses `activateFileViewerSelectingURLs` (precedent `src/UI/SimPlaylistPreferences.mm:1379`).
  - It is disabled for a non-file path.
- **Context menu:** Copy (the selection), Copy All, Copy Path, Show in Finder.
- **Empty state:** "No track selected or playing", centred, as Biography's.

*Corrections 2026-12-18 (B1 build):*
- Section titles are the system font, semibold, at `headerFontSize` of the `display_size` variant: `headerFont` is regular weight, the caption's, and titles in it didn't stand out from the rows.
- The top row's Copy button is Copy All; copying a selection is Cmd+C and the context menu's Copy.
- A selection that touches a cut value copies that value whole; a part of uncut text copies the part.
- `jl_chrome=none` hides the top row, as it hides SimPlaylist's column header; the context menu keeps every action.

**Updates:**
- These run on the main thread and are coalesced to one rebuild per turn:
  - the selection callback;
  - the focus callback;
  - `play_callback_impl_base` (new track, stop), which matters only while showing the playing track;
  - `metadb_io_callback_dynamic_impl_base::on_changed_sorted` (`metadb_callbacks.h:27-29`), when the shown handle is in the list. Calls with `p_fromhook` set (`:10-11`) are skipped, since only display fields changed.
- While the view is hidden (a shell tab not selected, or no window), the panel only marks itself dirty and rebuilds on show. Pages are hidden, never destroyed (`JLShellPages.h`).

**Preferences:**
- A fourth button, "Copy File Info Panel Line", joins the three in the Browsing and Search card's panel lines (`src/UI/SimPlaylistPrefsPage.mm:1393-1415`). It gets the same widest-width rule and an id `SimPlaylistPrefsCopyFileInfoLineId`.
- The line is `jl_fileinfo`.
- `kPanelLinesHelp` (`src/Core/BrowsingPrefs.h:53`) gains a paragraph: "File Info panel: the selected track's tags, technical details and file location, or the playing track's when nothing is selected."
- The prefs gates apply: card height, layout report counts, the prefs trial at 3 and 4 columns, writes 0.

**Probe trial `fileinfo` (flag `--fileinfo`; I6):**
- It tests the selection only. The probe's playback guard stops anything that starts playing (`OpenPathProbe.mm:1330`), so the sandbox can't show a playing track.
- The playing fallback is covered by `pickShownTrack`'s unit tests. Its display in the app is a hands-on check.
- A `--layout` line adds `jl_fileinfo` next to a playlist panel. Steps:
  1. select fixture track T;
  2. select 3 tracks with the focus on the second;
  3. select 3 tracks with the focus outside them;
  4. clear the selection.
- Each step prints `# fileinfo source=<selection|none> index=<i> count=<n> meta=<n> info=<n> loc=<n> path_ok=<0|1>`. The report checks them against the fixture's known tags.
- The census stays untouched: the element writes no key.
- The classic set doesn't include the element. The nm gate counts no new exports.

*Corrections 2026-12-18 (B1 build):*
- The trial is its own mode, `measure_open_path.sh --fileinfo`, with its own layout, `Scripts/layouts/fileinfo-pair.txt`, as `--kinds` is, rather than a `--layout` line: one launch on a fresh copy, owned by the label, with a quit-check.
- Steps added: `setup` (the trial makes the 10k fixture active itself, D46), `same_track` (the same track again: the caption alone, no render), `all` (all 10,000: exactly one render), `refresh` (`dispatch_refresh` on the shown track, a display hook's change: no event, no render) and `one_again`.
- Each step prints `# fileinfo_step` with the panel's state beside the probe's own reads (`want_*`): the fixture's selection and focus read back, the track they pick, and that track's `get_info_ref` counts. The fixture's tags come from the user's library, so "known tags" are what the metadb holds for each track. `probe_report.py --fileinfo-verdict` holds the lines to them ("File Info trial (B1)" in `docs/OPEN_PATH_PROBE.md`).
- The trial puts the fixture's selection back, and its focus when it had one at the start; a fixture with no focus keeps the last step's, which the census would show as `markers:fixture`.
- SimPlaylist's build has no nm gate: its C++ functions export by default visibility, and the element adds about 30 like every other file. None is in a shared header's namespace, so `check_shared_versions.sh` is unaffected.

### B.6 What JL Shell needs (B2, separate work)

**Today:**
- `inspector=` is one element: `std::optional<std::string> inspector` (shell `src/Core/ShellLayoutParams.h:34`).
- The side's top area is `JLShellPagesViewController initWithPageElements:@[element]` (shell `src/UI/JLShellSide.mm:45-50`).

**B2 changes:**
- **Parsing:** `inspector=` becomes a comma list. A single value stays one page; `""` means none. The list goes to the same pages controller the drawer uses. Its segmented header appears at two pages or more (`JLShellPages.h`).
- **Missing elements (M6):** shell `src/Core/ShellPlan.cpp:96-107` already decides this per region. Applied per list entry:
  - an entry from the default that doesn't resolve goes to `leftOut` and is dropped, so without SimPlaylist the default list is Biography alone;
  - an entry given on a layout line stays, marked missing, as a single element does today.
- **One-of-each:** the identity rule (`ShellPlan.cpp:184-195`) applies across the list.
- **Title and icon:** `JLShellPageTitle`'s table (shell `src/UI/JLShellPages.mm:30-46`) gains `jl_fileinfo` = "File Info". The page header gets a symbol next to Biography's "person" (`:185`), for example "info.circle".
- **Default:** `kDefaultInspector` (shell `src/Core/ShellPlan.h:62`) becomes `biography,jl_fileinfo` only if the user agrees (open question 5).
- **Drawer:** the inspector drawer (`ShellSettings.h:108`; default lastfm, tidal, cloud, `ShellSettings.cpp:138-141`) stays separate. The side would then show a top tab row and a drawer tab row. The shell session checks that this looks right.

---

## Review findings answered

| Finding | Answer | Where |
|---------|--------|-------|
| C1 preview steps start from raw settings | One function, `-panelStoredSettings`, used at all nine sites; K6 | A.3, A.9 |
| I1 adopt on every open, ignores the overlay, posts inside the open | `showing(ref, switching)`; adopt on a switch only, with the full fold; deferred post for the gesture and the kinds re-read; refresh behaviour stated; K7 | A.4 |
| I2 welcome session across a switch | Ended without a step in the adopt when the incoming style isn't Main's; K8 | A.4, A.5 |
| I3 in-process notify unverified | A0 before A1; a notification fallback decided before the merge; reader re-reads at each switch and on the browsing event | Steps, A.6 |
| I4 read order and pins | Start one hop after `on_init`, with a lazy read under D19; D183 pins for both keys; kinds key pinned "" | A.6, A.9 |
| I5 plorg's prefixed helper | Bare key through configStore directly; clear with "" | A.7 |
| I6 fileinfo trial can't play | The trial tests selection; the fallback is in `pickShownTrack`'s unit tests plus a hands-on check | B.4, B.5 |
| I7 Search view via the router | GUID against the owner key while Browsing is on; re-resolve on the browsing event; first frame stated; cost corrected | A.2, A.4 |
| I8 A2 size | A2a medium (upper end) plus A2b medium, large together | Steps |
| M1 option enable rule | Over the set of styles in use | A.5 |
| M2 shared-versions and nm gates | Exact form, `versionName()`, the lib, the tag, the grep | A.6 |
| M3 plorg details | Unfiltered set stated; clear in `settingsChanged` and `switchOn`'s returns, not `switchOff`; relink's double write | A.7 |
| M4 git and sequencing | Rebase plorg; A1 on its own branch, with the reason; A0 and A2a after the Cmd+F commit | Steps, A.7 |
| M5 File Info SDK details | Bool `get_info_ref`, `fromhook` skipped, timestamp 0, browse info merged, the passed list | B.2, B.3, B.5 |
| M6 shell missing element, title | Per-entry rule from `ShellPlan.cpp:96-107`; title and symbol | B.6 |
| M7 probe gaps | `noteStylesDraw` for every draw; K6-K11; `kinds_idle` quit line as a classic gate | A.8, A.9 |
| M8 wording | Fold order spelled out; anchor caveat matches `jl_style` today; `-loadView` from `_session->target()` | A.3, A.4 |
| M9 interfaces | `-styleMenuKindTitle`; strip observes SettingsChanged; menu can't set "Same as Playlists" | A.5 |
| Q1 which selected track | The focused track if selected, else the first; the focus callback | B.2 |

None declined.

## Decisions made here (for the user to know)

1. **Display style only.** Kind styles reuse the `jl_style` pin machinery, so grouping, columns, the group cache and the background builder are untouched.
2. **New keys:**
   - `linked_display_style` (default Rows);
   - `search_display_style` (default "Same as Playlists");
   - -1 means "Same as Playlists";
   - nothing writes a default.
3. **Search view** covers role:browser panels and the Browser playlist in any panel while Browsing is on. It is found by GUID against the router's owner key, never by asking the router inside an open. **Now Playing is Main.** A router role wins over a linked mark.
4. **Kind grammar** `family:detail`. Any `linked:*` gives the one Linked style. `#` comments are in v1.
5. **Pop-ups in the Display Style card.** H6's search pop-up in the Browsing and Search card is dropped.
6. **The Display Style menu** on a kind panel writes that kind's key and says so. It can't set "Same as Playlists"; Preferences can.
7. **Welcome sheet:** it previews and sets Main only. A panel that switches to a kind-styled playlist leaves the preview.
8. **plorg** keeps the marks at quit, clears them when links are off, and writes only on a difference.
9. **File Info:**
   - It shows the focused track if selected, else the first selected.
   - It reads only cached info.
   - It truncates long values on screen, not in Copy.
   - It never acquires a selection holder.

## Answers (2026-12-18)

The user approved this design on 2026-12-18. The orchestrator answered the open questions:
1. Yes. The Browser playlist takes the Search view style in any panel, and Now Playing keeps the ordinary style.
2. One Linked style for Traktor and TIDAL links alike.
3. The focused track when it is selected, else the first selected (B.2).
4. The menu on a linked or search-view panel also offers "Same as Playlists", so a choice made there can be undone there (A2b).
5. Yes. `biography,jl_fileinfo` becomes JL Shell's default inspector, also for users who never set `inspector=` (B2).

## Rejected

- **Full per-kind profiles (columns, grouping, sizes):** out of scope by the user's choice; a possible later extension.
- **A playlist property for the kind:** no change callback, and duplicates copy it (A.6).
- **A `jl_profile=` layout parameter:** the kind comes from the playlist; `jl_style` already pins a panel.
- **Switching the style after the open lands:** the list would derive and draw once in the old style.
- **`roleOfIndex` for the Search view:** router work inside the open, and None before the router's start hop (A.2).
- **Clearing plorg's marks at quit:** linked playlists would draw once in Main's style at every launch.
- **File Info in foo_jl_shell (the old S6):** the user chose SimPlaylist, which already has the callbacks, fonts and the panel-lines card.

## Known unknowns

- Answered by A0: an in-process configStore set, empty set and delete each fire `addNotify` once, on the main thread, a hop after the write.
- Whether the adopt inside `showing()` has a layout issue the code read doesn't show. K4's per-draw check and K7 test it.
- Whether the Display Style card still fits at 3 columns with two more rows. The prefs trial checks it.
- What the File Info panel looks like next to Biography in the shell's tabs. Hands-on, after B2.
