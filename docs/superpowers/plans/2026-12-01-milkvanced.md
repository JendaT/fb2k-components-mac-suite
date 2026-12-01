# MilkVanced (MilkDrop visualizer) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new component that renders real MilkDrop presets (projectM) from foobar2000's live audio, shown as a ShellVanced "Visualizer" page (⌥⌘V) and, in phase 2, in a standalone window (⇧⌥⌘V) that can go full screen on another display.

**Architecture:** `extensions/foo_jl_milkvanced_mac` bundles libprojectM 4.1.8 as a dylib in `Contents/Frameworks`, renders it in an OpenGL view fed by a `visualisation_stream_v3`, and registers a `ui_element_mac`. A MilkVanced-owned singleton coordinator lets exactly one view render. ShellVanced only knows the element GUID and two notifications.

**Tech Stack:** Objective-C++ / AppKit, OpenGL 3.2+ core profile (`NSOpenGLView`), CVDisplayLink, libprojectM 4.1.8 C API (`projectM-4/projectM.h`), CMake, foobar2000 SDK 2025-03-07 (`vis.h`, `ui_element_mac`, `cfg_var`, `preferences_page`, `mainmenu_commands`).

**Spec:** `docs/superpowers/specs/2026-12-01-milkdrop-visualizer-design.md`

## Global Constraints

- Work directly on branch `development`. Do **not** run `Scripts/new-component.sh` (it creates a worktree from main and edits files under `~`); do its repo-internal steps by hand (Task 1).
- Build only with the component's `./Scripts/build.sh` (`--regenerate --install` after adding files); never xcodebuild. Proceed only after `BUILD SUCCEEDED`; the `TESTS PASSED` lines must all show 0 failures.
- libprojectM **4.1.8**, built from source with CMake as a shared library for the **host architecture only**, ad-hoc signed, install name `@rpath/libprojectM-4.dylib`, bundled in `Contents/Frameworks`; never statically linked; its `COPYING` copied to `Resources/projectM-LICENSE.txt`.
- No network access from the component at runtime. The build fetches the projectM release tarball once; later builds work offline.
- No preset files committed to the repo. Default preset folder `~/Library/foobar2000-v2/milkvanced-presets/` (created if missing); files `*.milk` and `*.prjm`, searched recursively.
- Element GUID: `kMVGuidMilkVanced = {0x6d2f8a41, 0x3c1e, 0x4b7a, {0x9e, 0x52, 0x1f, 0x84, 0xc3, 0x6a, 0x0d, 0xb7}}` (used in MilkVanced and ShellVanced).
- Notifications: `fb2k.toggleVisualizerWindow` (ShellVanced → MilkVanced, no userInfo).
- `DestKind` is persisted: append `Visualizer` = 5 only.
- Timing values: auto-advance 20 s, soft-cut blend 2.7 s (projectM default), preset name shown 2 s, playback-stopped settle 3 s.
- UI copy exactly: "Visualizer" (page title / window title), "No presets yet — put MilkDrop presets (.milk) in <folder>", "Visualizer is showing elsewhere", "Show Here", "Open in Window", "Visualizer is open in its own window", "Bring Back", "Visualizer Window" (menu item), "Install MilkVanced to use this section" (ShellVanced placeholder).
- Changelogs: one compact line per item in the extension `CHANGELOG.md` and the root `CHANGELOG.md` (new `## MilkVanced` section; ShellVanced lines under ShellVanced).
- Commits: `timeout 10 git commit ...`; on failure/timeout retry with `--no-gpg-sign` and report the sha as UNSIGNED. End messages with `Claude-Session: https://claude.ai/code/session_017dpq9VND4M3s3k6Xewmsi2`. `git add` explicit paths. Never push.
- Don't edit `~/Library/foobar2000-v2/UI-Layout.txt`.

## Review Focus

- Preset folder missing or empty → the no-presets note; projectM idle preset or black, no crash (Task 3 step 6 check).
- A broken or unsupported preset → projectM's load-failure callback skips to the next preset; never a stuck black screen (Task 2 `skipFailed` test + Task 3 wiring).
- ⌘Q while rendering → display link stopped and projectM destroyed in `initquit::on_quit` before services die; no crash on quit (Task 3 step 7).
- View hidden, window minimised/occluded, or another view active → zero frames drawn (Task 2 `RenderGate` tests + Task 3 wiring).
- Mono, 5.1 or 96 kHz audio → downmixed to stereo float frames without overflow (Task 2 `downmixToStereo` tests).

