# core/common: what users of it have to know

From the workers' and reviewers' reports of wave 0, steps 3 to 9 and 11 (24 December 2026). The headers in `core/common` are the reference; the copies in section 3 of PLAN.md are the first drafts.


## Tests: at most ten at once on the whole machine

The user asked for this on 25 December 2026 after the Mac ran out of memory. It comes before older instructions that name more.

- ctest puts core's programs into the machine's 4 test slots by itself. Any other test, also a single one or a probe of your own, runs as `core/tools/test_slot.sh <program>`.
- Component builds and run_tests.sh run as `core/tools/build_slot.sh ./Scripts/...`: 3 at once with 2 tests each. Never raise the numbers in the environment.
- Changing code on purpose to see a test fail can make it loop or allocate without end: use a time limit of about 30 seconds (`perl -e 'alarm 30; exec @ARGV' <program>`), and change nothing that ends a loop without one. A watchdog ends test programs above 10 GB.
- Tests make no sound: no key event may end unhandled in a real window.
- A command may name a scratch folder that is gone since the restart of 25 December: create it again.

## Numbers, Codec

### Header changes since `da81c17a`

- **`Codec.h`, code:** `Fnv1a64::add` for `uint8_t` and `uint32_t`, the deleted template for other integers, and `#include <concepts>`.
- **`Codec.h`, comments:**
  - what strict base64 means
  - UUID length and version
  - when `randomBytes` throws
  - `below(0)` is 0, and `systemRandom` works from any thread
  - what a failed reader returns
- **`Numbers.h`, comments only:**
  - `parseDouble` limits
  - digits of other scripts and line breaks
  - rounding, "nan"/"inf" and negative counts
  - the note on `shortest`

**Change outside my files:** `core/check_layers.sh` now lists `common/Codec.cpp` in `PLATFORM_FILES`, because the Mac and Windows random sources differ. Another worker editing that line would cause a small merge conflict.

### What later workers must know

- **JSON writer:** use `significant(v, 17)` to keep the bytes of saved files, not `shortest`. Use `significant(v, 16)` for `NSNumber` text.
- **Hashing:** pass the exact type, such as `std::uint32_t{subsong}` or `std::uint8_t{0}`. `size_t` compiles on Windows but not on the Mac, so cast it to `std::uint64_t`.
- **Album Art:** `Uuid::parse` accepts braces, so its MusicBrainz id check must refuse them itself.
- **Remote:** `parseDouble` refuses a leading `+`, which Remote's `parseNumber` accepts.
- **Base64:** `decodeBase64` refuses surplus padding that `NSData` accepts.
- **Leading U+FEFF:** strip it before `leadingInt` or `leadingDouble`; otherwise they return 0.

### Open points

- The header copies in `PLAN.md` section 3 are out of date, now including the `Fnv1a64` overloads. I left them because the file isn't mine.
- On Windows `randomBytes` can still throw if the system has no random source.
- Not tested: real Windows, macOS 12, any component build.

My build and scratch folders are deleted, and no background jobs are running.

## Path, DateTime

### Header changes since da81c17a

These are comments only; no signature changed.
- **`Path.h`:**
  - names follow NSString; returned strings drop doubled and trailing separators and use `\` with Windows rules; views point into the argument
  - `root` is empty for `C:a` and `\a`
  - `normalize` resolves dots except in `\\?\`, and keeps the dot in `.\C:a` (new)
  - `join` always appends
  - what `fileName`, `parent` and `components` give for a root
  - `isWithin` includes the folder itself, resolves dots, and is false for `a` in `../a`, which text alone can't decide (new)
  - `safeFileName` is never empty, `.` or `..`, and cuts the end, extension included
- **`DateTime.h`:**
  - Gregorian calendar throughout, with out-of-range parts carried over
  - accepted ISO 8601 forms
  - fractions are cut off, up to 6 digits
  - `clockLength` cuts to whole seconds and gives `0:00` for negative or non-finite values

### Open points

- Nothing ran on real Windows, and no component was built with these files.
- `normalize` and `isWithin` don't remove dots or spaces at the end of names, which Windows does when it opens a file.
- foobar2000's own `file://` form on Windows, UNC included, is unchecked.
- `fileName`, `stem` and `extension` build a list of all parts on each call. Measure this before using them in hot loops.

### For later workers

