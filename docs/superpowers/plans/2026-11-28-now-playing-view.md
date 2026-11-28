# Now Playing View Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A PlayVanced bar button toggles a ShellVanced page showing the current track's cover large on a background tinted from the art.

**Architecture:** New `DestKind::NowPlaying` destination in ShellVanced with its own view controller (`SVNowPlayingViewController`). PlayVanced posts `fb2k.toggleNowPlayingView`; ShellVanced posts `fb2k.nowPlayingViewDidChange` back so the button can show its active state. Same cross-component NSNotificationCenter pattern as the existing `fb2k.navigateToTrack`.

**Tech Stack:** Objective-C++ / AppKit, foobar2000 SDK (`album_art_manager_v2`, `play_callback_impl_base`, `playback_control`), header-only C++ cores with the repo's `Tests/TestHarness.h`.

**Spec:** `docs/superpowers/specs/2026-11-28-now-playing-view-design.md`

## Global Constraints

- Build only with the component's `./Scripts/build.sh` (`--regenerate --install` after adding files). Never call xcodebuild. Proceed only after seeing `BUILD SUCCEEDED`.
- `DestKind` values are persisted: only ever append (`NowPlaying` = 4).
- Notification names exactly: `fb2k.toggleNowPlayingView` (PlayVanced → ShellVanced, no userInfo) and `fb2k.nowPlayingViewDidChange` (ShellVanced → PlayVanced, `userInfo @{@"visible": @YES|@NO}`).
- Local album art only (`album_art_manager_v2`, `album_art_ids::cover_front`); no network requests.
- No Credits / Next-in-queue cards. Sidebar and player bar stay visible.
- Changelogs: one compact line in the extension `CHANGELOG.md` and the same line in the root `CHANGELOG.md` under the component's section.
- Commits: `timeout 10 git commit ...`; on failure/timeout retry with `--no-gpg-sign` and report the sha as unsigned. End messages with `Claude-Session: https://claude.ai/code/session_017dpq9VND4M3s3k6Xewmsi2`. Never push.
- Do not edit `~/Library/foobar2000-v2/UI-Layout.txt`.

## Review Focus

- Nothing has played since launch → page shows the placeholder note, no crash, default background.
- Track without embedded/folder art → placeholder square with a music-note glyph, neutral tint (not black-on-black).
- Toggle pressed when Now Playing is the only history entry → goes to Albums, not a dead Back.
- Very bright cover (white sleeve) → tint darkened so white header text stays readable.
- Window resized very small / very large → cover stays square, centred, never clipped or upscaled past 2× its decoded size.

---

### Task 1: ShellVanced Now Playing page (designer)

**Files:**
- Create: `extensions/foo_jl_shellvanced_mac/src/Core/NowPlayingCore.h`
- Create: `extensions/foo_jl_shellvanced_mac/src/UI/SVNowPlayingViewController.{h,mm}`
- Modify: `extensions/foo_jl_shellvanced_mac/src/Core/ShellCore.h:26` (append `NowPlaying`)
- Modify: `extensions/foo_jl_shellvanced_mac/src/UI/ShellVancedController.mm` (`showCurrent` ~638, `updateChrome` ~707, `persistDestination` ~728, key handling ~800, init: notification observer)
- Modify: `extensions/foo_jl_shellvanced_mac/src/UI/ShellSidebarController.mm:1032` (switch case → `break`, no row)
- Test: `extensions/foo_jl_shellvanced_mac/Tests/ShellCoreTests.cpp` (or a new `Tests/NowPlayingCoreTests.cpp` wired like the others)
- Changelogs: extension + root

**Interfaces:**
- Produces: `fb2k.nowPlayingViewDidChange` posted whenever page visibility flips (and once on observer registration is NOT required; post on each change only).
- Consumes: `fb2k.toggleNowPlayingView`.

- [ ] **Step 1: Write failing tests for `nowplaying::backgroundTint`**

```cpp
// struct RGB { double r, g, b; };  components 0..1
// RGB backgroundTint(RGB average);  // relative luminance of result <= 0.20, hue kept
CHECK(lum(backgroundTint({1,1,1})) <= 0.20);           // white sleeve → dark grey
CHECK(lum(backgroundTint({0.9,0.2,0.1})) <= 0.20);      // stays reddish: r > g && r > b
auto t = backgroundTint({0.9,0.2,0.1}); CHECK(t.r > t.g && t.r > t.b);
CHECK(lum(backgroundTint({0,0,0})) >= 0.02);            // pure black lifted slightly
auto d = backgroundTint({0.15,0.25,0.30}); CHECK(near(d, {0.15,0.25,0.30}, 0.001)); // already dark: unchanged
```
`lum` = Rec.709 relative luminance on the given components (no gamma), defined in the header as `nowplaying::luminance(RGB)`.