---

### Task 1: Component skeleton + bundled projectM (spike)

**Files:**
- Create: `extensions/foo_jl_milkvanced_mac/` with `Scripts/{build.sh,generate_xcode_project.rb,run_tests.sh,install.sh,clean.sh}` copied from `extensions/foo_jl_shellvanced_mac/Scripts/` and renamed; `Scripts/build_projectm.sh`; `Resources/Info.plist`; `src/Prefix.pch`; `src/fb2k_sdk.h`; `src/Integration/Main.mm`; `Tests/TestHarness.h` (copy from ShellVanced); `Tests/SmokeTests.cpp` (one trivial CHECK so `run_tests.sh` finds a test); `README.md`; `CHANGELOG.md`.
- Modify: `shared/version.h` (add `MILKVANCED_VERSION "0.1.0"`, `MILKVANCED_VERSION_INT 010`), `shared/sdk_config.rb` (`"milkvanced" => "MILKVANCED_VERSION"`), `.gitignore` (`extensions/foo_jl_milkvanced_mac/third_party/`), root `CHANGELOG.md`, root `README.md` component list.

**Interfaces:**
- Produces: `build_projectm.sh` leaves `third_party/install/lib/libprojectM-4.dylib` + `third_party/install/include/projectM-4/`; Xcode target links it, sets `LD_RUNPATH_SEARCH_PATHS = @loader_path/../Frameworks`, copies the dylib into `Contents/Frameworks` and signs it ad hoc.

- [ ] **Step 1:** `build_projectm.sh`: if `third_party/install/lib/libprojectM-4.dylib` is missing, download `https://github.com/projectM-visualizer/projectm/releases/download/v4.1.8/libprojectM-4.1.8.tar.gz` into `third_party/` (verify it unpacks), configure with CMake (`-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DENABLE_PLAYLIST=OFF -DBUILD_TESTING=OFF -DCMAKE_OSX_ARCHITECTURES=$(uname -m) -DCMAKE_INSTALL_PREFIX=<third_party/install>` and `-DCMAKE_INSTALL_NAME_DIR=@rpath`), build, install. Check option names against the tarball's `CMakeLists.txt`.
- [ ] **Step 2:** `build.sh` runs `build_projectm.sh` before the tests and Xcode build. `generate_xcode_project.rb`: header and library search paths for `third_party/install`, link `-lprojectM-4` and `OpenGL.framework`, the rpath, and a Copy Files (Frameworks) phase with code-sign-on-copy for the dylib. Copy the licence into `Resources/projectM-LICENSE.txt`.
- [ ] **Step 3:** `Main.mm`: component version/about using `MILKVANCED_VERSION`, plus an `initquit` whose `on_init` prints `[MilkVanced] projectM <version>` via `projectm_get_version_string()` (free with `projectm_free_string`).
- [ ] **Step 4:** Run `cd extensions/foo_jl_milkvanced_mac && ./Scripts/build.sh --regenerate --install`. Expect `BUILD SUCCEEDED`. Then run `otool -L build/Release/foo_jl_milkvanced.component/Contents/MacOS/foo_jl_milkvanced`: it must list `@rpath/libprojectM-4.dylib`, and `Contents/Frameworks/libprojectM-4.dylib` must exist. Also run `codesign -v` on that dylib and expect no error.
- [ ] **Step 5:** Load check: a throwaway C program in `build/` that `dlopen()`s the built component executable with `RTLD_NOW` must print success. If the dlopen needs foobar2000 host symbols, report that and rely on the in-app console line checked at the end of the plan instead.
- [ ] **Step 6:** Changelogs (`- **MilkVanced**: New component; bundles projectM 4.1.8.`) and commit `feat(milkvanced): component skeleton with bundled projectM 4.1.8`.

### Task 2: Pure logic cores + tests

**Files:**
- Create: `src/Core/PresetCycleCore.h`, `src/Core/RenderGateCore.h`, `src/Core/AudioFeedCore.h` (header-only, no SDK, no AppKit)
- Test: `Tests/PresetCycleCoreTests.cpp`, `Tests/RenderGateCoreTests.cpp`, `Tests/AudioFeedCoreTests.cpp` (remove `SmokeTests.cpp`)