- **`join` doesn't resolve `..`:** for untrusted names, check `isWithin(join(base, child), base)` or use `safeFileName`. These functions work on text only and don't follow links.
- **`normalize` doesn't replace `stringByStandardizingPath`** where links or `~` matter (Plorg's volume paths, the shared installer).
- **`clockLength` cuts, it doesn't round:** SimPlaylist's group headers and search results must round first. TIDAL's browser never shows hours, so `62:03` would become `1:02:03`.
- **`safeFileName` doesn't replace** TIDAL's `sanitizeComponent` or Intake's `sanitizedPathComponent`. Their rules differ and stay with the components.
- **`parseIso8601` is stricter than Foundation:** for example, it refuses 30 February and one-digit parts.

Build folders and scratch files are deleted, and no jobs are running.

## Text

### Header changes since `da81c17a`

- **`Text.h`:** only a three-line comment on `find`.
- **`TextTables.h`:** new and private to `Text.cpp`. This commit added `kIgnored` and `kSameLetters`.
- I edited no other worker's files.

### Open points

These all concern `find` with needles that start with a digit or an Indic letter:
- **Devanagari, Bengali and Gujarati** are still approximate; about 5% of searches differed in a harsh Devanagari mix.
- **Without `FoldCase`,** other scripts' digits don't match (`2` in an Arabic digit), and some invisible or joining characters give a different match. Up to 1.4% differed outside the Indic scripts.
- **Characters from U+3400 on** are outside the new table: mathematical letters (7.8%) and half-width Korean (2.3%).
- **Thai and Lao sara am** written as two characters is found by us but not by Foundation.
- **A needle of weightless Indic signs alone** finds nothing here; Foundation mostly gives an empty match at 0.

Not verified: real Windows, other macOS versions, use inside a component.

### For later workers

- `fold` turns invalid UTF-8 into U+FFFD. `SearchFold.mm`, `LocalTrackIndex.mm` and Intake's `foldWithCF` have their own fallbacks today, so check `isValidUtf8` first to keep stored keys.
- An empty needle finds nothing.
- `TextFoundationTests` takes about 25 seconds and may fail on a macOS with newer Unicode or collation data. The tables are frozen from 27.3.1.

The build folders are deleted and no background jobs are left.

## Url

### Header changes in `Url.h` since da81c17a

- **`Parts`:** new `hasHost` and `hasFragment`.
- **`cleanLikeNSURL(s)`:** new.
- **`encode`:** third parameter `alsoEncode`.
- **`fileUrl`, `pathOfFileUrl`:** a `path::Style` parameter, native by default, so `Url.h` includes `common/Path.h`.
- **Comments:** more exact. This round changed only comments, on `resolve` and `pathOfFileUrl`.

### Open points