- [ ] **Step 2: Run tests, see them fail** — `./Scripts/build.sh` (tests run in the build); expect compile failure / FAIL.
- [ ] **Step 3: Implement `NowPlayingCore.h`** — scale RGB down until luminance ≤ 0.20; if luminance < 0.02 lift to grey 0.02-ish keeping hue. Header-only, no AppKit.
- [ ] **Step 4: Destination plumbing** — append `NowPlaying` to `DestKind`. `showCurrent` case shows the page's host view, `[self applyArtistPage:nil]`, hides the artist header. `updateChrome`: title `Now Playing`, empty subtitle. `persistDestination` skips `NowPlaying` (launch never restores it). Sidebar `rowForDestination` case returns no row.
- [ ] **Step 5: Toggle + Esc + visibility** — observe `fb2k.toggleNowPlayingView`: if current is NowPlaying → `goBack` if `canGoBack()` else `navigateTo Albums`; otherwise `navigateTo {NowPlaying, ""}`. Esc (no modifiers, not typing in a text field) while on NowPlaying does the same as toggle-off. After every `showCurrent`, if visibility changed post `fb2k.nowPlayingViewDidChange`. Remove the observer in dealloc.
- [ ] **Step 6: `SVNowPlayingViewController`** — designer's layout per the spec: album title header top-left in white semibold inside the tinted area; cover centred, square, rounded corners, soft shadow, sized to fit with margins; background vertical gradient from `backgroundTint(average cover colour)` to a darker shade. Track source: `playback_control::get()->get_now_playing()`, else the last track seen by its own `play_callback_impl_base` (new_track), else placeholder note "Nothing playing yet". Art loaded off-main with the same `album_art_manager_v2` code as `SVAlbumPageViewController loadCoverForHandle:` (`src/UI/SVAlbumPageViewController.mm:555`), decoded at ~2× display size, token-guarded. Cross-fade (~0.3 s) cover, tint and title on track change. Album title from `%album%` (fallback `%title%`).
- [ ] **Step 7: Build and test** — `cd extensions/foo_jl_shellvanced_mac && ./Scripts/build.sh --regenerate --install`; expect all suites PASS and `BUILD SUCCEEDED`.
- [ ] **Step 8: Changelogs + commit** — `feat(shellvanced): Now Playing view (big cover on art-tinted background), opened from PlayVanced`.

### Task 2: PlayVanced toggle button (fixer)

**Files:**
- Modify: `extensions/foo_jl_playvanced_mac/src/UI/NowPlayingView.{h,mm}` (button, layout ~316-340, delegate method, `artViewActive` property)
- Modify: `extensions/foo_jl_playvanced_mac/src/UI/PlayVancedController.mm` (delegate impl posts notification; observe visibility)
- Changelogs: extension + root

**Interfaces:**
- Consumes: `fb2k.nowPlayingViewDidChange` from Task 1.
- Produces: `- (void)nowPlayingViewDidPressArtView;` on `NowPlayingViewDelegate`; `@property BOOL artViewActive` on `NowPlayingView`.

- [ ] **Step 1: Button** — `_artViewButton = [self makeTransportButton:@"photo.artframe" size:kSmallButtonSize action:@selector(artViewPressed:)]`, tooltip and accessibility label `Now Playing View`.
- [ ] **Step 2: Layout** — placed left of Up Next with the same `kButtonSpacing * 3` gap; hidden whenever Up Next is hidden, and also hidden first when the progress bar would drop under 120 pt (it goes before Up Next, after rating). The "Added N to queue" toast's right edge moves left of the art-view button when that button is visible.
- [ ] **Step 3: Delegate + notifications** — `artViewPressed:` calls `nowPlayingViewDidPressArtView`; controller posts `fb2k.toggleNowPlayingView`. Controller observes `fb2k.nowPlayingViewDidChange` and sets `artViewActive` (`contentTintColor` accent when active, `fb2k_ui::textColor()` otherwise, matching `setUpNextActive:`); removes observer in dealloc.
- [ ] **Step 4: Build** — `cd extensions/foo_jl_playvanced_mac && ./Scripts/build.sh --install`; expect `BUILD SUCCEEDED`.
- [ ] **Step 5: Changelogs + commit** — `feat(playvanced): Now Playing view button next to Up Next`.