**Interfaces (produces, namespace `milk`):**
```cpp
// PresetCycleCore.h
std::vector<std::string> sortPresetPaths(std::vector<std::string> paths);   // keeps .milk/.prjm (case-insensitive ext), case-insensitive sort
struct PresetCycle {
  explicit PresetCycle(std::vector<std::string> sortedPaths, uint32_t seed);
  bool empty() const; size_t size() const;
  int current() const;                        // -1 when empty
  void setShuffle(bool on); void setLocked(bool on); bool locked() const;
  int next(); int previous(); int random();   // return new index (-1 when empty); random never repeats current when size()>1
  int skipFailed(int failedIndex);            // marks failed, returns next non-failed index, -1 if all failed
  bool shouldAutoAdvance(double secondsOnPreset, double intervalSeconds) const; // false when locked/empty/interval<=0
  int indexOf(const std::string &path) const; // -1 if absent; used to restore the last preset
};
// RenderGateCore.h
enum class RenderState { Off, Render, Settle, Frozen };
struct RenderInputs { bool hasWindow, viewHidden, windowMiniaturized, windowOccluded, isActiveRenderer, playing; double secondsSincePlaybackStopped; };
RenderState renderState(const RenderInputs &in, double settleSeconds = 3.0);
// AudioFeedCore.h
// Interleaved input (channels >= 1) → interleaved stereo; mono duplicated; >2 channels: L = mean of even-index channels, R = mean of odd-index channels; output clamped to [-1, 1].
void downmixToStereo(const float *in, size_t frames, unsigned channels, std::vector<float> &out);
```

- [ ] **Step 1: Write the failing tests**
```cpp
// PresetCycleCoreTests.cpp
CHECK(milk::sortPresetPaths({"b.milk","A.MILK","x.txt","c.prjm"}) == std::vector<std::string>{"A.MILK","b.milk","c.prjm"});
milk::PresetCycle c({"a","b","c"}, 1); CHECK(c.current() == 0); CHECK(c.next() == 1); CHECK(c.previous() == 0); CHECK(c.previous() == 2);
for (int i = 0; i < 50; i++) { int before = c.current(); CHECK(c.random() != before); }
c.setLocked(true); CHECK(!c.shouldAutoAdvance(25, 20)); c.setLocked(false); CHECK(c.shouldAutoAdvance(20, 20)); CHECK(!c.shouldAutoAdvance(19.9, 20)); CHECK(!c.shouldAutoAdvance(100, 0));
milk::PresetCycle f({"a","b","c"}, 1); CHECK(f.skipFailed(0) == 1); CHECK(f.skipFailed(1) == 2); CHECK(f.skipFailed(2) == -1);
milk::PresetCycle e({}, 1); CHECK(e.empty()); CHECK(e.current() == -1); CHECK(e.next() == -1); CHECK(e.random() == -1);
CHECK(c.indexOf("b") == 1); CHECK(c.indexOf("zz") == -1);
// RenderGateCoreTests.cpp
milk::RenderInputs on{true,false,false,false,true,true,0};
CHECK(milk::renderState(on) == milk::RenderState::Render);
auto t = on; t.hasWindow = false; CHECK(milk::renderState(t) == milk::RenderState::Off);
t = on; t.viewHidden = true; CHECK(milk::renderState(t) == milk::RenderState::Off);
t = on; t.windowMiniaturized = true; CHECK(milk::renderState(t) == milk::RenderState::Off);
t = on; t.windowOccluded = true; CHECK(milk::renderState(t) == milk::RenderState::Off);
t = on; t.isActiveRenderer = false; CHECK(milk::renderState(t) == milk::RenderState::Off);
t = on; t.playing = false; t.secondsSincePlaybackStopped = 1.0; CHECK(milk::renderState(t) == milk::RenderState::Settle);
t.secondsSincePlaybackStopped = 3.0; CHECK(milk::renderState(t) == milk::RenderState::Frozen);
// AudioFeedCoreTests.cpp
std::vector<float> o; float mono[] = {0.5f, -0.25f}; milk::downmixToStereo(mono, 2, 1, o);
CHECK(o == std::vector<float>{0.5f, 0.5f, -0.25f, -0.25f});
float six[] = {1, 0, 1, 0, 1, 0}; milk::downmixToStereo(six, 1, 6, o); CHECK(o.size() == 2); CHECK(o[0] == 1.0f); CHECK(o[1] == 0.0f);
float loud[] = {3.0f, -3.0f}; milk::downmixToStereo(loud, 1, 2, o); CHECK(o[0] == 1.0f); CHECK(o[1] == -1.0f);
milk::downmixToStereo(nullptr, 0, 2, o); CHECK(o.empty());
```
- [ ] **Step 2:** `./Scripts/run_tests.sh` → compile failure (headers missing).
- [ ] **Step 3:** Implement the three headers to the interfaces above.
- [ ] **Step 4:** `./Scripts/run_tests.sh` → all PASS.
- [ ] **Step 5:** Commit `feat(milkvanced): preset cycling, render gate and downmix cores`.