- The copy of `Url.h` in `PLAN.md` section 3 is out of date; that file isn't mine.
- Not tested: real Windows, `PathCreateFromUrl`, WinHTTP, macOS before 27.3, and components (none built).
- `fileUrl` recognises `\\?\UNC\` only in capitals. Paths such as `\\.\…` and `\\?\Volume{…}` give a URL that `pathOfFileUrl` refuses.

### For later workers

- **Windows file links:** `pathOfFileUrl` returns `nullopt` for the forms above, so callers must handle that. It doesn't remove `..` segments.
- **Redirects:** pass the raw `Location` bytes to `resolve`; no cleaning is needed first. It always removes dot segments, while `NSURLSession` requested `/ok/%E9/../b` unchanged.
- **Tidal:** `splitLikeNSURL` followed by `parseQuery` matches today's code; no workaround is needed.
- **Cloud Streamer:** the same pair decodes untidy links that the Mac code leaves encoded.
- **Path sets:** `encode(…, Path)` escapes `:` only before the first `/`. A mutable copy of Foundation's set never escapes it.
- **Non-ASCII hosts:** in http, https, ws, wss, ftp and file URLs, scripts beyond Latin, basic Greek and Cyrillic, kana, common CJK and Hangul are refused.

## Executor, ShutdownGate, Observers, Collections, fakes

### Header changes since `da81c17a`

- **`Executor.h`:**
  - `LifeToken` can't be copied.
  - Comments state the rules for `dropPending`, suspend and `waitIdle`.
  - New in this round: nothing posted before a `runAndWait` task runs on the caller, and lane delays run in due order.
- **`QueuedLane.h`** (new file): in this round `LaneHost` gained `run(Task&)`, which wraps each task (the Mac's autorelease pool). `timer` must now call back one at a time, in due order.
- **`ShutdownGate.h`:**
  - Atomic flags.
  - A gate type parameter on `GateHeld`.
  - `Traits::Lock` only for entering and leaving.
  - New in this round: `pauseUnlessClosing` is a template.
- **`Collections.h`:** `TokenBucket::tokens(now)`, `ByteQueue::error()`, private members, and `BoundedCache` can't be copied.
- **`Observers.h`:** unchanged.

The only change outside my files is still `core/CMakeLists.txt` (`152db8ed`, 7 lines).

### Open points

- **Real Windows is untested.** The 1 ms rest may take up to about 16 ms there because of timer resolution. Input getting through is not tested; only painting and timers are.
- **Windows `Wait` timers** held back by a menu or drag are retried every 30 ms, so one that comes due just after the drag ends can overtake them.
- **Windows `atWall` times already past** fire in order of their time; on the Mac they fire in the order they were created.
- **Also untested:** system sleep, real menus and drags, and any component build.

### For later workers

- `runAndWait` from main now really waits for workers. An earlier task on that lane must not wait for main, or both hang. `dispatch_sync` behaves the same way.
- On Windows the waiting thread doesn't lend its priority, so waiting on a `Background` lane from main can be slow.
- Every new `LaneHost` must keep timer order. In `ManualExecutor`, `runAndWait` gives the lane its turn first, with `onMain() == false` for the earlier tasks.
- SimPlaylist's `BackgroundLayoutBuilder` can pass its `duration<double>` unchanged.
- **A menu or modal window opened inside a `postMain` task or a main timer** holds back every later `postMain` task and main timer on the Mac until it closes, because the main queue starts nothing while one of its own tasks runs. Only `WhileTracking::Wait` timers belong to the run loop: they hold back nothing when they open one, and run inside it whenever the default mode does. Windows has no such limit. To keep posted work running, open the window from the user's event or from a `Wait` timer. `MacExecutorTests` shows it.

My build folders are deleted and no jobs are running. The reviewer's probes are still in `/private/tmp/claude-501/s/009339711823/scratchpad/wave0b/exec/review/`.

## Geometry, Colour, Drawing, ArtPalette

### Header changes since `da81c17a`

- **`Colour.h`:**
  - `Rgba`, `Hsb` and the parameters of `mix` and `fromHsb` are `double` instead of `float`.
  - New: `toDisplayP3`, `themeColour(Argb)`, `Role::Red`, `Role::Orange`.
  - Comments extended.
- **`Geometry.h`:** new `Rect::centre()` and `addLines(path, points, close)`; comments on the radius limit, empty rectangles and cropping.
- **`Drawing.h`:** `struct ArtPalette` and `paletteOf(image, count)` removed; comments on gradient mixing and empty shapes and clips.
- **`ArtPalette.h`:** new, in `jl::palette`, with `paletteOf(const Image&)`. It has no parameters because the two component copies differ only in comments and namespace.
- **`Input.h`:** unchanged.

### Open points

- One early trial run had a single analog meter picture that differed strongly (up to 156/255). It never came back, in the builder's later runs or the reviewer's five, and the cause is unknown.
- `PLAN.md` section 3 still shows the old header blocks.
- The tie rule for hue bins in `ArtPalette` is documented but has no test.
- **Not verified:**
  - No component was built, and nothing ran on macOS 12 or real Windows.
  - `Canvas` and `TextMeasurer` are untried with Direct2D and DirectWrite.
  - `span`, `truncated` and `wrappedHeight` have no user yet.

### For later workers

- **Stored colours:** check the colour space and byte order of each before using `themeColour`. Spectrogram's LUT is P3 or sRGB depending on `_lutIsP3`.
- **Spectrogram:** add a test that its sRGB map seeds equal CoreGraphics' 8-bit numbers. The reviewer found all 36 equal, but no core test guards it. For arbitrary 8-bit sRGB colours, about 1% differ after rounding.
- **Spectrum's side line:** pass the P3 numbers to `toHsb`, not `toSrgb` of them.
- **Level Meter step 6:** scale ticks after the first label are drawn at 0.62 alpha today, not 0.35. Reproduce that or list it in `DEFECTS.md`.
- **Level Meter label check:** it uses the `CGRect` functions, which treat empty rectangles differently from `jl::intersects` (that one follows `NSRect`).
- **`ArtPalette` switch-over:**
  - `RGB` becomes `jl::Rgba`, `relativeLuminance` becomes `luminance`, and `contrastRatio` becomes `contrast`.
  - `washReadable`, `clamp01`, `SchemeSpec`, `kDarkSpec`, `kLightSpec` and `kWashChromaBoost` lose `detail::`.
  - `paletteFromImage` (CoreGraphics) still has to be written in `shared/mac`.
- **Mac files:** with `using namespace jl`, `Rect` and `Point` are ambiguous with `MacTypes.h`. Qualify them.

The build folders are deleted, no jobs are running and the worktree is clean.

## RealFft

### Open points

- **`PLAN.md` (not my file):** step 9 needs the new criterion above, and section 3.3 the new `RealFft.h` comments.
- **Intel:** the changed tests haven't run as x86_64. Rosetta stopped responding on this machine, and even an empty x86_64 program hangs at start. The reviewer's Intel run passed with the earlier tests.
- **Stuck processes:** four of my x86_64 test processes (PIDs 11805, 59252, 59908, 64216) hang in the kernel and ignore `kill -9`. They use no CPU; a restart should clear them.
- **Not tested:** a component build in Xcode (including the Accelerate linker option), real Windows, a physical Intel Mac, macOS 12.

### For later workers

- **"Output identical" gates:** record vDSP references with `re` and `im` on 64-byte boundaries. Otherwise, repeat a mismatch at 512 or 1024 points before treating it as a fault. This affects Spectrum at 1024, Spectrogram's 512 and 1024 stages, and BPM's 1024 frame.
- **vDSP against the portable transform:** compare float tones from 2^14 up against the loudest bin, not the RMS.
- **Inverse:** it is unscaled, so divide by `2 * size()`. The comment in `vDSP.h` that claims 1/N is wrong.

## SQLite, gzip

### Header changes since `da81c17a`

`Gzip.h` is unchanged. `Database.h` has only new comments, no signature changes:
- **`open`:** when `NotFound` is returned (new in this commit).
- **`bind`:** copies the value, needs `reset()` after a `step()`, and a failure shows in every `step()` until `reset()` (reworded in this commit).
- **`step`:** repeats its result after the end or an error until `reset()`.
- **`reset`:** clears the parameters too.
- **Indexes and lifetime:** parameters count from 1, columns from 0; a statement may outlive its database.
- **`execute`, `prepare`, `changes`:** one-line descriptions.

The copy in PLAN.md section 5 doesn't have these comments.

### Open points

- Once `Text.cpp` is merged, add `if (!isValidUtf8(path))` to `Database::open`, with a test. Until then, an invalid name creates a file with a replacement character on Windows, while the Mac refuses it.
- Not verified: real Windows (paths over 260 characters, network shares, permissions), a recorded Waveform Seekbar cache, and any component build.

### For later workers

- Call `reset()` before binding again. A forgotten one is now an error in `step()`, not a silent loss.
- Don't use `NotFound` from `ReadWriteCreate` to detect a missing folder; create the folder first.
- `NotFound` from `ReadOnly` or `ReadWrite` does mean there is no such file. Other refusals to open the file give `Failed`, not `Denied`.
- SQL that passes on the Mac can fail on Windows if it uses full-text search or math functions.
- The builder's notes on locking, busy timeout, `std::int64_t`, `bindNull` and the exact size check after `inflateZlib` still apply.

The build folders and my scratch files are deleted, and no background jobs are running. The reviewer's probe sources are still in `/private/tmp/claude-501/s/009339711823/scratchpad/wave0b/sqlite/review/keep/`.

## Json

### Header changes since `17ab4b12` (`Json.h`)

- **New:** `decimal()`, `isNull()`, `numberString()`, and explicit copy, move and destructor. A moved-from value is null.
- **Changed:** `type()` is no longer inline, and the private storage is different.
- **Comments:**
  - number text and kinds, and where Foundation's numbers differ
  - `set` and `push` on another type, equal keys, and what `==` compares
  - reader options, key order, and repair of invalid UTF-8

### Open points

- Not tested: real Windows, other macOS versions, real user files, Intake sidecars (no fixture) and any component build.
- `release()` is `noexcept` but allocates, so running out of memory there ends the program.
- `simplaylist-core-1.md` still says "Case is ignored and digit runs compare as numbers", which is incomplete.

### For later workers

- **Group cache and Remote:** use `Json::decimal(v, 1)` and `Json::decimal(v, 2)`.
  - `number(2412.3)` writes `2412.3000000000002`.
  - `decimal` rounds like `%.*f`, while the group codec uses `llround(v * 10)`. They can differ on ties such as 0.25, so pass durations that `keptGroupDuration` has already rounded.
  - Remote writes 0 for values that aren't finite; `decimal` writes `null`.
- **`Keys::Apple`** does not use `text::compareNumeric`. It differs from the Mac above all for Ukrainian, Serbian, Turkish, Icelandic and Japanese with `ー`. Greek, Russian, Polish with `Ł`, Vietnamese, German and French differ rarely. Symbols outside ASCII often differ.
- **Numbers that were read keep their text.** Foundation would rewrite `0.1` as `0.10000000000000001`.
- **Large objects:** `find` and `set` search linearly. Build a `Json::Object` and pass it to `Json::object()`.
- **ThreadSanitizer:** `atomic_thread_fence` gives false reports there, in any core code.


## Files, Settings, Http, Process, Secrets, Host, core/fb2k, shared/mac

### Header changes since `17ab4b12`

- **`Host.h`**: `HostSlot`, `HostParameters`, `hostSlot()` and `inShell()` replace `parseHostSlot`.
- **`Settings.h`**:
  - `SettingRow` gained `column`, `sameLine` and `read`; `decimals > 0` means the key holds a float.
  - New functions are `settingValue`, `changeSetting` and `settingText`.
  - `keys()` is sorted and needs a "." in the prefix. Saving an empty secret erases it.
- **`Http.h`**: added `kHttpPoll`, `checkRequest`, `RedirectChain` and `redirectedMethod`. Repeated headers become one line.
- **`Process.h`**: added `checkProcess`, `windowsCommandLine` and `LineReader`. Destroying `Processes` kills at once, without the `killAfter` grace.
- **`Files.h`**: comments only, no signature changes.
- **`Services.h` (Mac and Windows)**: `makeServices(ServiceOptions)`.
- **New headers**: `core/fb2k/SdkServices.h`, `core/simplaylist/HeaderBarModel.h`, `shared/mac/Bridge.h`, `shared/mac/ObjcName.h`, `windows/common/WinSupport.h`.

### Open points

- **Not tested:** real Windows, TLS, proxies, network shares, and anything inside foobar2000.
- **Wine can't show** a program that refuses to end, so the longest-grace test is skipped there.
- **If foobar2000 crashes on the Mac**, started programs live on. On Windows the job ends them.
- **`docs/cpp-core/COMMON-NOTES.md`** doesn't mention the header changes yet; it isn't mine.
- **Services still null:** calendar, folders, volumes, watchers, reachability, images, text and prompts.

### What later workers must know

- **Quitting:** release `Processes` in `on_quit`. That kills everything still running at once, where Cloud Streamer sends SIGTERM today. Don't use it for programs that need to clean up.
- **`SettingRow`:** don't set `decimals` on a key that holds an integer today, because the stored value would no longer be read. Use `format`, or `read` and `write`.
- **Redirects:** in `onRedirect`, adding a header that is already there appends to its value. Change the existing entry to replace it.
- **Windows programs:** `.bat` and `.cmd` never start, so tools must be `.exe` files.

The build folders and generated Xcode projects are deleted, and no job of mine is running.

## Learned in the first component round

- **Exports:** a Mac class or function outside `jl` with a core type in its signature exports a `jl::` name, and `check_services.sh` refuses it. Put `JL_HIDDEN` on the class or function itself, in the header and at the definition; on the namespace block alone it isn't enough.
- **Decimals in text:** `num::fixed`, never `printf`: Microsoft's runtime rounds ties the other way. A test needs a tie, such as 0.125, to notice.
- **Text that Foundation decoded:** `NSString` drops a leading U+FEFF and takes a lone byte A9 for U+FFFD; `text::` functions don't. Where the result is stored (ids, keys), copy the old behaviour, as `core/plorg/Folding.cpp` and Intake's `normalizePath` do.
- **`text::normalize`:** old Hangul can become U+FFFD; the vowel signs U+0F73, U+0F75 and U+0F81 can need two passes, as with Foundation.
- **vDSP:** last bits depend on the buffer's alignment at every size, not only 512 and 1024.
- **Moved test suites** may keep their own harness. In the older ones `CHECK_EQ` can cut to integers; look before you rely on it.
- **References** recorded from the old code are never recorded again to make a test pass.
- **Fixtures compared byte for byte** need a `.gitattributes` with `-text` beside them, for checkouts on Windows.
- **Paths:** a function that takes a file path needs `path::Style`, with tests for drive and share paths.
- **Windows `ctest`:** add `--timeout 300`; one run under Wine hung.

## Shared rules and the Mac adapters (step 12)

- **Moved:** `PlayRouterCore.h`, `SourceTypes.h`, `DragEntities.h`, `LinkPaths.h`, `DependencyGate.h`, `UiMetrics.h`, `VisualTheme.h`, `PlainText.h`. The headers in `shared/` forward to them. What `shared/` uses is inline.
- **Versions stay in `shared/`:** a change in how the router, drags or link paths behave bumps `kRouterVersion`, `kPasteboardVersion` or `kLinkPathsVersion` there. `SharedVersionsTests` replaces four literal texts in these headers; whoever rewords one updates it.
- **Names:** `jl::router::Result` hides `jl::Result`. Link paths take a `NameRules` argument.
- **`check_services.sh`** allows `jl::` types as plain parameters and refuses them in template arguments.
- **`text::find`** passes over the whole text on each call when it isn't ASCII. Not in a loop over a long text.
- **Pictures in Mac views** come from `newDecoded` in `shared/mac/MacImages.h`: `ImageCodec::decode` clips to sRGB and is for core code. SimPlaylist's cover store uses `newPixels`, `newDrawn` in Generic RGB and `NSBitmapImageRep`; `encodeJpeg` would change the stored colours.
- **ImageIO:** never read properties and make a thumbnail from the same `CGImageSource`.
- **`TextMeasurer::truncated`** returns one line.
- **`MountInfo::hidden`:** skip volumes that are `network` or `hidden`.
- **Processes:** `Processes` ends all children when it goes. What must outlive the player, such as Intake's runs, isn't for it.
- **Workers:** end a process only by the PID of one you started, never with `pkill` or `killall`.
- **`lsof` can hang for good**, also on a local file, when a network share has stopped answering. Plorg's test section 26 runs the real one.

## Added after the second component round

- **Contracts:** `PlaylistKinds.h`, `BeatGridTypes.h`, `DecorationTypes.h`; the headers in `shared/` forward to them. `core/<c>/fb2k` includes the beat grid, Tidal and decorator APIs as `../../../shared/jl_..._api.h`.
- **Text as Foundation has it:** `text::decodeLikeNSString`, `findAll`, `replaceLikeNSString`, `num::isDecimalDigit`. Use these instead of a component's own copy.
- **Bridge:** `ns` drops a leading U+FEFF, `nsWhole` keeps it; `strictStr` refuses lone surrogates; `wallTime` and `ns(WallTime)` for dates.
- **HTTP errors** hold the address without its query. Take the reason with `failureReason`, never by cutting off the request's address.
- **Settings rows:** `offers`, `separatorsBefore`, `spokenName`, `prompt`; `storedSetting` doesn't clamp; `SettingsStore::onFailedWrite`. `MenuItem::indent`.
- **Files:** `visit` lists without a stat per entry and can be stopped. `rename` refuses a read-only target, in the fake too; `replaceFile` takes it.
- **Accented letters:** the Mac's `Files` and `Processes` hand on the bytes they get; `NSFileManager` and `NSTask` decomposed them. `decomposing()` in `shared/mac/Services.h` does as they did, for new names that the user sees and for arguments.
- **SDK:** `X::get()` ends the process when the service is missing; `tryGet()` doesn't. `core/<c>/fb2k/tests/*Tests.cpp` run against the SDK on Windows.
- **Tests that must run alone:** `jl_component(x ALONE NameTests)`. A fake that waits must sleep, not spin: a global queue runs only as many busy blocks as there are cores.
- **Differences:** `NSTextField.floatValue` skips line breaks, so `text::trim` first. `std::fma` on floats is wrong under Wine. `splitLikeNSURL` differs from `componentsWithString:` when an address has both an escape and a stray character.