### Task 3: Visualizer view (renderer, audio, presets, keys, overlay)

**Files:**
- Create: `src/UI/MVVisualizerView.{h,mm}` (NSOpenGLView subclass + overlay subviews), `src/Integration/MVAudioFeed.{h,mm}` (visualisation stream wrapper), `src/Integration/MVConfig.{h,mm}` (cfg_vars)
- Modify: `src/Integration/Main.mm` (quit hook)

**Interfaces:**
- Consumes: Task 2 cores.
- Produces:
  - `MVConfig`: `NSString *MVPresetFolder(void)` (default path from Global Constraints, created if missing), `void MVSetPresetFolder(NSString *)`, `double MVAutoAdvanceSeconds(void)` (default 20), `void MVSetAutoAdvanceSeconds(double)`, `BOOL MVShuffle(void)` (default YES), `void MVSetShuffle(BOOL)`, `NSString *MVLastPreset(void)`, `void MVSetLastPreset(NSString *)`. Post `MVConfigDidChangeNotification` when a setter changes a value.
  - `MVVisualizerView : NSOpenGLView`: `- (void)setActiveRenderer:(BOOL)active;`, `- (void)reloadPresets;`, a `placeholderText` overlay API used by Task 4 (`- (void)showOverlayMessage:(nullable NSString *)message buttonTitle:(nullable NSString *)title action:(nullable void (^)(void))action;`), `@property (copy) void (^onOpenInWindow)(void);` (button shown only when set).
  - `MVAudioFeed`: `- (BOOL)copyLatestStereoFrames:(std::vector<float> &)out frames:(size_t *)frames;` (main thread or render thread, internally locked) and `@property (readonly) BOOL playing; @property (readonly) double secondsSinceStopped;`.

- [ ] **Step 1:** Pixel format: OpenGL 3.2 core profile (`NSOpenGLProfileVersion3_2Core`), double buffer, `wantsBestResolutionOpenGLSurface = YES`. Create projectM with `projectm_create()` once the context is current; `projectm_set_window_size` uses the backing pixel size on every reshape. Keep mesh size and FPS at projectM defaults; set `projectm_set_soft_cut_duration(2.7)` and `projectm_set_preset_duration` to a large value, because auto-advance is driven by `PresetCycle::shouldAutoAdvance` with `MVAutoAdvanceSeconds()`. Disable hard cuts (`projectm_set_hard_cut_enabled(false)`).
- [ ] **Step 2:** Audio: `MVAudioFeed` creates `visualisation_stream_v3` via `visualisation_manager::get()->create_stream(..., visualisation_manager::KStreamFlagNewFFT)` (or flags 0 if that constant doesn't exist). Each frame: `get_absolute_time(t)`, then `get_chunk_absolute(chunk, t - 1.0/60, 1.0/60)`. When that fails, return no frames. Downmix with `milk::downmixToStereo` (convert `audio_sample` to float) and call `projectm_pcm_add_float(handle, data, frames, PROJECTM_STEREO)`. Track playback state with `play_callback_impl_base`.
- [ ] **Step 3:** Frame loop: a CVDisplayLink renders on its own thread. Lock the GL context (`CGLLockContext`) around `projectm_opengl_render_frame` and the buffer swap. Every frame, read the state from `milk::renderState(...)`, with inputs gathered on the main thread into an atomic snapshot:
  - `Off`: stop the display link.
  - `Render`: draw.
  - `Settle`: draw with silence fed in.
  - `Frozen`: draw one last frame with a 20 % black overlay quad (or an NSView overlay with 0.2 alpha), then stop the link.
  
  Restart the link on any input change back to `Render` or `Settle`. Observe `NSWindowDidChangeOcclusionStateNotification`, miniaturize/deminiaturize, and `viewDidMoveToWindow` / `viewDidHide` / `viewDidUnhide`.
- [ ] **Step 4:** Presets: scan `MVPresetFolder()` recursively off the main thread, `milk::sortPresetPaths`, build a `PresetCycle` (seed from time), and restore `MVLastPreset()` via `indexOf`. Load with `projectm_load_preset_file(handle, path, smooth)`. On `projectm_set_preset_switch_failed_event_callback`, call `skipFailed` and load the next one. Save `MVSetLastPreset` on each successful switch. Rescan on `MVConfigDidChangeNotification`.
- [ ] **Step 5:** Keys, only when the view is first responder: → next, ← previous, R random, L toggle lock. The view becomes first responder on mouse-down and when `setActiveRenderer:YES` is called. The preset name (file name without extension) appears in a bottom-left label for 2 s, then fades over 0.3 s; L shows "Preset locked" / "Preset unlocked" the same way.
- [ ] **Step 6:** No presets: show the overlay message `No presets yet — put MilkDrop presets (.milk) in <folder>` (folder path with `~` abbreviated) and keep rendering projectM's idle preset.
- [ ] **Step 7:** Shutdown: an `initquit::on_quit` sets a global atomic `g_mvShutDown`, stops every live view's display link, destroys projectM under the context lock, and releases the visualisation stream. Views check `g_mvShutDown` before touching foobar2000 services.
- [ ] **Step 8:** Build with `--regenerate --install` → `BUILD SUCCEEDED`, all tests PASS. Commit `feat(milkvanced): projectM visualizer view fed by the visualisation stream`.

### Task 4: Panel registration + single-renderer coordinator

**Files:**
- Create: `src/UI/MVPanelController.{h,mm}` (NSViewController hosting one `MVVisualizerView`), `src/Integration/MVCoordinator.{h,mm}`
- Modify: `src/Integration/Main.mm` (`ui_element_mac` with `kMVGuidMilkVanced`, name "MilkVanced", description "MilkDrop visualizer (projectM)")

**Interfaces:**
- Produces: `MVCoordinator` singleton with `+ (instancetype)shared; - (void)viewBecameVisible:(MVVisualizerView *)v; - (void)viewWentAway:(MVVisualizerView *)v; - (void)claim:(MVVisualizerView *)v;` plus, for Task 7, `@property (nonatomic, weak, nullable) MVVisualizerView *windowView;`.

- [ ] **Step 1:** Rule: the most recently shown visible view becomes active (`setActiveRenderer:YES`). Every other registered view gets `setActiveRenderer:NO` and the overlay `Visualizer is showing elsewhere` with the button `Show Here`, which calls `claim:`. When the active view goes away, the most recently shown remaining visible view takes over automatically.
- [ ] **Step 2:** `MVPanelController` reports visibility to the coordinator from `viewDidAppear` / `viewDidDisappear` and from window occlusion changes.
- [ ] **Step 3:** Build with `--regenerate --install` → `BUILD SUCCEEDED`. Commit `feat(milkvanced): panel element and single-renderer coordinator`.

### Task 5: Preferences page

**Files:**
- Create: `src/UI/MVPreferences.{h,mm}` (follow `extensions/foo_jl_queue_manager_mac/src/UI/QueueManagerPreferences.mm` and `shared/PreferencesCommon.h`)

- [ ] **Step 1:** Add a preferences page "MilkVanced" with:
  - a **Preset folder** path field and a "Choose…" button (NSOpenPanel, directories only);
  - **Auto-advance** with a stepper from 5 to 300 s (default 20);
  - **Shuffle** as a checkbox;
  - a "Get presets" note pointing to `https://github.com/projectM-visualizer/presets-cream-of-the-crop` (static text, no network call).
  
  Changes go through the `MVConfig` setters.
- [ ] **Step 2:** Build with `--regenerate --install` → `BUILD SUCCEEDED`. Commit `feat(milkvanced): preferences page`.

### Task 6: ShellVanced Visualizer page (⌥⌘V)

**Files:**
- Modify: `extensions/foo_jl_shellvanced_mac/src/Core/ShellCore.h` (append `Visualizer`), `src/Integration/ElementHost.h` (add `kSVGuidMilkVanced`, same value as `kMVGuidMilkVanced`), `src/UI/ShellVancedController.mm` (`showCurrent`, `updateChrome`, `persistDestination`, `handleKeyEquivalent:`, a `visualizerHostView` modelled on `albumsHostView` ~425), `src/UI/ShellSidebarController.mm` (`rowForDestination` case: no row), `docs/shellvanced.md`, ShellVanced changelogs
- Test: `extensions/foo_jl_shellvanced_mac/Tests/ShellCoreTests.cpp`

- [ ] **Step 1: Failing test**: `CHECK(static_cast<int>(shellcore::DestKind::Visualizer) == 5);`. Run `./Scripts/run_tests.sh` and expect a compile failure.
- [ ] **Step 2:** Append `Visualizer` to the enum and run the tests again; expect PASS.
- [ ] **Step 3:** Page behaviour:
  - Host the element through `SVInstantiateElement(kSVGuidMilkVanced, @{})`, created on first visit and kept alive. When it's missing, show the placeholder "Install MilkVanced to use this section".
  - Title "Visualizer"; no artist header.
  - Not persisted, so it's never restored at launch.
  - ⌥⌘V toggles it like the Now Playing button: open it; if it is current, go back if possible, else to Albums.
- [ ] **Step 4:** Build ShellVanced with `--install` → `BUILD SUCCEEDED` and all suites PASS. Add the docs row and shortcut table entry, then the changelog lines. Commit `feat(shellvanced): Visualizer page hosting MilkVanced (⌥⌘V)`.

### Task 7 (phase 2): Standalone visualizer window (⇧⌥⌘V)

**Files:**
- Create: `extensions/foo_jl_milkvanced_mac/src/UI/MVWindowController.{h,mm}`, `src/Integration/MVMenu.mm` (`mainmenu_commands`)
- Modify: `MVCoordinator`, `MVPanelController` ("Open in Window"), ShellVanced `handleKeyEquivalent:` (⇧⌥⌘V posts `fb2k.toggleVisualizerWindow`), docs and changelogs for both components

**Interfaces:**
- Consumes: `MVCoordinator.windowView`, `MVVisualizerView.onOpenInWindow`, `fb2k.toggleVisualizerWindow`.

- [ ] **Step 1:** `MVWindowController` singleton creates the window lazily and toggles it open and closed:
  - Titled "Visualizer"; resizable; `NSWindowCollectionBehaviorFullScreenPrimary`; frame autosave name `MilkVancedWindow`, so it reopens on the same display.
  - Contents: one `MVVisualizerView`.
  - Esc leaves full screen when the window is full screen. ⌘W closes the window.
- [ ] **Step 2:** Coordinator: while the window is open its view is active. Every other view shows the overlay `Visualizer is open in its own window` with `Bring Back`, which closes the window. When the window closes, the most recently shown visible view resumes.
- [ ] **Step 3:** Panels set `onOpenInWindow` → their overlay button `Open in Window` (bottom-right, shown on hover) opens the window.
- [ ] **Step 4:** Register a `mainmenu_commands` item "Visualizer Window" in the View group (`mainmenu_groups::view`) that toggles the window. ⇧⌥⌘V: ShellVanced's key handler posts `fb2k.toggleVisualizerWindow`, and MilkVanced observes it and toggles the window. If the SDK lets the menu item carry a key equivalent, do not add one (avoid a double toggle).
- [ ] **Step 5:** Build both components with `--install` → `BUILD SUCCEEDED`, all suites PASS. Commit `feat(milkvanced,shellvanced): standalone visualizer window (⇧⌥⌘V)`.

### Final check (controller, after all tasks)

- [ ] Ask the user to restart foobar2000 and confirm three things:
  - the console shows `[MilkVanced] projectM 4.1.8`;
  - ⌥⌘V shows the visualizer (with the no-presets note until a pack is in the folder);
  - ⇧⌥⌘V opens the window.
