# Open-path probe

Timers for the playlist open path: cold start, switch-in, group detection, paint and
album art. Compiled out of normal builds. Used to measure, in a throwaway copy of a
foobar2000 profile. Not for a daily profile.

Status: the sandbox, the smoke and probes trials, the prefs overlay, the fixtures trial and the
timing matrix have run in the host: the baseline is in `docs/DEVLOG.md`. The reference shots haven't.
They pass against a fake tree and generated images only: see "Reference shots".

## Build

```bash
# From the component directory:
./Scripts/build_probe.sh                 # after adding files: --regenerate
./Scripts/build_probe.sh --archive       # and keep a copy named after the commit
```

Output: `build/probe/Release/foo_jl_simplaylist.component`. Release configuration, so
optimised. `build/Release` is not written, and there is no `--install`. `./Scripts/build.sh
--clean` deletes all of `build/`, including `build/probe`.

`--archive` also copies it to `~/Projects/Foobar2000-probe/components/<commit>.component`, as a clone
where it can be, about 5 MB otherwise, for `capture_refshots.sh --component` and `bisect`. It refuses
if `src/`, `Resources/`, `shared/` or the project's build settings differ from the commit, because
the copy has to be what its name says. An agent may run it: it starts nothing. A commit already
archived is left as it is.

## Three layers of off

1. **Normal build:** every `SPL_*` macro in `src/Core/OpenPathTimers.h` is empty and its
   arguments aren't evaluated. The generated project also leaves `OpenPathProbe.mm` and the
   panel's side, `PanelProbe.mm`, out, through
   `EXCLUDED_SOURCE_FILE_NAMES` (`PROBE_ONLY_SOURCES`), which `Scripts/probe.xcconfig` clears. An `#if`
   around the file isn't enough: the prefix header alone gives a translation unit a static
   initializer from the SDK (`service_by_guid<ui_element>` in `ui_element.h`), which moves
   `__text`.
2. **Probe build, no plan:** nothing arms without `SPL_PROBE_PLAN` in the environment. That holds for the
   prefs overlay and for the runloop observers and window wrappers of "The gap before the first draw" too:
   all of them are installed by the constructor, after that test.
3. **Armed:** the interlock below.

To check that a normal build has no trace of it:

```bash
BIN=build/Release/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist
nm "$BIN" | grep -c spl_probe                                # 0
nm "$BIN" | grep -c 'PanelProbe'                         # 0: its file isn't compiled
otool -arch arm64 -s __TEXT __text "$BIN" | shasum -a 256    # same with and without the macros
nm -u "$BIN" | grep -c CFRunLoopObserverCreate               # 0: no run-loop observers in a normal build
nm "$BIN" | grep -cE 'probe_fake|hostProbe|providerThrowLogs|probe_time|probeRows|probeRefresh' # 0: the fake sources and the host's record (U1-4), main's spans (U3-2 P1), the results' rows on record (P3)
nm -gU -C "$BIN" | grep -cE 'jl_router|jl_pb|jl_dep::|jl_kinds' # 0: the shared headers export nothing (D218, from W12)
```

`posix_spawn` is no sign of the probe's sampler any more: the shared dependency gate
(`shared/jl_dependency/JLDependencyGate.mm`) imports it in every build.

## Arming and the interlock

The constructor arms from `SPL_PROBE_PLAN`, the path of a JSON plan file, and logs
`proc_start` and `comp_loaded`. Until the interlock has passed, events only go to memory.

The interlock runs at the first host callback, an init stage or `on_init`, because
`core_api` doesn't answer in a constructor. It reads the plan's `sandbox` field and
disarms for good, writing only `refused.txt`, unless all of these hold:

- `core_api::get_profile_path()` is under `sandbox`.
- `NSHomeDirectory()` is under `sandbox`.
- `sandbox` doesn't contain and isn't inside the real user's `~/Library/foobar2000-v2`.

Paths are compared after `realpath`. A path that can't be resolved refuses, and so does a
profile that isn't an absolute `file://` path. The decision is in
`src/Core/OpenPathProbeCore.h`, with table tests in `Tests/OpenPathProbeCoreTests.cpp`.

## The sandbox

A second foobar2000 process runs against a clone of the profile, next to the daily instance,
with `HOME` and `CFFIXED_USER_HOME` pointing at the clone. `Scripts/probe_sandbox.sh` drives
it. Everything lives under `~/Projects/Foobar2000-probe/`, outside the repo, mode 700:

```
recovery/    A clone of the whole daily profile but waveform_cache/, plus the prefs export.
             Stays until a person has reviewed the run. Never overwritten by the script.
base/        The frozen clone every run starts from: no excluded components or their panels.
run/         A fresh copy-on-write copy of base per launch, with the probe build in it.
out/<name>/  One launch's plan file, events, manifests, prefs exports and lsof logs.
refshots/    Sets of reference shots, one folder per label. See "Reference shots".
components/  Probe builds kept by build_probe.sh --archive, one per commit.
local.conf   Untracked key=value lines, for what doesn't belong in a public script.
```

`local.conf` keys are under "Timing". A launch logs whether `music_mount` is there, or `no answer in 5 s`.

**The mount census (K19, G1).** Every launch lists the music share's smbfs mounts before it starts the process, into
`mounts-before.txt` in its folder, and `wait` lists them again once the process has gone (at its end, after a kill on a
timeout, or at a containment stop), into `mounts-after.txt`. A line is the mount point and the share's path, with a tab
between: the host and the user never reach a file or a printed line. The share is the one mounted at `music_mount`, by its
path whatever the host was called: one share can be mounted twice under two names for its host, which is how D241 found a
second mount of it, its point the first one's with `-1` after it. With no smbfs mount at `music_mount` (it's away, or not configured), every smbfs
mount counts. The launch picks that filter once, before it, and keeps it in `mounts-filter.txt` (the share's path in lower
case, or `*`); `wait`'s census goes by the same one (BC-F), so a music mount gone during the launch can't make another
share, mounted all along, read as a new mount of the music share. `mount(8)` reads the kernel's table and doesn't wait on a volume. `mounts.status` says what came of it: `same`;
`new:<point>[,<point>]` for a mount after that wasn't there before, which `wait` prints as `mounts=new:<point>`; or `unknown`
with no census before (`mount` failed then: the launch goes on) or none after. `launch.log` has `mounts_before <points>` and
`mounts_after <status>`. Nothing is ever unmounted: who made a new mount, and what still reads through it, isn't known here.
A new mount fails no launch. `measure_open_path.sh` puts the status into `measure.done` as `mounts=` and onto the launch's
line when it isn't `same` (`mounts=new:<point>`, on a failed launch's line too, and from BC-F on the line of one
`check_trials` rejects, "doesn't count", or on the FAILED message of one it stops at), and the report counts it and flags
each new one ("Report"), from BC-F the attempts it leaves out too (no `measure.done`, or replaced by a later attempt), from
their `mounts.status`. `capture_refshots.sh` puts `mounts=new:<point>` on its launch's line. In the self-test, `mount` is a stub
that swaps the machine's smbfs lines for the fake ones, so no self-test run sees a real share.

Excluded from `base`: plorg, tidal, scrobble, cloud_streamer, biography, bpm, shell. A
component on neither of the script's two lists isn't cloned either, and the script says so. A component joins the allowed
list only once `git grep -E 'NSHomeDirectory|Library/foobar2000'` over its source finds nothing (K19, D241): plorg and TIDAL
build the profile's path from the home folder, so in the sandbox they would read and write the daily profile. The shell
comes into a run copy only, by `prepare-run --add-component` ("Shell run copy").

### Prefs overlay

Why it exists: the second process shares the `com.foobar2000.mac` defaults domain with the daily
instance. `HOME` and `CFFIXED_USER_HOME` don't redirect `NSUserDefaults`.
`__CFPREFERENCES_AVOID_DAEMON=1` still reads the real domain and doesn't isolate writes. An app
copy with its own bundle id is ruled out (D25: its TCC prompt would wait on a person). The first
smoke launch wrote splitter frames, a table's columns and tabs keys into the shared domain.

What it does: in the probe build, armed only, the constructor swizzles `NSUserDefaults` so writes
to this app's domain go to the argument domain instead. It is volatile, never reaches cfprefsd,
and reads consult it first, including `CFPreferencesCopyAppValue`. It stays on for the life of the
process, also after an interlock refusal, so a refused process doesn't write either.

| Selector | With this app's domain | Other suites |
|---|---|---|
| `setObject:forKey:`, `setValue:forKey:`, `setInteger:`, `setLong:`, `setFloat:`, `setDouble:`, `setBool:`, `setURL:forKey:` | Overlay | Original |
| `setObject:forKey:inDomain:`, `removeObjectForKey:inDomain:` | Overlay, by the domain argument | Original |
| `removeObjectForKey:`, a nil value in a setter | See removals | Original |
| `setPersistentDomain:forName:`, `removePersistentDomainForName:` | Dropped and logged, not visible to reads | Original |
| `objectForKey:`, `boolForKey:`, `integerForKey:`, `dictionaryRepresentation` | Answer absent for a removed key | Original |

Funnels on Darwin 27, traced by message send: every setter above reaches `setObject:forKey:`, and
`removeObjectForKey:` is `setObject:nil`. The other typed getters and `valueForKey:` reach
`objectForKey:`; `boolForKey:`, `integerForKey:` and `dictionaryRepresentation` reach nothing else.
Each replacement is final for this domain and never calls its original, so a write is applied and
counted once however the setters funnel. `setURL:` stores what the real one stores, an abbreviated
path or an archive, compared in the standalone check.

Removals: the argument domain can only add values, so it can't hide a persistent one. A key with a
value below it, in `NSGlobalDomain` or the registered defaults, gets that value in the overlay,
which is what a real removal would uncover. A key with nothing below it is marked, and the four
read selectors above answer absent for it. Setting it again clears the mark.

Also handled: a non-plist value raises the same exception as the real setter; a nil key does
nothing, as it does there; values are deep-copied. KVO and `NSUserDefaultsDidChangeNotification`
still fire. Which instance writes where comes from the private `_identifier`: the standard instance
and a plain `init` carry the current-application constant. `initWithSuiteName:` refuses this app's
own id, returning nil. If `_identifier` is missing, every instance counts as this app's.
`synchronize` isn't touched: with nothing pending it has nothing to write.

Known limits:

- `CFPreferencesSetAppValue` gets past it. The host and every component the sandbox clones don't
  import it, by `nm -u`, but AppKit can't be checked that way.
- A write before the component loads isn't covered.
- `CFPreferencesCopyAppValue` and `objectForKey:inDomain:` still see the disk value of a removed
  key, and `persistentDomainForName:` for this domain answers what's on disk.
- Suite instances see the overlay too, as they would a command-line argument: the domain is
  process-wide.
- `registerDefaults:` after a removal doesn't uncover the new default.
- Cost, measured on a dummy domain: 2 to 3 ms to install, in a process that hadn't touched defaults
  before, after `comp_loaded`; about 25 us a diverted write, against about 100 us for a real one;
  tens of ns on a read. The cost per write grows with the overlay's size, to about 500 us at 1,200
  keys. Sandbox timings don't include the real write.

`prefs-diff` remains the guard, and clean is now the expected result. To read it, compare with the
`# prefs_diverted` lines. A key that changed with the sandbox's value, or changed with no such line,
got past the overlay, unless the daily instance wrote it. The daily instance can always change the
domain during a run.

### Rules the script enforces

- Every destructive or SQL path has to be under the probe root, plain, with no symlink on
  the way. The daily profile is only `stat`ed, or read as a `cp -c` source.
- `cp -c` or abort. `cp -c` falls back to a real copy across volumes or on a filesystem
  without clones, so the script first checks for one APFS volume, and aborts if the free
  space falls by over 1 GiB during a clone.
- A capture is consistent only if every database and playlist file has the same mtime and
  size before and after the clone, no journal is beside them, and the copies pass
  `PRAGMA quick_check`, opened read-only. Otherwise the copy goes and it retries for 5
  minutes, then gives up.
- `launch` refuses below 8 GiB free, with no recovery copy, without the before files, or
  with no daily instance holding its lock (`--no-daily-ok` skips that last one, once the
  smoke test has shown that the redirection holds).
- `wait` polls `lsof -p` at 1 Hz. A file under the daily profile, or a file open for write
  outside the sandbox, stops the run. So does the interlock refusing.
- A process is only ever killed by pid, after `lsof` confirms that it holds the run copy's
  lock and that it isn't the pid holding the daily lock. If that can't be confirmed, it is
  left alone and reported.
- Prefs diff: the guard over the overlay above. A frame key is logged, and with `--restore` put
  back only if its value is what the probe logged for the sandbox's window. Any other changed
  key is a stop, and a stop writes nothing.
- `prepare-run` writes only to the run copy's `config.sqlite`, with no process holding the copy,
  in one transaction, and reads it back. Keys and numbers are checked before they reach the SQL.
  `--no-volume-bookmarks` takes the host's volume rows out of the run copy only, and exits 2 if
  base has none, because a cut would then change nothing ("Volume cut"). `--no-art-store` and `--no-layouts`
  only remove from the run copy's `simplaylist_layout/`. `--add-component` and `--layout` write only into the run
  copy, and refuse before anything changes ("Shell run copy"). `--unanswered` (Z1, p8-design L4) takes
  `foo_simplaylist_mac.welcome_seen` out of every config table the run copy has, in the same transaction through the
  one SQL write path, which refuses any file but the run copy's, and exits 2 unless it then reads as gone: the welcome
  sheet is then unanswered in that copy alone, whatever base holds. It says how many rows it took out.
  `--seed-browsing <n>` and `--seed-legacy-browsing <n>` (P9-1, N16) write Browsing's switch, `jl.browsing.enabled`, or
  the key it had before P9-1 renamed it, `jl.browsing.mode`, as the whole number n into the run copy's `configInts`
  alone, in the same transaction, and exit 2 unless it then reads back as n ("Browsing hidden"). Each comes once.
- `promote-fixtures` is the only thing that changes `base` after it's made. It refuses unless the
  run copy's `index.txt` is exactly base's lines, in order, plus the two fixtures.
- `reclone` replaces the run copy by a clone of itself, with no process holding it: the same `cp -c` and
  the same 1 GiB check as a capture, into `run.reclone` beside it, and the old copy goes only once the new
  one is whole. A clone that fails leaves the run copy as it was. It touches nothing outside the run copy.
- The mount census only reads the mount table, and nothing in the script unmounts (the self-test holds it to no
  `umount`, `unmount` or `diskutil`).

Exit codes: 0 ok; 1 refused, nothing done; 2 the test failed; 3 stop launches.

`./Scripts/probe_sandbox.sh --self-test [dir]` checks the guards against a fake tree, under a
fake `HOME` with stubs for everything that reaches the real world. It touches no real profile
or prefs, and starts no foobar2000. The tests are in `Scripts/probe_sandbox_selftest.sh`.

### Shell run copy

For phase 5's panels runs: SimPlaylist inside the installed shell, or with the shell's parameters typed on a layout
line, in the real host. Two `prepare-run` options build it on a fresh run copy, one layout per reset:

```bash
P=./Scripts/probe_sandbox.sh
L=./Scripts/layouts
$P reset --component <archive>
$P prepare-run --add-component foo_jl_shell --layout $L/shell-tabs.txt --no-art-store
# or, each after its own reset:
$P prepare-run --layout $L/shell-typed.txt --no-art-store
$P prepare-run --layout $L/shell-chrome.txt
```

- **`--add-component <name>`**, for a name on `RUN_ONLY_COMPONENTS` (only `foo_jl_shell`). It clones
  `user-components/<name>` from the daily profile into the run copy's, with the script's one `cp -c`, then
  `xattr -cr`. Every file and link of the source is stat'ed (mtime, size, mode, link target) before and after the clone,
  and the copy is compared with it: a change, or a copy that doesn't match, takes the copy out again and refuses. The
  daily side is only listed, stat'ed and read as the clone's source; the bundle's `Info.plist` is read from the copy. Its
  `CFBundleShortVersionString` and its binary's sha256 and size go into `run/.extra_components`, one line
  `<name> version=<v> sha256=<hex> bytes=<n>`, and are printed. Also refused: not installed, no
  `<name>.component/Contents/Info.plist`, no binary, already in the run copy, a link out of its folder.
- **Why the run copy only.** foo_jl_shell stays on `EXCLUDED_COMPONENTS`, so base never holds it, and every other run
  copy (shots, timing matrices) is as it was. A plain `reset` drops the component and its record; `reclone` keeps both,
  like all else in the copy. The shell's worktree is never read: the copy is the build the daily instance has
  installed, and the record says which.
- **`--layout <file>`**: a plain file, not a symlink, of 1 byte to 64 KiB, with no line matching `EXCLUDED_PANELS`
  anywhere on it (a shell's page included), and naming `jl_shell` only when the run copy has foo_jl_shell or the same
  call adds it. It goes into a new file beside the run copy's `UI-Layout.txt` in one `write(2)`, is moved over it, and is
  read back with `cmp`, which exits 2 if it differs. Once per call.
- Both run with no process holding the run copy, under the root check, and refuse (exit 1) before anything changes.

Templates in `Scripts/layouts/`, generic and tracked:

| File | Panels, top to bottom | For |
|---|---|---|
| `shell-tabs.txt` | `simplaylist`; `jl_shell mode=tabs pages=simplaylist,albumlist` | the shell's tabs page, with a classic twin in the same window. Needs `--add-component foo_jl_shell` |
| `shell-typed.txt` | `simplaylist`; `simplaylist jl_host=shell jl_slot=main` | SimPlaylist's side of the shell's parameters in the real host, without the shell |
| `shell-chrome.txt` | `simplaylist jl_host=shell jl_slot=main jl_chrome=none`; the same with `jl_chrome=minimal` | `jl_chrome` in the real host |
| `bound-pair.txt` | side by side: `simplaylist jl_bind=guid:{@F10K@}`; `simplaylist jl_bind=guid:{@F50K@}` | W2's bound verdict, the phase 7 exit ("Bound panels") |
| `bound-mixed.txt` | side by side: `simplaylist`; `simplaylist jl_bind=guid:{@F10K@}` | W2's mixed verdict |
| `bound-one.txt` | `simplaylist jl_bind=guid:{@F10K@}`, alone in a splitter | `--edits --bound` |
| `status-panels.txt` | side by side: `simplaylist jl_chrome=none`; `simplaylist jl_bind=guid:{@F10K@}`; `simplaylist jl_bind=guid:{@F50K@}` | the status trial's panel rule (S6, "Status line") |

The bound templates hold placeholders, never a GUID: `prepare-run --layout` fills them in from base's index.txt ("Bound
panels"). They set their two panels side by side (`splitter vertical`), so each has a different x, the verdicts' first check;
each then has half the window's width.

- **Stacked, not side by side**, so each panel gets the window's full width. Half of a window of about 2,056 pt is
  narrower than the 1,192 pt of stored columns and group column, and no classic band would show.
- **Syntax**, from the form of base's own layout and none of its content: one space of indent per level; containers
  `splitter horizontal|vertical style=...` and `tabs`; leaves by element name, with `key=value` parameters.
  `splitter horizontal` stacks its children top to bottom and `splitter vertical` sets them side by side, read from
  which panels base nests where. Untested until the first panels launch, which should show 2 panels per layout, both at
  x = 0 and full width.

**Per launch.** Every check of a launch applies as it is: the manifest (the daily `user-components`, the shell's files
among them, must not change), prefs (D24), lsof (a daily-profile file, or a write outside the sandbox, is a stop), the
playback guard and quit-check. The launch points `HOME` at the run copy, so the shell's log and census paths, which
build on `NSHomeDirectory`, land there.

**Prefs.** A new layout changes the host's layout hashes, so expect splitter frame keys (`NSSplitView Subview
Frames ...`), taken as D24 says: diverted by the overlay, or logged and put back by `prefs-diff --restore`. Pass
`--allow-added-tabs` only if `foo_ui_std-tabs-*` keys appear; the templates have no `tabs` container.

`measure_open_path.sh --panels` builds the copy and runs the launch in one: see "Panels".

### Smoke test

One launch. From the component directory, with nothing else building:

```bash
S=./Scripts/probe_sandbox.sh
./Scripts/build_probe.sh
$S status
$S recovery
$S base
$S reset
$S manifest-before smoke-1
$S prefs-before smoke-1
$S census smoke-1 before
$S launch smoke-1 --trials smoke && $S wait smoke-1 --timeout 300
$S prefs-diff smoke-1
$S manifest-diff smoke-1
$S census smoke-1 after
$S smoke-check smoke-1
./Scripts/probe_report.py --census-verdict ~/Projects/Foobar2000-probe/out/smoke-1
```

The two census lines are the profile census (W1, "Census"): `measure_open_path.sh` takes them around every launch of its
own, and a smoke launch by hand takes them like this.

`smoke-check` prints one PASS, FAIL, STOP or INFO line per check, and ends with `SMOKE:
PASSED`, `FAILED` or `STOP`. A file lsof never showed is a FAIL, or an INFO saying the sample's too small below 4 polls,
as a launch of about 2 s has 2 and 3 can miss it too (`lsof-polls.txt` has one line per poll of `wait`'s, about 1.1 s apart; the one
`launch` makes lands about 0.1 s before `wait`'s first, so it adds no line). An INFO line says how long the wait
at quit took and how many workers were still in when it ended (`quit_wait`).

A drag's promise, on up to 20 tracks on a `mac-volume://` path or on a `file://` path through a link to a share, the first of each
volume first. A link to a share is the first symlink among a track's folders whose text names a place off the local volumes
(`shareLinkOnPath`, `OpenPathProbeCore.h`): the base's and the daily profile's music paths since D293. Only folders on a local
volume by their text are looked at, with `lstat`, and nothing past the link, so the walk can't wait on the share. Each link counts as
a volume. Other `file://` tracks aren't sampled, though `dragOffer` (`VolumeLocality.h`) promises some of them too: one whose text is off
the local volumes (a share's mount path in the track's own text), and a local one its check can't answer for (a folder it can't search, an
I/O error, a symlink that stays local). The sample is for the tracks the base and the daily profile keep on the share, which reach it
through the link since D293 (by `mac-volume://` before): a mount path in the text is how neither does, and a local track the check can't
answer for has no share behind it for the read back and the stats to look at. The promises are the ones the app's
drag source builds (`DragSourceBuilder.h`), for the sampled tracks as one drag, on main, so each carries the path and stats the builder
pairs for its track. Its capture holds the playlists' own handles, made again from the tracks' locations: a panel's commands capture only
from the playlist on screen while it's the active one, and the sample takes tracks from every playlist. Each is read without the drag's
shared reads, so one track with no answer doesn't stop the rest asking:

- `the drag source's promises: N of M tracks with a text path have one from the drag source, K with stats that aren't the track's`: M is
  the tracks with a text path, which the source has to promise, and N those it did. K counts, of the tracks the resolver answered for whose
  file has the host's stats for the track, the promises whose own check of that file (`textIsTheTrack`, through the same URL) fails: the
  source paired the track's path with another's stats. N below M or K above 0 is a FAIL, 0 of 0 is no result, and a probe build from
  before BL4 has no record.
- `promise read back: N of M equal the resolver`: what a promise gives a reader, a real item through a private pasteboard on the real
  host, against what the resolver says. M is the tracks the resolver answered for. N below M is a FAIL, and 0 of 0 is no result. With no
  answer, as on a volume cut, an INFO line says how many read the text path: a promise takes it only where the file there has the
  host's stats for the track (size and time, `fileAtPathMatchesHostStats`), and gives the rest no URL, so a cut volume's read 0.
- `the host's stats on the resolver's file: N of M`: the same check on the file the resolver names, by each promise's own stats, for the M
  tracks it answered for, where that file is known to be the track's, and how many of them the host has no stats for. Below M, those
  tracks would be left out of a drop after no answer or a slow one though their text path is right. It's an INFO, as it measures the
  profile's files: the host keeps the stats it last read, so a file another app changed since doesn't match. `the first file without
  them` gives its size against the host's and its time from the host's, with no path: a time off by the same amount on every file would
  be the units. It says `no promise from the drag source` or `the drag source's stats aren't the host's for the track` instead where
  the promise is what fails. `the drag source's promises` counts both, but only for a track with a text path. A track with none that
  the resolver answers for has no promise, as a drag start leaves it out, so it counts against N here and can be the first file, named
  `no promise from the drag source`, though `the drag source's promises` leaves it out of its M: `promise read back` counts it instead,
  below M with no URL, and so does `drag paths`.
- `the drag's entity list: S of C the same, in order, R read back, first F, local L` (W10): the JL entity list on the sampled
  drag's one item, as `PanelWindow::dragSource` makes it (`firstItemForWriters:internalData:entitiesPlist:reads:`),
  read back as another component's drop reads it (`jl_pb::readEntities`, on the main thread, from a pasteboard of the probe's own
  holding the item's value, so no promise is read): C the capture's tracks, R the locations read back, S those with the capture's
  location and subsong at their place. S = R = C with `local 1` (the sample's tracks are all on this Mac) passes, 0 of 0 is no
  result, anything else fails. `the entity list with no file to offer (K5)` is the same for a scratch list of three `tidal://`
  handles in no playlist, whose drag has no file writer, so the list rides on the plain item: it also needs
  `first pasteboard_item, local 0`. A probe build from before W10 has no record. Neither says Finder takes the extra type, nor
  that a drop in another component reads it: that's the hands-on drag.
- `drag paths on mac-volume or a link to a share, text against resolver`: what a drag start takes the path from, the host's text, against
  the resolver. They needn't be the same with the volume there: a mount name that's out of date gives a text path that differs (D82), and
  the line under it names the first. A track through a link has its path as its text, so its two are the same by their making. It's an
  INFO, as the promise is what makes that drag right (`DragNativePath.h`).
- `drag sample`: how many tracks were read, and how many volumes had their first track read. Only those volumes' text was compared, and of
  those, not a track the resolver gave no answer for, so `the drag sample was cut` says when something was left out: a track not reached by the
  5 s after which none starts, a volume past the 20, or a playlist looked at only to item 200. It adds that a stale mount name could be in what
  it left out only where a volume went unread, a track read had no answer, or a playlist looked at in part could have hidden one, as such a
  name belongs to a volume. The lines don't say whose track had no answer, so any of them counts.
- `the drag sample's paths: M tracks on mac-volume paths from V volumes, L through a link to a share from K links` (P9-DS): what the
  list was made of, M + L its tracks and V + K the volumes above. A base on the shadow link has M = 0. A probe build from before P9-DS
  has no record, and it sampled `mac-volume://` tracks only, so on such a base it has no sample: INFO, not a failure.

What a pass doesn't say: the sample reads on a worker, where the resolver has up to 10 s, and a real drag reads on main, where it has
1 s and then the text path stands if its file has the track's stats, and a drag stops asking after one slow answer. So it says that a promise asks and hands over what
it hears, not that a real drag on a slow volume hears it in time. It reads the drag source's writers, which `dragPromise` makes, not the
capture a panel's commands take at a drag start (`--listops`' drag steps go through that, and record counts), and no gate here reaches the drag's one
item, which is all a one-track drag has: `+[SimPlaylistDragItem firstItemForWriters:internalData:entitiesPlist:reads:]` wraps it, under
`Tests/DragItemTests.mm` with no host since B6a, and a real one-track drop is a hand check. A hung share can hold the sample past its 5 s,
as a track already going has no limit, until the launch's `wait --timeout` kills it. These lines then say `no record`, as they do for a probe
build from before them, and so does the wait at quit's, as the launch never got to its quit. `the plan didn't finish` is what tells the two apart.

Removing panels changes the host's layout hashes, so a launch writes
`foo_ui_std-tabs-*` and splitter keys. Those should now appear as `# prefs_diverted` lines and
not in `prefs-diff`, which should say `clean`. `--allow-added-tabs` stays for a run where they get
past the overlay: without it an added tabs key is a stop. It shouldn't be needed.

Whether a TCC prompt or an alert from another process appeared isn't something the script can
see directly. It saves what `tccd` logged, and the plan finishing on its own is further
evidence.

### Probes trial

A second launch, on a fresh run copy:

```bash
$S reset
$S manifest-before probes-1
$S prefs-before probes-1
$S launch probes-1 --trials probes && $S wait probes-1 --timeout 300
$S prefs-diff probes-1
$S manifest-diff probes-1
grep '^# probe' ~/Projects/Foobar2000-probe/out/probes-1/events-*.tsv
```

It creates one playlist in the run copy, and writes to no media file.

| Lines | Question |
|---|---|
| `l13 startup_count`, `l13 event=ensure_visible` | Does the host fire ensure-visible at startup, or on a switch? `control_ensure_visible` is the control. Per track is not covered: the playback guard allows no playback |
| `m4 step=... event=...` | The event order of a clear-then-add, of the undo and redo after it, and of the undo after a plain remove |
| `redo_before`, `redo_after`, `after_backup redo`, `after_clear redo` on the `m4` lines | Does redo availability tell undo and redo from a replacement? On `event=removing` and `event=added` they are the values the Finder-open detector gets. `clear_add_on_redo` and `plain_clear_add_on_redo` show whether a backup or a clear resets redo |
| `m8 resolved shown disabled ran windows_opened` | Does `main_playlist_search` resolve, is it enabled, and does running it open a window? |
| `m8 walk` | What the search-item title walk finds, without running it (Cmd+Shift+F's last step since S37; Cmd+F's before): each item, `enabled` as it stands and `enabled_after_update` after `[menu update]`. The walk takes the first one, enabled or not (D45): every item it lists has an action, and the shortcut sends it. The menu bar takes the item's own key if `key` and `mods` say it has one, by its own validation, where `enabled` counts. `app_active` and `key_window` say whether the states can stand for a real key press: menu validation follows the responder chain, and a background launch has no key window |
| `m8 shortcut chord= path= action=`, `m8 shortcut_summary cmd_shift_f= cmd_option_f=` | The collision check for Cmd+Shift+F (design S37, H5): every main-menu item, at any depth, whose key equivalent is Cmd+Shift+F (`cmd_shift_f`; an uppercase F counts as Shift, AppKit's rule) or Cmd+Option+F (`cmd_option_f`, the plan's fallback chord), with its path of titles; then the counts. SimPlaylist's key monitor sees the key before the menu bar, so a `cmd_shift_f` item would never get it in a window with a panel or a jl_search. Read by hand: no report check |

The `on_init` order is in every events file: `comp_loaded`, `init_stage`, `on_init`,
`instantiate`, `load_view_b`.

### configStore notify check (A0)

Step A0 of `docs/design/2026-12-18-display-profiles-and-file-info.md` (A.6, "A0 runs before A1"): does a configStore write
made in the process fire a notify that `configStore::addNotify` registered for its key? `configStore.h` has `callNotify` for
changes made outside the process and says nothing of the rest, and the router's switch notify (`JLPlayRouter.h`) has never been
seen to fire for one ("Router", "Not verified in the host"). The answer settles A.6's change signal before A1 freezes the
contract. A launch on a fresh run copy:

```bash
$S reset
$S manifest-before notify-1
$S prefs-before notify-1
$S census notify-1 before
$S launch notify-1 --trials notify_check && $S wait notify-1 --timeout 300
$S prefs-diff notify-1
$S manifest-diff notify-1
$S census notify-1 after
./Scripts/probe_report.py --census-verdict ~/Projects/Foobar2000-probe/out/notify-1
./Scripts/probe_report.py --notify-check ~/Projects/Foobar2000-probe/out/notify-1
```

A plan trial, not a launch option or a driver mode: it needs no plan field, no service registered at load and no fixture, and
nothing runs in a launch that doesn't name it. The trial (`notify_check`), from the first draw, on main: `addNotify` on the
probe's own key, `jl.probe.notify_check` (a key from an earlier launch deleted first, `pre=1`), then writes through
`fb2k::configStore` itself, not the probe's overlay or pins: set "a", set "b", set "", set "c", delete. After each write it
counts the callbacks that came inside the call, within two main-queue hops and in the 250 ms after those, and reads the key
back; after the last, 2 s more for any later callback. Then the notify is released and the key read as gone (deleted again if
not, `left=1`). About 3.5 s from the first draw. It writes nothing else; the census doesn't cover `jl.probe.*`, so the probe's
`gone=1` is what says the run copy holds nothing of it after.

One line, after `trial_begin kind=notify_check key= on_main= pre= registered=`:

```
# notify_check index= set= change= empty= delete= thread=main|other|mixed|none after_empty= sync=<5> late=<5> tail=
  callbacks= on_main= off_main= readback=ok|<steps> empty_reads=missing|empty|other pre= left= gone= released=
  status=ok|error|quit where=-|<step>
```

`set`, `change`, `empty`, `after_empty` (set "c") and `delete` are each write's callbacks within two hops, `-` for a write
that didn't run; `sync` and `late` are the five writes' callbacks inside the call and in the 250 ms after, in that order;
`tail` those in the last 2 s. `thread` is where the callbacks ran. `empty_reads` is what set "" read back as: `missing` if
the store takes it as a delete. The trial ends `trial_end kind=notify_check status=`, `ok`, `error` (a configStore call threw
at `where`, or the notify didn't register) or `quit`.

`probe_report.py --notify-check <folder>` prints a table of the writes, the four answers (a first set, a changed value, an
empty-string set, a delete: yes, late, no or not run) and the thread, as markdown, then what they mean for A.6: no notify for
any set (the delete aside, which a writer never makes) is the design's case for `kKindsChangedNotification`. It exits 2,
with no answer for A.6, if the check didn't finish clean: no line, an error, writes off main, a read back other than written,
the key left or still there, the notify kept. `Tests/probe_report_check.py` holds it on a fixture (`notifyok`, synthetic).
Not run yet.

## Timing

`Scripts/measure_open_path.sh` runs the matrix through `probe_sandbox.sh`, and
`Scripts/probe_report.py` writes the table. Nothing else should run on the machine meanwhile: no
agent, no build. Another session's build during a run means a rerun.

### local.conf

Everything personal the driver needs, in `~/Projects/Foobar2000-probe/local.conf`, one `key=value`
per line. Nothing but the GUID of a playlist: names stay out of the plans and the reports.

| Key | What |
|---|---|
| `music_mount` | The path of the mounted music volume. Set and missing, or not answering in 5 s, is a refusal at the start of `measure_open_path.sh` and of `capture_refshots.sh`: the art rows and the shots would mean nothing. A `probe_sandbox.sh launch` only logs it. `--no-volume` needs it, to see if the cut held. Past the start, each of `measure_open_path.sh`'s launches has a check that runs in a process of its own and waits 5 s: `measure.done` then says `stat_ms=timeout`, the report has a line, and the launch goes on, with that process left behind until its stat comes back. So a cut label, whose host doesn't need the mount, isn't held up by it. `capture_refshots.sh` looks the same way after each capture, and missing or not answering there is exit 2 with nothing stored. Not tried on a real mount that has stopped answering: the self-test puts a sleep there instead |
| `guid_p1` | The largest playlist: 22,781 tracks when the design was written. First source of `probe 50k` |
| `guid_p2` | 9,699 tracks. First source of `probe 10k`, second of `probe 50k`, and a control row |
| `guid_p3` | 8,732 tracks. Third source of `probe 50k` |
| `guid_p4` | 8,557 tracks. Second source of `probe 10k`, fourth of `probe 50k`, and a control row |
| `guid_fill` | Any playlist of a few hundred tracks or more, fifth source of `probe 50k`: its first tracks fill up to the size |
| `guid_cached` | The largest playlist 1.6.x had a group cache for, 1,968 tracks. A small real playlist, beside the fixtures |
| `guid_subgroups` | Optional. A playlist with subgroups, for the reference set's one shot that needs them. Without it, `guid_cached` |

The GUIDs are in the frozen clone's `index.txt`, one `<GUID>:<name>` per line, with CRLF and a byte
order mark. To see them with sizes, in a terminal and nowhere that gets committed:

```bash
cd ~/Projects/Foobar2000-probe/base/Library/foobar2000-v2/playlists-v2.0
tr -d '\r' < index.txt | sed $'1s/^\xef\xbb\xbf//' | while IFS=: read -r guid name; do
    printf '%10s  %s  %s\n' "$(stat -f %z "playlist-$guid.fplite")" "$guid" "$name"
done | sort -rn
```

A run checks every key before the first launch, including that base has that GUID, and refuses
otherwise. `--dry-run` says what's missing and goes on.

### Running it

From the component directory, with the probe build up to date (`./Scripts/build_probe.sh`):

```bash
M=./Scripts/measure_open_path.sh
$M --matrix full --label baseline --dry-run       # what it would do; starts nothing
$M --fixtures                                     # once
$M --matrix full --label baseline --rows 10k-deep # worth doing first: six launches
$M --matrix full --label baseline                 # finishes what's missing
```

It prints the launch count and an estimate first, then one line per launch. A rerun with the same
label finishes what's missing, so stopping it costs at most the sample it was on. `--no-daily-ok`
is for a run with no daily instance open.

It exits 3 at once on exit 3 from anything it calls: a prefs key other than a frame, a daily file
changing, or a containment hit. That is the orchestrator's stop rule, with no retry. A crash or a
hang gets one retry on a fresh copy, then it exits 2. It also exits 2, without a retry, if a cold
trial's first rebuild was on another playlist with no switch from the host before it, if a switch
trial ends on another playlist, if the seeded anchor doesn't arrive, if a trial can't run, if a
launch with no volume bookmarks had a file open on the mount, or if the probe build is older than the
script, because a retry would show the same. A launch the host's switch got ahead of is run again
instead: see "Cold rows".

### An old build

`--component ~/Projects/Foobar2000-probe/components/<commit>.component` puts that archived probe build (`build_probe.sh
--archive`) in every run copy the run resets, a first visiting launch's too, so an old build and the tip can be two labels
run back to back, on one screen and at one load. Not with `--reuse-run`, which resets nothing, or `--fixtures`. Each
launch's `measure.done` says `component=<file>` or `component=build`, the report says `Probe build:` with how many launches
each, and a label that ran two builds is flagged. The copy's owner carries the build, so a rerun under another build, or
with none, starts on a fresh copy rather than carrying on with a copy that holds the other one. Every `reset` notes the build
it put in, in `run/.probe_component`, and a `--reuse-run` launch records that: a copy an old build was left in, by
`reset --component` or this loop's last label, is named as that build, and one reset before the note as `component=unknown`.

Row by row, the two labels see the same screen and load whatever drifts during the sitting, and a rerun of the loop carries
on where it stopped, as every full-matrix sample starts on a fresh copy:

```bash
OLD=~/Projects/Foobar2000-probe/components/3d647e3330badf41d16b835cfec653da983bd259.component
for row in 10k-none 10k-mid 10k-deep 50k-none 50k-mid 50k-deep p4-saved p2-saved cached-saved; do
    $M --matrix full --label tip-full --rows "$row" || break
    $M --matrix full --label old-full --rows "$row" --component "$OLD" || break
done
```

What a build from before today's driver does with it, phase 1's 3d647e3 (the baseline report's) for one:

- **Anchors.** The driver writes each fixture anchor twice: the GUID row (`scroll_anchor.g.<GUID>`, S10 on) and the row 1.6.x
  keeps under the name (`scroll_anchor.probe_10k`), which a build from before S10 reads. From S10 on only the run-once migration
  reads the second, for a playlist with no GUID row, and these have one, so the tip opens where it did. Without it an old
  build would miss the seeded anchor and the driver would stop on `anchor_ok=0`.
- **Cache labels.** `expect` follows today's layout store (S13). A build from before it keeps v1 `group_cache` rows in
  `config.sqlite`, at most 500 groups, so the fixtures (1,011 and 6,877 groups) miss everywhere and the cached playlist hits
  cold: a full matrix flags its revisit cells and the cached row's OS-cold one. The timing rows are what compares.
- **Trials.** A probe from before a trial kind writes `# trial_error ... unknown_kind=` and the driver stops with "a trial
  couldn't run". 3d647e3 knows `cold`, `switch`, `smoke`, `probes`, `fixtures` and `shots`, so of the matrices only `full`
  runs on it: the first visiting launch of `hit`, `reduced` and `miss` starts with a `quiet` trial (D46), and `--edits` (S20),
  `--flick`, `--return`, `--shadow`, `--inflight`, `--estimated`, `--knob` and the builder's modes are later still. The edits
  trial's full replace is X1's: a build with the trial but not the replace runs the first five steps, and each trial is
  flagged for it.
- **A miss, there.** With no layout store and no v1 cache row for a fixture, every open of one is a miss on such a build. So
  its full matrix stands in for the miss matrix it can't run: at the deep anchor, its `cold app` column (the OS cache warmed by
  the OS-cold launch before, as the miss matrix's first launch does) and its `first visit` column are what the tip's miss table
  rows `cold app` and `first visit` compare with, first paint and positioned paint, and grouped paint where the host's switch
  (D46) left one.
- **Notes.** No `# screen` (X1) or `# first_draw` (N3): `Screens: not recorded` and `Refresh rate: not recorded.`, and no
  screen flag, so the old label can't say which screen it ran on. Run it interleaved with a tip label, row by row, and the
  tip's `Screens` line says where both were.
  No `draw_r4`, estimated flag or `focus_index`: each row's rule for a label from before applies, as for the baseline report.
- **That it ran.** Every launch has its `measure.done`, so `check_trials` passed: no `trial_error`, a `kind=` on every end line,
  `anchor_ok=1`. The report's `Probe build:` line names the archived build in every launch, every fixture cell's `Cache` row
  says miss, and its first paints are near the baseline's, the same rows on the same matrix.

### Display style

`--style list|rows|grid` (Y7) runs every launch of a run in one display style: each plan gets `pin_settings`
`{"display_style": 0|1|2, "rows_group_headers": 1}`, and from Y10 grid's has `"grid_tile_size": 1` too, the probe's run-wide
pin of the style keys ("Settings: the config overlay"), the first visiting launch's too. Without it a plan has no
`pin_settings` and the probe pins List, exactly as before, so every invocation without `--style` is unchanged. Every mode
takes it but `--fixtures`, `--styles` and `--decorated`, whose steps set the style themselves, and `--status` and `--fields`. `grid` draws Grid with medium tiles from Y9;
a build from before Y9 reads it as List, as the loader reads a style it doesn't accept yet. Rows here has light group
headers; a Rows run with none, or Grid at another tile size, is a plan the driver doesn't write.

`--rows-columns` (K3, unified-search S44), with `--style rows` only, puts five columns for Rows into every plan as
`rows_columns`: Album, Date, Codec, BPM and Duration, the document in `Scripts/fixtures/rows_columns_five.json`. Without it
Rows draws Duration alone, as the probe pins nothing stored ("Settings: the config overlay").

```bash
$M --matrix hit --label p6-b-rows-flick --rows 10k-deep,50k-deep --flick --style rows   # Rows' flick, per fixture
$M --matrix hit --label k3-rows5-flick --rows 10k-deep,50k-deep --flick --style rows --rows-columns   # with five columns
$M --matrix hit --label p6-b-list-flick --rows 10k-deep,50k-deep --flick                # List's, for the same sitting
$M --matrix hit --label p6-c-grid-flick --rows 10k-deep,50k-deep --flick --style grid   # Grid's (Y10)
$M --matrix hit --label p6-c-grid-hit --style grid                                       # Grid's first paint on a hit
$M --matrix miss --label p6-c-grid-miss --style grid                                     # and on a miss
$M --panels --layout Scripts/layouts/<file> --label p6-b-panels-rows --style rows
```

Give each style its own label. The report names the style under its Matrix line, `Display style, pinned by the plans
(--style): rows, light group headers in 6 launches.`, and says nothing of a style where no plan pinned one. It flags a label
whose launches drew in more than one style, and a launch whose plan pinned a style and whose probe noted no `# pin_settings`,
or another value, as a build from before Y3 draws in the run copy's own style. A plan with no pin draws in List, which the
probe pins with the values `--style list` writes, so a label of the two isn't flagged; its Matrix line still names the
launches with no pin, `list (no pin_settings)`.

In Rows a group's cover is in a cell at the left of each of its track rows, so what the art trials read of the view follows it
(`PanelProbe.mm`): `probeEachArtRectInView:` gives, for each detected group with rows in
view, its first cell that reaches below the view's top (`rowsFirstCellRowInView`, `DisplayStyle.h`). A cell is 4 pt in from its
row's top and bottom, so with the view's top in a row's bottom 4 pt the cell is the group's next track row's. It is out of view
when only the group's light header is in view, as List's art rect beside a header at the bottom of the view is, and when the
group's last track row holds the view's top under its cell, as none of its covers is then on screen. What's on screen
(`draw_r4`) folds each cover a draw paints as its cell across its row's full height (`-probeShownRectOfDrawnArt:`), so a group's
rows, whose cells are 8 pt apart at 48 pt rows, join into one run of y, as List's one rect is. List's rects and fold are as they
were. Visible art, the flick's Last step to all art, the return trial's verdicts and the panels' art counts then read Rows as
they read List. The rows a draw covers (`-probeRowsInRect:`) needed no Rows branch: Rows takes its rows as List does, from
`-rowAtPoint:` at the rect's top and bottom. `art_plan` is the row provider's, with one key per group in view and overscan
(Rows' plan is List's without the group column's gate), so its `a` is at most the detected groups in view in either style.

In Grid (Y10) a model row is a playlist index and the pixels are
`GridLayout`'s, so each of the readouts has a Grid branch:
- **The rows a draw covers** (`-probeRowsInRect:`, `draw_r1`): the playlist indices of the tiles of the tile rows the rect
  crosses (`groupsBetween`, as the draw takes them), with the open group's tracks the rect meets (none until Y11), first
  to last. A rect in neither, inside the open group's header or pad, gives the item a capture would, the first whose top is
  at or below the rect's top. With no groups every track is a List row, taken as List takes them. List's lines would give
  0 to the last track in Grid, as `-rowAtPoint:` at x 0 is in the left margin.
- **The art rects** (`-probeEachArtRectInView:`): each detected tile of the tile rows in view, with its cover's rect as the
  draw puts it down (`artBox` at the cover's origin and side, the rect `SPL_NOTE_ART_RECT` notes). A tile whose caption
  alone is in view gives a cover out of view, which callers leave out. Estimated tiles are never visited.
- **What's on screen** (`draw_r4`) folds a drawn cover as its bare rect: `-probeShownRectOfDrawnArt:` needs no Grid branch,
  as a tile draws its group's cover once, the way List's group column does.
- **An estimated group in view** (`-probeEstimatedGroupInView`, `draw_r3`'s flag): whether a tile of the tile rows in view
  is estimated. List's lines went by `-rowAtPoint:` at x 0 too. The timing tables' grouped paint goes by it, so a Grid miss
  shows estimated tiles in the first screen as its grouped paint after its first paint.
- **New readouts** for the styles trial: `-probeGridColumns` (0 outside Grid or with no groups), `-probeGridTileRect:` (a
  tile's cover and caption, by group) and `-probeGridArtWanted:visible:bytes:`, the art window Grid's draw gives the plan
  (`artGroupWindow`: half a screen each way within D175's 48 MiB), from the same inputs.
- **The anchor's item** (`draw_r5`, from Y10's fix): a draw's top track (`draw_r2`, `-anchorIndex:offset:`) is in Grid the
  hint while it holds, and once it lapses (a scroll, a push that moves its item, a width, an open, or a change of the
  tracks that leaves its index on another track; up to the Y9 fix after 027dfd8 also any reload, the open's last among
  them) the first track of the top tile row's leftmost open tile (§2.4). That needn't be the anchor's track with its tile
  row exactly at the top, and a miss's real groups taking the window's place changed it with nothing moving, so a Grid hit
  or miss read "First paint at the anchor 0 of 3" and "Anchor shift, rows 22" where the view held. In Grid, while a cold
  or switch trial has an anchor track (a switch's saved anchor, as its `trial_end` has it; a cold trial's plan's
  `anchor_seed`, as the panel's own can't be read before it draws), each draw adds `draw_r5`: that track's own item, its
  top from the viewport's top in 1/100 pt (`stylesItemY`, as the styles trial's width and open steps read it; `INT32_MIN`
  for no item), its height in 1/100 pt and the track. List and Rows draws have none, and their rows read as before. Run in
  the host at the P6-C tip (D195, D196): Grid hit and miss at the anchor in every column, shift 0 px. In the cold trial
  `draw_r5` has no item for the seed after the correction (`INT32_MIN`) while the cold column still reads at the anchor; not
  investigated, readout only (D196).

Visible art, the flick's Last step to all art, the return trial's verdicts and the panels' art counts then read Grid as they
read List. Grid's readouts were first checked in a scratch build of the view as the probe compiles it (DEVLOG, Y10); the P6-C
tip gates ran them in the host (D195, D196), where two readout faults turned up and were fixed in 027dfd8 (a width or open
step's fields cut at 63 characters, and the anchor read from the top track rather than the anchor's own item).

### Volume cut

`--no-volume` takes the music volume out of reach of the second process, and of nothing else: the
mount and the daily instance carry on as they are. Against a normal label on the same commit, the
difference is the remote share.

```bash
M=./Scripts/measure_open_path.sh
R=10k-deep,50k-deep,p4-saved,cached-saved
$M --matrix full --label net --rows $R
$M --matrix full --label net-cut --no-volume --rows $R
```

Before every launch of the label, the first visiting one too, `prepare-run` takes the run copy's
`mac.volume.<GUID>.bookmark` rows out of `configBlobs`. `launch` logs how many the copy had, and
`measure.done` keeps that as `volume_bookmarks=`. The report goes by that and not by the flag, so a
`--reuse-run` on a cut copy counts as cut, whatever it asked for. A fresh `reset` brings the rows back.
It also removes the run copy's `library-v2.0/folders`, as the host's library scans its watched folders at
launch by their own `file://` paths, which no bookmark gates. One that leads to the mount by a symlink was
seen open there in about a third of launches, on every build, and would end the label.
Base and normal copies keep them, so this is a trap on any label: a file on the mount in `lsof-poll.tsv` needn't be
the component's reading. A watched folder can reach the mount by a plain path, and the scan reads it at launch. A sudden change in how
often the mount shows is worth checking against the library's folders before the build: here it started when such a symlink was made.

Every row before Visible art compares straight. A trial that draws no cover in view, from the art store or
from memory, has no Visible art number in a cut label: every load comes back with no image, so the redraw
that asks for has no art to show. Last art answer compares instead, and its difference holds the decode as well as the network, and for a cover the host says
doesn't exist, the check that the track does.

A normal label's Visible art usually comes after its last answer, by the redraw and its draw: about 26 ms
in the 12 of t1-normal's 24 trials with a Visible art that have an answer too. It needn't. Last art answer is
fetches only, as a store hit marks no `art_done`, so a trial off the store or memory hasn't one at all. It's
any key wanted in view when its answer came, which can be a group with rows in view and its art rect out of
it, or one showing an older image meanwhile, and Visible art waits for neither. On labels from before S25 it
also holds loads from a first draw at the wrong rows, whatever came of them: three of s13-hit's revisits have
Visible art at 24-28 ms and a last answer at 179-1,163 ms.

Why this is enough, and why the `.originalPath` rows stay: "How a mac-volume path reaches the disk"
in `DEVLOG.md`. That is from reading the host, not from a run, so two things check it at run time. A
launch with no bookmarks that had a file open on the mount exits 2: the poll is 1 Hz and saw the
mount in 9 of 106 normal launches, so a hit shows the cut failed and no hit shows nothing. And the
report prints a fetch's time per request for the cut launches, where a cover over the network
takes over 100 ms.

The host isn't sandboxed, so a `file:///Volumes/...` path would still open. Base's playlists have
none, and its library root is local. A `base --replace` could bring some.

A modal alert isn't expected, from the same reading, and only a smoke launch reports one. Run it first
on a cut copy; a modal in a timing launch would show as a hang, which ends at the wall-clock timeout:

```bash
P=./Scripts/probe_sandbox.sh
$P reset && $P prepare-run --no-volume-bookmarks
$P manifest-before cut-smoke && $P prefs-before cut-smoke
$P launch cut-smoke --trials smoke && $P wait cut-smoke
$P prefs-diff cut-smoke --restore; $P manifest-diff cut-smoke; $P smoke-check cut-smoke
```

### Art store

`docs/ART_STORE.md` has the store. A fresh run copy has none, as `reset` starts from base, which leaves
`simplaylist_layout/` out.

```bash
M=./Scripts/measure_open_path.sh
$M --matrix hit --label art                          # visits each row at its anchor, then hits
$M --matrix hit --label art-slow --reuse-run --art-fault delay_ms=5000
$M --matrix hit --label art-cut --reuse-run --no-volume
$M --matrix hit --label art-empty --reuse-run --no-art-store
```

- **A first visiting launch primes it,** at each fixture anchor among its rows, one launch per anchor, and
  a plan waits for its loads at the end, so overscan is in too. A visit saves the covers of where it opens,
  so `deep` rows would otherwise miss under a hit label. `--matrix hit` and `reduced` then expect keys in
  view to hit, with `--reuse-run` too, since that's a copy someone primed. Its first trial is `quiet`, which
  waits out the host's switch ("Cold rows"): without it the first target took the focus change, lost its
  anchor, and its covers at the anchor were never visited.
- **`--no-volume --reuse-run` on a primed copy is the volume-away row.** The volume goes before the samples,
  and hits don't need it. A cut first visiting launch stores nothing, so `--no-volume` without `--reuse-run`
  says `any`.
- **`--no-art-store` is the store-empty row:** `prepare-run` removes the copy's `simplaylist_layout/art` before
  every sample, so layouts still hit and art doesn't. Keys in view are expected to miss.
- **`--art-slots <loads>,<background>`** (G1, `code-reviews/2026-11-05-v2/grid-art-design.md`) is a plan-file `art_slots`,
  `{"loads": n, "background": m}`, in every launch of the run, its first visiting one too: how many cover loads go out at
  once, and how many background loads (for keys no panel has in view: overscan, or a key that left the view while its load
  ran) hold further overscan back (`ArtLoadSlots` in `Core/ArtRequestQueue.h`; not a cap on background, BC-F). Whole numbers, `1 <= background <= loads <= 16`; the driver and the probe
  both refuse anything else, and the probe then runs the build's own slots and says so (`# art_slots_error`, flagged). The
  probe applies it at the plan's start, before anything asks for art, as `art_fault`, and sets the load queue's width to it.
  Without it the build's own slots run (`kArtLoadSlots`: 8 and 4 from G2, 4 and 4 before). With `--matrix` or `--styles`.
  For an A/B of two slot counts on one build, run each arm under its own label, alternated. `--styles --no-art-store` is the
  store-empty Grid: each styles launch's copy loses `simplaylist_layout/art` first, so the Grid steps fetch their covers
  again.
- **`--art-fault`** is a plan-file `art_fault`, for the samples and not a first visiting launch. A comma list:
  `delay_ms=<n>` waits at the start of each fetch, polling the abort and the flag. `answer=io` fails the fetch
  and `answer=noart` has it find no art, and a not-found then checks the track as usual. `answer=hang` waits for
  the shutdown flag, then ignores it for 1 s, as a kernel wait would, so with rechecks on each such launch takes the
  3 s at the plan's end and the report flags it. `recheck=false` queues no rechecks.
  This proves our code doesn't wait on the fetch. It doesn't prove a real slow SMB.
- **The report.** `Art store, in view` tallies each key in view by what the lane found (`art_store`), against
  the trial's `expect_art`, with `FLAG` on a miss under `hit` or a hit under `miss`, and on any corrupt file.
  `Rechecks` is one line over the label's launches: rechecks that found other bytes on a library nobody touched
  mean the host's bytes aren't stable. `The wait at quit` is another, from `quit_wait`, and a launch that left a
  worker in at its end is flagged. A label's plan stops its rechecks first, so `smoke-check` is the one that sees it under load.
- **The host's part of a fetch (G1).** `art_host` spans the host's part of `askHostForArt`, on the worker, inside the
  load's `art_mgr` or `art_mgr_over`, or a recheck's `art_recheck`: `a = 0` the cover file beside the track and the host's
  manager (`fetchArtFromHost`, with an `art_fault` delay inside it), `a = 1` the check that the track is there after a
  not-found (`trackIsReachable`). The rest of `art_mgr` is the hash, the render and encode for the store and the panel's
  decode, all CPU. The report's line `Art loads, the host's part ... against the rest` gives each load's host part and the
  rest, medians in ms, grouped by host calls in flight: how many `art_host` spans were out over the load's own, on average,
  itself included, rounded (a recheck's count as host calls). Rechecks' own host parts are left out and counted. A label from
  before G1 has no `art_host`, and no line. `Art load slots from the plans` says which launches ran a plan's `art_slots`.

### Fixtures

`--fixtures` is one launch on a fresh run copy. The `fixtures` trial creates the two playlists with
the host's API, reading the sources and writing to no media file, and the process quits, which
saves them. `promote-fixtures` then clones their files and `index.txt` into `base`. Base stays
frozen after that. `base --replace` loses them, and `--fixtures` makes them again.

| Fixture | Sources, in order | Items |
|---|---|---|
| `probe 10k` | `p2`, then `p4` up to the size | 10,000 |
| `probe 50k` | `p1`, `p2`, `p3`, `p4`, then `fill` up to the size | 50,000 |

Their counts are in `# fixture` lines. A source that's missing, or too few tracks, fails the
launch, and nothing reaches `base`.

### The matrix

| Matrix | Rows | Samples | Launches per sample | Launches | Estimate | For |
|---|---|---|---|---|---|---|
| `full` | `10k` and `50k` at `none`, `mid`, `deep`; `p4`, `p2`, `cached` at `saved` | 27 | 2 | 54 | 18 to 35 min | Baseline, phase 3 exit |
| `hit` | `10k-deep`, `50k-deep`, `cached-saved` | 9 | 1 | 10 | 5 to 10 min | S13 |
| `reduced` | `10k-deep`, `50k-deep`, `50k-none`, `cached-saved` | 12 | 1 | 14 | 6 to 12 min | Phases 4 and 5 |
| `miss` | `10k-deep`, `50k-deep` | 6 | 1 | 7 | 4 to 6 min | S18, phase 3 exit |
| `cold-hit` | `10k-deep`, `50k-deep`, `cached-saved` | 9 | 3 | 27 | about 9 min, and a clone per sample | N2's condition, phase 3 exit |

The estimates assume 15 s for a launch with one trial and 30 s for one with five. A smoke launch and
its checks took about 10 s, with 2.5 s to `loadView`. The rest is a guess at trials that haven't run:
art over the network and 50k detection decide it.

Positions: `none` has no saved anchor, so it lands by the focus. `mid` is 2,249. `deep` is 8,000 or
40,000, past what the sync prefix's 5,000 cap reached before S18. `saved` is whatever the real playlist has in `base`. The driver
seeds both fixtures before each launch, with the process down, along with which playlist opens. Seeds
go under `scroll_anchor.g.<GUID>`, the GUIDs from `base`'s `index.txt`. `none` takes the fixtures' v1
rows off as well, because a run copy's first launch copies a v1 row to a GUID key that has no row, and
a `saved` row gets its position that way.

**`full`, D28:** one fresh run copy per sample, and two launches on it. The OS-cold launch is the
cold trial alone. The app-cold launch has the same cold trial, with a warm OS cache and, for a
fixture row, a first visit of the other fixture and three revisits. A boot-cold start isn't
reproducible without `purge` and sudo, and a fresh clone is the nearest there is.

**What a row should hit (`expected_cache`):** a layout is saved once a playlist's full detection has
finished. `hit` and `reduced` start with a launch that visits every target, so everything hits, and a
miss is flagged. In `full`, nothing has been saved on a fresh copy, so its OS-cold trial and a first
visit are misses, and a later revisit hits. The app-cold cold trial and the first revisit of the
target are labelled `any`, because the host's own switch can cut a first detection short (D46). So
`full` doesn't reliably cover the hit path or the miss path in those two: the first is for `hit`, and
the second needs the layout folder taken away from a run copy with its process down. `cold-hit` labels both
of a sample's cold trials `hit`, as its first visit saved the target's layout in that copy.

**A clean revisit, S21:** a revisit hits the panel's memory, not the file. If no item event has touched the
list and no metadb change has come since its detection or validation in that launch was asked for, it's
`clean`: up as it was, with Handle copy and Background detection at 0, and nothing more to wait for. Any
`on_changed_sorted` in between, a display hook's included, and it validates once, as it did before, which
`Cache entry` names as `metadb moved`. Not yet seen in a run.

**`hit` and `reduced`:** one fresh run copy, a first launch that visits every target and switches
away so each is saved, then one launch per sample on that copy. In `hit`, every row is labelled
`hit`. From S13 on those rows should hit. Before S13, the report flags the fixtures, which is right.

**`--reuse-run`:** no reset and no first launch, one launch per sample, app-cold rows only. It uses
whatever is in the run copy, and refuses if there's none. It serves the hit rows when the run copy
is already primed, and the cold rows from A9 on, because a fresh copy would pay the migrations in the
first launch. The build is whichever the copy's last reset put in, and the report names it: see "An old build".

**`miss`, S18:** from S13 on a first launch saves the layout, so an app-cold row in `hit` or `full` is a hit, and
that leaves S18's path with no row. Here a launch that visits both fixtures at `deep` warms the OS cache. Then
before each sample, with the process down, `prepare-run --no-layouts` takes out the files directly in the run copy's
`simplaylist_layout/`, and the sample runs on that copy as `--reuse-run` does. So its cold trial and its first visit
are misses at the deep anchor, with the anchors and migrations as they were. The art store stays, though it's in
that folder: a real list with no layout file can still have its covers, and it isn't what the row is about. `--no-art-store`
takes that out as well. With `--reuse-run` there's no warming launch, for a copy that's warm already.
The first time back on the target is labelled `any`, as the host's switch can cut its cold trial short (D46).

The report adds "A miss against its target": first paint and positioned paint against 100 ms from the switch request on a
first visit, flagged over it, with what it read and what it took. A cold trial is in it too, counted from `loadView`, and isn't judged,
as about 100 ms before the first draw isn't ours (N3).

**`cold-hit`, an OS-cold hit, for N2's condition (X2):** N2 (`V2_PLAN.md`) is built only if OS-cold hit paint misses 100 ms, and
no other row opens a saved layout with a cold OS cache. `full`'s OS-cold launch runs on a fresh clone of base, where nothing has
been saved, so it's always a miss; `hit`'s first launch saves every target, but on the copy the samples run on, so their OS
cache is warm. Here each sample takes a fresh run copy, seeds it as its row does, and runs the hit matrix's first visiting
launch for its target alone: `quiet` (D46), then the target, away to a fixture and back, so its full detection has finished and
its layout is saved. With the process down, `probe_sandbox.sh reclone` replaces the run copy by a fresh clone of itself. Then
the seed again, as before every launch, and the OS-cold launch: the cold trial alone at the row's anchor, labelled `hit`. Then
the app-cold launch on that same copy, the same cold trial alone, so each sample gives both and they compare part for part. The
host's switch getting ahead of the panel in the OS-cold launch leaves the first visit's copy as it was, its target never opened,
so the launch runs again on a fresh clone of it. A crash or a hang may not have left it so, and its retry starts from a fresh
copy and visits again. It takes none of the options that change a sample's copy or add trials, and no `--reuse-run`. Of the old
builds only those with the `quiet` trial run it, as with `hit`.

```bash
M=./Scripts/measure_open_path.sh
$M --matrix cold-hit --label n2 --dry-run   # 27 launches: per sample a first visit, OS-cold and app-cold
$M --matrix cold-hit --label n2
```

Is a clone of a primed copy cold? The OS keeps a file's cached pages with the file (the unified buffer cache, per vnode), and an
APFS clone is a new file that shares the old one's blocks on disk and none of its pages in memory. The full matrix's OS-cold
launch rests on that (D28): its clone of base shares blocks that the run copies before it read moments earlier. A check on this
machine on 2026-11-13, with `mincore` on a mapping of a 256 MiB file: written and read, all its pages were resident; a `cp -cRp`
clone of its folder, none; that clone after a read of it, as a first visit leaves a copy, all; a clone of that clone, the first
one removed, none again. So `reclone` makes a primed copy as cold as `reset` makes base. What's warm is the same in both: the
app bundle and the system's libraries, which the daily instance holds; the pages of `config.sqlite` that the seed's edit and
`launch`'s count of volume bookmarks read, as both come after the clone in both; and whatever the disk keeps below the OS. A
real copy would read every file and leave the new ones cached, which is why `reclone` refuses one, as a capture does. In the
report, the evidence is each cold-hit table's last column: were the clone not cold, Launch to loadView (the host reading its own
files), Cache: file read (the layout file) and Draws (the metadata database) would read alike in both launches. The full
matrix's cached row read its 254 tracks in 60.7 ms OS-cold against 3.7 app-cold (D127), and that is the same metadata database.

The report adds "OS-cold hit, N2's condition": a table per target with an OS-cold column, an app-cold one, and the median of
each sample's OS-cold value less its app-cold one. Its rows: Cache, with `FLAG` on a miss; First paint at the anchor, under 100,
how many samples had their first paint under 100 ms where the list lands; First, Positioned and Grouped paint; Launch to
loadView; Unaccounted; Rebuild, to the first paint; Cache read and its four parts; Sync detection and its tracks read, none on a
hit; Draws, to the first paint; Other spans, to the first paint. Rebuild, Draws, Other spans and Unaccounted add up to the first
paint, each instant of main from `loadView` to the end of that draw in one of them. Under each table a line says where OS-cold's
first paint went beyond app-cold's. Draws is where the visible rows' text is formatted from the metadata database (the draw
path's `playlistView:columnValuesForIndex:`, from reading the code), and that read is what N2 would take out; the cache read is the
layout file, which N2 reads too; Unaccounted and Launch to loadView are the host's. Then N2's line: of the OS-cold samples that
hit, how many had a first paint under 100 ms where the list lands, and the first paint's median per target. An OS-cold hit at or
over 100 ms is flagged as N2's condition. A sample whose OS-cold launch missed is flagged and kept out of N2's line: its first
visit left no layout to open, and it needs a rerun under another label, as a rerun under this one counts it done. The plan's
rule: OS-cold hit paint over 100 ms means N2 is built; under it, the number is reported and N2 skipped.

**`--no-art-store`, `--art-fault`:** under "Art store". **`--flick`:** under "Flick". **`--return`:** under "Art after a return".

**`--rows`:** only these rows of the matrix. The control build of `fca88b0` plus the probe commits:
in its temporary worktree, `./Scripts/build_probe.sh`, then
`./Scripts/measure_open_path.sh --matrix full --label control --rows 10k-deep`. `reset` takes the
build next to the script it runs, and `base` and `local.conf` are shared.

Folders: `out/<label>.<row>.r<n>.<phase>.a<attempt>/`, with a first launch as `out/<label>.prime.a<n>/`,
another for a second fixture anchor as `out/<label>.prime.<anchor>.a<n>/`, a cold-hit sample's as
`out/<label>.prime.<row>.r<n>.a<attempt>/`, and `out/<label>.log` for what `probe_sandbox.sh` said. A launch counts once it has its `measure.done`,
written after its prefs and manifest checks.

### Trials

**`cold`** must be first in a plan. It is passive: its window starts with the process. The flush,
the notes and the anchor reading all wait until it has settled, so nothing on the startup path
touches a file. The only SDK calls it adds to that path are a read of the active playlist at the
first rebuild and at a `cb_switch`.

**`switch`** resolves its playlist, flushes, marks `switch_req`, calls `set_active_playlist`, marks
`switch_ret` and waits. It is by `name` for the probe's own, by `guid` with `index` as a fallback for
a real one. A target already active is skipped, because nothing would ever settle.

**Settled** (`isSettled` in `OpenPathProbeCore.h`, with table tests, D21): a rebuild has begun since
the trial started, the latest rebuild has signalled `groups_complete` (a clean hit, from S21, signals it inside
the rebuild, as an ungrouped list does), no job of the panel's is out
(`-probeEditWorkPending`, from S20: an edit can start one with no rebuild, a span off main or a window's
correction started again), no key in view is waiting for
art, no answer is waiting for its draw (the 16 ms batch, then `art_redraw` until the next draw), the
panel has drawn since that rebuild, and it has stayed undrawn for 300 ms. The quiet alone doesn't cover the
last answer, which can come long after the last draw. Then a flush, `# trial_end`
and 500 ms before the next. 60 s without settling ends the trial as `timeout`, flagged in the report.
A timeout never counts as settled.

**Cold settled** (`isColdSettled`, with table tests): the first rebuild has finished, the panel has
drawn, and either the host has switched away or the whole of "settled" above holds. The switch is the
explicit signal for one way out, `groups_complete` plus no art pending in view and 300 ms of quiet for
the other, so time alone still settles nothing. The quiet stays because a fast row has its completion
signal before the host has got round to switching, and it would end up saying the host didn't.

What the probe costs in a trial: a wakeup every 100 ms from 300 ms on, which reads a few counters and
does no file work. So an open under 300 ms has no wakeup from the probe in it. A `switch` statement
per `mark`.

### Cold rows

Why they need their own rules (D46): `core.activePlaylistIndex` decides what is active only until a
step of the host's own, on the main thread with no component on the stack, switches to the playlist
it remembers. Where it remembers that isn't known. Reorder `index.txt` and the target follows that
playlist. In daily use the two agree, so nothing shows.

That step has come at two different points. After the panel's first paint: 19 ms after it, 101 ms
after `load_view_e`, in the one launch seen. Or about 80 ms before `load_view_b`, so the panel's first
rebuild is already on the host's playlist. Of the 2 launches seeded with `--active` so far, one went
each way, so it looks like a race, and how often each way comes up isn't known.

What the end line says, and what happens:

| `first_rebuild_ok` | `switch_first` | `host_switched` | Means | What happens |
|---|---|---|---|---|
| 1 | | 1 | The first rebuild was on the target, then the host switched away | Normal. `active_ok=0` is expected. The report stops at the switch |
| 1 | | 0 | No switch while it was watching, the target's own playlist for instance | Measured whole, as a switch-in is |
| 0 | 1 | | The host's switch got ahead of the panel | The launch doesn't count and runs again, on a fresh copy for OS-cold and the same one for app-cold. Up to 12 times per sample, then exit 2. Its other trials are skipped |
| 0 | 0 | | The config edit didn't work | Exit 2, no retry |

Rerunning with the same label carries on after that exit 2. A launch that didn't count keeps its
folder, with no `measure.done`, and shows under "Attempts left out".

How to read a cold row:

- **Measured, up to the switch:** handle copy, cache read, sync detection, durations, the rest of the
  first rebuild, first paint, positioned paint, and grouped paint if one came before the switch. From S18
  on a miss has its window and its position before the first draw, so it has all three unless an estimated
  group is in view. Before it, a miss at a deep anchor usually won't have one, as the prefix doesn't reach
  it. A hit has its groups and its position before the first draw, so it has all three. Two exceptions, on a miss
  or a hit, and both come from a panel with no window yet, whose first restore has the placeholder's frame. With no
  saved position and a focus, it centres on the placeholder's clip height, and the second run centres on the real one's
  after that first draw. With an anchor near the end, a first frame taller than the real one stops short of it, and
  that first draw is short by the difference. The second run comes after the switch, so a cold row doesn't see either
  move. The short draw shows as a `FLAG` on `First paint at the anchor`. The centring shows nowhere: it passes `First
  paint where it lands`, and no trial has a focus with no anchor, so it's a check for a hand.
- **Not measured:** full detection and visible art. They show `n/a`, even if a sample's completion
  beat the switch, as samples that happened to would give a number biased low. They come from a first
  visit of that fixture and anchor, which isn't the cold start `V2_PLAN.md` §3.1 also sets targets for.
- **Almost never measured: `Moved after the first draw`.** All but one of the cold samples cut so far have one draw before
  the switch, with nothing to compare it to, so the row shows `n/a` there and not a 0.
- **`p4`, `p2` and `cached` have no switch trials**, so nothing gives those two numbers for them.
- **A launch where the host's switch came before `loadView`** never makes it into a row.

After the switch, the host's playlist rebuilds and loads its art. That finishes between the trials
(`# quiet_timeout` if it takes 60 s), overscan aside, so a first visit doesn't run on top of it. So
the first visit after a cold trial comes from the host's playlist, and its
outgoing save is that playlist's, not a fixture's.

The switch brings an add to the end of that playlist (`h_added`, one track per launch of a run copy) and,
going by where the view lands, a focus change to the new last track (`h_focus`, marked from AF2 on). Both
hop to main, and until S19 with no word of which playlist they were about, so they acted on whatever was on
screen by then. From S19 the add is noted with its playlist and reaches the panel in the next flush, which
the focus's handler takes first; when the switch's own block comes first, the same flush makes that
switch's one rebuild, where the add's handler used to rebuild a second time. From S20 a flush on the list
already on screen is no rebuild: it applies the add where it is, a `delta` span with an inline `span_sync`.
A cold trial waits them out. A plan with a switch first has `quiet` before it, for the same reason.

### Report

`./Scripts/probe_report.py <out folder> --label <label>` writes `<out folder>/<label>.report.md`. The
driver runs it at the end, and it can be rerun on any label. Labels and counts only, never a playlist
name, a GUID or a path.

One table per target and anchor, with columns cold OS, cold app, first visit and revisit, cells
`median / min` in ms. Cold counts from `load_view_b` (D10), with rows from `proc_start` beside them.
Switch counts from `switch_req`. In a cold column, `n/a` is a number the host's switch left a sample
without ("Cold rows"), and `(2 of 3)` beside a number says how many of the cell's samples it is from.

| Row | Definition |
|---|---|
| First paint | End of the first draw after this trial's first `rebuild_b`, with the window visible |
| Positioned paint | The first one at the anchor, within 1 px. With no anchor, the first paint, by definition, so it can't show a move: `Moved after the first draw` can, if the sample has a second draw. A Grid draw with its anchor's item (`draw_r5`) is at the anchor when that item's top is where the anchor's offset puts it, minus the offset from the viewport's top, within 1 pt: its top track names its tile row's leftmost tile once the hint has lapsed. A table with such samples says so under it |
| First paint at the anchor | Of a cell's samples with an anchor and a paint, how many had the two as the same draw, with `FLAG` on any that didn't. A median can hide one. Only where there's an anchor. In Grid by the anchor's item, as Positioned paint |
| First paint where it lands | The same with no anchor, from S18 on, by the `focus_index` on the trial's end line: the focus within the rows the first draw covers, or with no focus the first track at the top. One that isn't is flagged too, as it may be at the outgoing playlist's offset. So it doesn't ask if the view stays there. A label from before has no field, and no row |
| Moved after the first draw | How far the top track went between the first draw with the window visible and the trial's last, in rows, and in px at the same top, the most of a cell's samples, as a median would hide one. A switch has the whole trial. A cold column stops at the host's switch, and a sample with one draw before it has nothing to compare, so it's `n/a` and not a 0, and `(1 of 3)` says how many had more. That's nearly every cold sample so far, so this row doesn't show a cold start's second run ("Cold rows"). A move on a list with an anchor is flagged, past the 1 px Positioned paint allows. With no anchor it's the only row that can show a move. In Grid, with the anchor's item on the first draw and the last (`draw_r5`), it's how far that item went, in pt, and the whole tile rows of its height in that as rows, flagged as the anchor's item moving past 1 pt |
| Grouped paint | The first positioned one with groups, `top_idx < detected_upto` and no estimated group in view (`draw_estimated_in_view` on `draw_r3`, from S17, which a label from before it never has). Target under 100 ms |
| Visible art | The first grouped one, or later, after which every art rect in view shows its answer (an estimated group has no art rect), whatever put it there: memory, the store or a fetch, one draw or several (`draw_r4`). An answer is a cover or word that there's none, and not the placeholder for a key still on its way. Target under 300 ms. In a volume cut label it also takes a cover in view, or there's no number ("Volume cut"). A label with no `draw_r4` goes by a draw of the whole view with no placeholder, and a cut one by a read from the store for a key in view. The draw can be the first after `# trial_end`, as a label from before settled waited for the redraw can end between an answer and its draw |
| Last art answer | The trial's last `art_done`, image or not, for a key wanted in view when it came, so fetches and not store hits. It takes no draw of its own, so it means the same with and without a volume cut. After a not-found it comes after one more host call, asking whether the track exists. `(2 of 3)` here is how many samples asked for art. Against Visible art: "Volume cut" |
| Art requests, Art fetched | `art_req` and `art_mgr`: loads started for keys in view, and what they took on their workers: the cover file beside the track, the host's manager, the encode for the store, the decode and, after a not-found, `g_exists`. Before S28 (608fe26) `art_mgr` was the manager and the decode alone, with the cover file before it and `g_exists` after it, so the row doesn't compare across that commit, and the report says so |
| Overscan art requests, Overscan art fetched | `art_req_over` and `art_mgr_over`: the same, for loads started for keys within a screen of the view, on their own lines because a trial doesn't wait for them. Only where there were any |
| Art loads aborted | `art_abort`, from labels before a started load ran to its end (S28). Only where there were any |
| Full detection | `groups_complete` |
| Completion | What signalled `groups_complete` after the trial's first rebuild (`CompletionPath`): `sync merge`, a window corrected by the whole list; `sync full`, a window that was the whole list; `validate`, validation after a hit; `ungrouped`; `empty`; `async` in a label from before S18; and from S21 `clean`, a hit that went up as it was, with no list taken and nothing validated, as nothing had changed it since it was put at the metadb epoch now. A cold sample the host's switch cut is `n/a` |
| Cache entry | From S21, what the `cache` span found for the spec and count (`b` on `cache_e`): `clean`; `file`, read from its file this session, which is never clean; `marked`, an item event since it was put; `metadb moved`, put at another metadb epoch, so a change to any track since. A revisit that isn't clean says here why. Only where a label has the field |
| Anchor shift | How far the top row moved after the positioned paint, in rows and in px at the same row. In Grid, with the anchor's item on the positioned paint (`draw_r5`), how far that item went from there, the most in pt, and the whole tile rows of its height in that as rows |
| Anchor drift at a correction | D21's exit criterion, 0.00 on both fixtures: each correction, a window's, a validation's that changed the groups, a span's off main or, from FX4, a tag change's span read on main that changed them (`b` 4), marks `anchor_drift` as its last step, with `a` how far the anchor's track moved on screen in 1/100 px (positive downwards, from its captured offset to `ViewportProbe::offsetOf` after), `b` which correction (`CorrectionKind`) and `c` 1 if it waited for a held knob (S23). The cell is the largest by size among its samples, with its sign, and `FLAG` on anything but 0.00, which Flags lists by trial with its correction. A track with no row after is flagged too. Only where a label has the mark, so a hit with nothing to correct, and every label from before, has no row. The document end can clamp a correction (speed design 5), which no fixture's deep anchor reaches |
| Unaccounted | First paint, minus the main thread's measured spans before it, nesting counted once. Holds the host, other panels and queue hops. Measured from `load_view_b` when cold. It ends at the first paint, so a host's switch after that isn't in it, and with no paint before the switch there is no number. `frame_cb` and the `win_` spans don't count as measured, so the row compares with every label from before them. What's inside it, when cold: the next section |
| Host switched away, First rebuild elsewhere | Of a column's cold samples, how many of each |
| Host's switch away | `host_switch_ms`, from `load_view_b` |
| Handle copy | `sync_handles`, `async_handles`, `val_handles`, and `dur_handles` in a label from before S16. A `clean` completion reads 0: there's no copy on that path, so 0 is what it cost, not a number that's missing |
| Cache read | The `cache` span: on a hit, the file read and decode, the handle copy, the fingerprint and the apply, and on a clean one the apply alone. Split below it, and a span that returned early ends at `cache_e`. Only on opening a playlist, so a same-playlist refresh has none |
| Sync detection | `sync_build`. From S18 on a window around where the list lands. Before it, in a label's own report, the prefix: up to 5,000 tracks from the top, and none for a list with no anchor |
| Sync detection: tracks read, queries | The `query_called` marks on main inside `sync_build`: how many tracks that read, and in how many goes. One go unless a group ran past the 64-track margin (`detectWindow`). Only where a label has those marks, so a prefix from S16's lows on shows its 5,000 and 1 |
| Restore before the first draw | `open_restore`: a hit or an ungrouped list going to where it lands inline, and before S18 a center once the groups were in. No trial sets a center, so in a label this is an anchor or from S18 on the focus, and a center's paths have no number. A miss's is `sync_restore`. On a switch it holds the art plan too |
| Durations | `dur_walk`. Up to S16 the walk over `get_length` on main. Since then the setting of what the layout has, as the walk's in detection and off main |
| Background detection | `cont_build`, `val_build`, and `async_build` in a label from before S18, where a list with no anchor had a path of its own. On a miss it's the whole list from S16 on, where it used to start at the prefix's end, and on every path it holds the lengths. A `clean` completion reads 0, as nothing is detected or validated |
| Cache | Hit and miss counts against the row's label, with `FLAG` on any mismatch. The label `any` is for what can go either way, and is never flagged |
| Art store, in view | What the lane found for each key in view, against `expect_art` ("Art store"). Only where there were any |
| Art store, read and decode, summed | `art_store`, the same reads with overscan's |
| Perturbed | `h_metadb`, `h_modified`, `h_added`, `h_removed`, `h_reordered`, `b_edits` (W4: a bound panel's playlist's flush, none in classic), `orphan_sweep`, `v1_cache_sweep` (Z8: right after it, 1.6.x's group cache rows deleted in one config transaction; a = keys listed, -1 for a failed list, b = erased, c = us) or a second rebuild in the window, which for a cold trial ends at the host's switch. Only from `switch_req` (or `load_view_b`) on since FX4, as a switch during a build writes `trial_begin` before it waits for the builder's chunk; in every other trial nothing comes between the two. From S19 an item or metadb mark is once a flush, with the events it took in `a` (`h_metadb`: tracks in `a`, notes in `b`), where it was once an event in each panel, and a burst, a tag edit's two events among them, is one rebuild: the flag says the same, its counts are smaller. From S20 a flush on the list on screen is a `delta` span and no rebuild, unless it has to open the list again, so a perturbed trial's "rebuilds" can read 1 where it read 2: the item mark still flags it |

What's on screen (`draw_r4`, with `ArtRectShown`'s table tests) is worked out in the probe, draw by draw, as no single draw need
show it: a cover's arrival redraws only the art column, and a scroll only the strip it brings in. For each group a draw looks up, it
goes by the rects `-getRectsBeingDrawn:` says it painted. The placeholder takes that part of the art rect away, and an answer adds it,
if it goes all the way across what's in view of the rect. Then it counts the art rects in view, those with all of that showing an
answer, and those with a cover. A group with rows in view and its art rect out of it doesn't count, though its lookup is still in
`draw_r3`'s placeholders. A reload of the layout starts over.

A label whose launches all had no volume bookmarks says `, volume cut` in its title. Any cut launch
adds a line saying how many and what that means, and one with a fetch's time per request. A
label that mixes the two is flagged, since its medians mean nothing.

The mount census (K19, under "The sandbox") adds `Mount census: the music share's smbfs mounts were the same after as before
in N of M launches; a new one after K, unknown for U.`, from each launch's `mounts=` in `measure.done`, and Flags lists each
launch with a new one as `mounts=new:<point>`. A label from before has no `mounts=`, and no line.

**The screen (X1).** A draw waits for its screen's next refresh, up to 16.7 ms at 60 fps and 8.3 at 120, so a first paint
depends on the screen as well as the code: cold-app first paint read 15-20 ms higher in an afternoon gate than in the morning's,
an old build with it, because a 6K screen had become the main one and the sandbox window opened there (D121). Each launch's
`# screen` lines say where it was ("Output"), and the report goes by the one at the first draw:

- The header's load average line has the refresh rate beside it, `Refresh rate: 120 fps in 54 launches.`, each rate with
  its count, and under it `Screens, at each launch's first draw:` each screen with how many launches: its name, size in
  points, backing scale, top refresh rate (`maximumFramesPerSecond`) and built-in or external.
- A label whose launches were at more than one refresh rate is flagged, as a 60 fps screen adds up to a frame to every first
  paint, and so is one on more than one screen at one rate. The timing tables then have a `Screen` row, each cell's samples by
  screen, and so does the miss table, as a column. A label with some launches that recorded no screen is flagged too, as whether
  it mixed them isn't known.
- A label from before X1 goes by `# first_draw`'s screen (N3 on), which has no name. One from before N3, such as phase 1's
  3d647e3 build that the baseline report came from, has neither: `Screens: not recorded`, `Refresh rate: not recorded.`, no flag
  and no row. The driver doesn't look for the lines, so an old build runs with it as it did.
- A launch with no first draw goes by the start line, the menu bar's screen, and says so.

The 100 ms targets are judged with the window on the built-in screen, at 120 fps, as the baseline was.

A label that shows `query_returned` adds a line saying what these rows hold since S16, for setting it against one from before. `--shadow`,
`--inflight`, `--estimated` and `--knob` have their own tables, under those headings, and none of the timing ones.

Every trial counts in the medians, whatever its flags say, except a cold one whose first rebuild was
on another playlist, which says nothing about its target. The Flags section lists each one by row,
sample and trial, so a person can throw a number out or rerun it. `Tests/probe_report_check.py` runs
the script on `Tests/probe_report_fixtures/`, as part of `run_tests.sh`. To change what the report
says: change the script and the checks, look at the difference, then copy the new output over
`expected-report.md`.

### The gap before the first draw

Why (N3, D62): about 100 ms pass between `load_view_b` and the first draw, whatever the playlist's size, the launch
kind or the load, and about 8-16 ms of that is ours. It looks like window creation by the host, AppKit and other panels,
but about 56 ms of it had no mark. It also rose about 25 ms when the window moved to an external screen.

What's marked, on every armed launch, from the constructor to the first draw with the window visible. It's all
in the ring, with no file work:

- `rl`: two observers on the main runloop, in its common modes. The first runs before anything else at every activity,
  the last after everything else at BeforeWaiting and Exit. A run through its order: `rl 32 0`, the observers that commit
  and display, `rl 32 1`, asleep, `rl 64 0`.
- `win_order`, `win_layout`, `win_display`: `makeKeyAndOrderFront:`, `orderWindow:relativeTo:`, `setFrame:display:`,
  `layoutIfNeeded`, `display` and `displayIfNeeded` on `NSWindow`, wrapped, the outermost of each span only. All six were
  `NSWindow`'s own on Darwin 27. `# gap_watch` says how many it found and how long installing took, and the report flags one
  that didn't install whole.
- `frame_cb`, around the view's one frame callback, its watch on the clip, for the whole launch. It can nest. Until B1a
  it was around the controller's two, the scroll view's and the clip's, so a resize gave two spans where it now gives one.
- `win_note`, for occlusion, screen and backing changes, for the whole launch.

At that first draw the observers go away and each wrapper is down to one relaxed load, so a later trial has none of
it. A launch that never draws stops the observers at 16,384 marks, so they can't fill the ring. After that draw's `draw_r4`,
still inside it, the probe takes the addresses of the stack, the runloop mode and the screen. The next flush
turns them into `# first_draw`: the screen's size in points, its scale, its highest frame rate, whether it's built in,
the mode, what taking them cost, and the stack, innermost first, by the image's file name and the symbol.

What the marks cost, in a standalone check around these sections of `OpenPathProbe.mm`, on arm64: 13-22 ns a wrapped call
while watching and about 10 ns after; about 170-190 ns a runloop pass with its five marks and their callouts; 210-290 us to
install; about 8 us to take the note with a 7-frame stack. At a mark's 10.7 ns the report's own line says the same for each
label, minus the callouts. Set against 100 ms, that's nothing to see in a row.

The report's table, "loadView to first draw", has one part per thing above, per screen, for the cold columns. Each instant counts
in the first part that covers it, in this order, so a trial's parts add up to its First paint:

| Part | What |
|---|---|
| Our loadView | `load_view` |
| Our draws | `draw` |
| Our frame callbacks | `frame_cb` |
| Our other spans | Any other span on the main thread |
| Window display calls | `win_display` outside the above |
| Window layout calls | `win_layout` outside the above |
| Window order calls | `win_order` outside the above |
| Rest of the display pass | The runloop's observers, from the first BeforeWaiting or Exit to the last, outside the above |
| Main thread asleep | The last observer's BeforeWaiting to the next AfterWaiting |
| No mark | The rest: sources, timers and whatever the host does in them |

Below them, Runloop passes (AfterWaitings in the window), the longest stretch between runloop marks, awake, the most that
one callout can have taken, and how many `win_note`s came in the window. A label whose first draws were on more than one screen is
flagged, as its other tables mix them. A pass count of 0 with most of it under No mark can mean the host ran its own runloop mode,
outside the common ones: `mode=` in `# first_draw` says.

**A launch sampled from `loadView`** is for what the marks can't say, which is whose code it is. It's off unless the plan
has `"sample_load_view": true`, which `measure_open_path.sh --sample-load-view` writes for its samples and not its first
visiting launch. Give it its own label:

```bash
./Scripts/measure_open_path.sh --matrix hit --label n3-sample --rows 10k-deep --sample-load-view
```

As `load_view_b` is marked, the first time, the probe spawns `sample <own pid> 2 1 -mayDie -file <out folder>/sample-load-view.txt`.
Never `-wait` and never by name, because that's a way to the daily instance. `sample` stops the process every millisecond, so the
launch is perturbed, and the report leaves it out of every number and flags it, by the plan's key or a `# sample` line. It
inherits nothing but stdin and stdout to `/dev/null` and stderr to a pipe. `loadView` then waits on that pipe, up to 5 s, for the
`Sampling process` line, and sleeps three times what that took, 300 ms to 1 s. On a scratch process with AppKit, the line took 40-80 ms,
over 1.5 s the first time, and the first stack came 50-150 ms after it, so with no wait a sample started here misses the gap it's for.
On the real host it hasn't run yet. What shows it started in time: `usleep` under `loadView` in the file. At the plan's end the
launch waits for it, up to 30 s, so it's not on top of the next launch.

`# sample` comes twice: `status=started|failed pid= error= attached= attach_ms= file=` at the first flush after it, and
`status=back|timeout exit= file_bytes= waited_ms=` at the plan's end. The report flags a sample that didn't start, didn't say it
had started, was still running, exited with anything but 0 or left no file.

**What could change timings beyond the marks.** Nothing has been measured in the host yet. `reset --component` and `--reuse-run` with a build
from before these marks is the comparison, same screen and same minute:

- Swizzling flushes the method cache, in the constructor, so the next messages miss once. `Launch to loadView` also holds the install.
- AppKit could take another path if it compares a method's implementation with one it kept earlier. `objc_getClass`, not `[NSWindow class]`,
  so `+initialize` hasn't run and nothing kept is older than the swizzle. Its private code doesn't have to go through these six at all,
  which only means an empty row.
- The first draw takes a few us longer to return, so a second draw's numbers hold that. First paint ends before it.
- The first flush after that draw looks up about 100 symbols. A flush is between trials, before the 500 ms pause.
- The observers are removed inside a draw, which takes the runloop's lock for a moment.
- The notifications' observers: AppKit may do something extra with someone listening, for occlusion most of all. It's read at every
  draw anyway.
- More ring entries in a launch, up to 16,384, which is far from the 65,536 that would flag it.
- From X1, the plan's start reads `NSScreen.screens` at `on_init`, before `loadView`, so `Launch to loadView` holds it, and the first
  draw keeps its window's occlusion, which it read anyway. The screens' names and numbers are read at the first flush.

### What the first launches were to show

Written before the first launches. The baseline has run since: the anchors, the GUIDs and
`promote-fixtures` held, every trial settled, and the host's switch got ahead of the panel in 12 of
67 launches, which were rerun. Each with what happens if it's wrong on another setup:

- The `core.activePlaylistIndex` edit reaching the host when the host's switch doesn't get ahead of
  it: `first_rebuild_ok=0` with no switch before it stops the run. The design's fallback, a launch
  that switches and quits before the measured one, isn't built, because it would warm the OS cache
  and take OS-cold rows with it.
- How often the host's switch gets ahead of the panel. Each time costs a launch, and an app-cold
  phase where it always does would stop at the limit on its first sample.
- The `configStrings` anchors: `anchor_ok=0` stops the run. A different table shape fails at
  `prepare-run`, before the launch.
- The GUIDs in `index.txt` being what `find_playlist_by_guid` takes: `resolved_by=` in the logs says
  which way each resolved, and `index` is the fallback.
- A host-written `index.txt` holding exactly the old lines plus the fixtures: `promote-fixtures`
  refuses otherwise.
- Settling at all with this art path: a 60 s `timeout` on every trial would mean something other than
  art pending keeps drawing or keeps the signal open.

## Flick

Whether art keeps up with a moving list: `--flick` adds a trial to the app-cold launches of the fixture
rows, after the last revisit, so it starts on the target at its anchor.

```json
{"kind": "flick", "label": "10k", "anchor": "deep", "visit": "flick", "expect": "any",
 "steps": 40, "step_ms": 16, "step_points": 400}
```

The last three are optional, and those are their defaults: 40 steps of 400 pt, one per 16 ms. It scrolls
through `-probeScrollBy:`, with no rebuild, between `flick_b` and `flick_e`. Settled (`isFlickSettled`,
with table tests) is when no key in view is waiting for art or for the draw of its answer and the panel has stayed
undrawn for 300 ms, with the same 60 s timeout. It stays out of the timing tables, as it isn't one of their columns. The
report's `## Flick` table has, per target, how long the scrolling took, the time from the last step to
all art on screen, by Visible art's rule, the longest draw, how many draws the trial made, how many loads started in view and for
overscan, and what marking the art column outside the view took (`art_mark`), median / highest in us over all the marks. Aborted is 0 since a started load runs to its end (S28), and has a number only on older labels.

Under the table, for launches pinned to Rows (K3, unified-search S44), a line per target and number of columns drawn: the
longest draw of all their flicks, and whether it stayed under 8.3 ms, a frame at 120 Hz. One that didn't says the number goes
to the user. The number drawn is `trial_end`'s `rows_columns=`; where the panel was too narrow for the plan's set, the line
says it tells nothing of that set.

A scroll draws only the strip it brings in, so no draw need cover the view, and the last step's draw comes
before `flick_e`. So 0.0 in Last step to all art is a final screen already done by then, as when it's all in
memory. A label with no `draw_r4` can't say that from its draws. There it's 0.0, or its last clean strip, when the trial settled with
no key waiting, no `art_done` came after the last step and no strip after it had a placeholder: a
placeholder on the final screen in such a build means a key in view, and its answer an `art_done` and a full
draw, and neither came.

The first draw after the last step decides what that 0.0 is worth (`last_step_to_art`). At the same place and showing all its art,
the 0.0 stands. At the same place and showing less, it's taken back: the number is the first draw that shows all of it, or there's
none and a flag. At another place, it's the last step's own strip, so the number is likewise the first draw that shows all of it.

With `draw_r4`, a draw past the trial's end counts only where the trial's own draws leave it open, as that's the label from before
settled waited for the redraw, and by then it can be of anything. With no `draw_r4` nothing holds it back that way: a draw of the whole
view with no placeholder past the end counts ahead of the rule above, so such a label can read 89 s where its own strips were clean.

With the volume cut the rule's other half holds: the final screen needs a cover in view,
or there's no number and no flag. With no `draw_r4` that's a read from the store for a key in view, anywhere in the trial, as
such a label can't say where it was.

A load that has started holds one of the eight load slots until it's back (four before G2), and once its key has left the view it
counts as background, toward the four past which overscan waits; all eight can be such loads. That cost shows up here as a longer
wait after the last step, for covers the store hasn't got. Scrolling through
`-probeScrollBy:` isn't the same as a trackpad: no momentum, and it doesn't hold the run loop in
event tracking mode. Art landing while the knob is held needs a hand check. A flick moves one way, so it brings in rows not yet
drawn, and a return jumps there and back. So no trial scrolls by ticks over rows already drawn, and the strip of the column such a
tick draws has only a standalone's number (`DEVLOG.md`, AF6): a hand check too.

## Art after a return

Whether a list that comes back to rows it left shows their covers. A layer keeps what it drew, so a scroll away and back can bring no
draw at all, and a plan is only made in a draw. `--return` adds a trial to the app-cold launches of the fixture rows, after the last
revisit, so it starts on the target at its anchor.

```bash
M=./Scripts/measure_open_path.sh
$M --matrix hit --label ret --rows 10k-deep,50k-deep --no-art-store --return
```

```json
{"kind": "return", "label": "10k", "anchor": "deep", "visit": "return", "expect": "any", "hold_ms": 30}
```

- **R** is 6 screens down the list from where it starts, or up if that doesn't fit (`returnPlaces`, with a table). A plan reaches a
  screen each way, so nothing near the anchor has asked for R's covers.
- **What the label has to do.** R's covers have to be in neither memory nor the store. Memory takes care of itself, as a launch has only
  been at the anchors by then. The store takes `--no-art-store`, which empties it before every sample, a rerun on the same copy too, so
  the driver refuses `--return` without it. The fixtures share tracks with each other and with the first visiting launch, so a fixed R on a primed copy
  couldn't be trusted to be new. `--flick` and `--no-volume` are refused with it as well.
- **Slower than leaving.** It adds `delay_ms=1000` to `--art-fault` unless that has a delay already, on every fetch of the samples, so the
  launch's first sights take longer too.
- **A wait first.** Overscan from the visits before it would hold load slots, up to four of the eight (all four under `--art-slots 4,4`,
  as before G2), so fewer of R's covers would start (none at 4,4), and the rest would be withdrawn and not land. So the driver puts a
  flick that goes nowhere before it: `"visit": "settle"`, one step of 0 pt lasting 15 s, room for 60 keys at that delay, as overscan
  goes 4 at a time either way. The report reads nothing from it. It's in the plan and not the probe, so a build
  from before the fix runs the same plan. No archive from before fab0367 can finish a return trial, as its waits read dead memory, so the
  red run is the trial's commit plus that fix: 7df7117 and fab0367, built in a temporary worktree as e625c4c, flagged in every sample (D87).
- **So what gets withdrawn.** With the slots free R's keys in view start first, up to 8 (`kArtLoadSlots.total`; 4 under
  `--art-slots 4,4`, as before G2), and the slots left take R's overscan while fewer than 4 loads are background. The flick samples
  at these rows have at most 5 in view per place, so at `{8, 4}` all 5 start and up to 3 of R's overscan keys with them during the
  hold, and those land while the list is away (BC-F). What's withdrawn is the rest of R's overscan, and a cover in view only past the
  8th, so expect none of those (at 4,4: 4 of the 5 start and no overscan, so 0 or 1). That's why the report reads what's asked for
  again from the plan after the return, which overscan shows in any case.
- **The steps.** `ret_b`, `-probeScrollBy:` to R, and one draw lands, with R's placeholders. It holds for `hold_ms`, 30 by default,
  which gives the store's reads time to come back and up to 8 loads time to start (4 at 4,4), and none of them time to answer.
  `ret_left`, and to S, 4 screens further on, so that S's plan can't want R's covers. It waits until S has drawn and all that's out has
  come back and been drawn, overscan's too (`isReturnAwayDone`), which takes in what R started. `ret_back`, and exactly back to R. It
  settles when no key in view is waiting, no answer is waiting for its draw, nothing has drawn for 300 ms and the scroll is at least 1 s
  old (`isReturnSettled`), as no draw may ever come. Each of the three waits has the 60 s timeout. `ret_e`.
- **What it reads at the end.** There may be no draw to read, so it goes by what the draws so far have painted (`ArtRectShown`, as
  `draw_r4`), against what memory has for each cover (`returnRectVerdict`, with a table). Last painted with a cover is fine. A cover with
  no art is exempt, as a placeholder and "no art" look the same, as in Visible art. A cover in memory with something else on the layer
  is `stale`. No answer at all, so nothing has asked, is `unanswered`. Those two are the flag, and so is no `art_plan_e` after `ret_back`, as then nothing withdrawn was asked for again.
- **A picture.** The trial then writes `return-<index>.png` next to the plan: the real window, through
  `CGWindowListCreateImage` found by `dlsym`, list option 8 (`kCGWindowListOptionIncludingWindow`), image option 1
  (`kCGWindowImageBoundsIgnoreFraming`). It needs no permission for the process's own window, and it shows what's on the layer, which
  `cacheDisplayInRect:` can't, as it draws again. It shows the library, so it stays in that folder. `# return_png` says how it went.

The report's `## Art after a return` table has, per target: draws after the return and how many of those were of the whole view, art
rects in view, last painted with a cover, no art, the two placeholder counts, how many of R's covers landed while away and how many
were withdrawn (no answer at the turn), what the first plan after the return asked for, in view and overscan, the time from the return
to all art by Visible art's rule, the longest draw, and `FLAG` or `all shown`. A line under it says in how many samples no cover in view
was withdrawn: a green there rests on overscan for the asking, and as R is fixed per row, a rerun reads the same. It flags R not being new, in memory or the store, a rebuild or a change in the window, as it redraws the whole
view and would pass for a return's draw, a turn with loads still out, not landing on R exactly, and a plan after the return with nothing to
ask for, which says nothing about what was withdrawn. The orphan sweep, 30 s after the
first rebuild and often in this window, isn't flagged, nor from Z8 the 1.6.x group cache sweep right after it
(`v1_cache_sweep`): they mark no view, and no row here is timed against a target.

Once per launch, at the first scroll after a draw, the probe keeps `preparedContentRect` and the visible rect and writes them as
`# prepared_content` at the next flush, and the report has one line on it. If AppKit paints past the view, a mark there is used up by that
paint, which is why an answer marks again.

Scrolling through `-probeScrollBy:` isn't the same as a trackpad: no momentum, and it doesn't hold the run loop in event tracking mode.

## Shadow check

Whether detection's reads through `metadb_v2` (S16) give what `format_title` gives. S18 goes on only with tracks compared above 0 and 0
mismatches on the panel's patterns, and otherwise with the plain loop: `kBatchedMetadbReads` in `GroupDetectionService.mm`, one switch, which
makes every read a loop and changes nothing else. The loop marks as the read it stands in for, so the in-flight trial should run the same on it, its
first answer being its first track's. That's untested: the switch has been on in every build so far, so no launch has read that way.

```bash
M=./Scripts/measure_open_path.sh
$M --shadow --label s16-shadow --dry-run
$M --shadow --label s16-shadow
```

One launch on a fresh run copy, with a `quiet` first for the host's own switch, then:

```json
{"kind": "shadow", "label": "50k", "anchor": "shadow", "visit": "shadow", "expect": "any", "name": "probe 50k"}
```

- **What it runs over.** Each target in turn is made active and left to settle: `50k`, `10k`, `p4`, `p2`, `cached`. Then every track of it, with no
  cap, as the fixtures hold what's in `p1` to `p4` and the fill. The design's 2,000 tracks would have left most of the library unread.
- **What has no info.** 16 more handles, at paths that aren't anywhere, because a real list may have none. Only the handle is made, it's in no
  playlist, and nothing opens the path. `no_info` counts both these and any real track whose record has no info, so 0 there is a flag.
- **What it compares.** `runDetectionShadow`, in `GroupDetectionService.mm`: per chunk of 2,048, as detection reads, one source with
  `queryMultiParallel` and `formatTitle_v2`, one with `queryMulti` and one with a loop over `format_title` and `get_length`. These are detection's own
  `SdkTrackSource`, so it's the code that runs that's checked and the fallback is what it's compared with. Strings and lengths are compared with `==`.
- **Which patterns.** `panel` is the panel's own header and subgroup, and its group pattern when one is in effect (P9-5: `key=` counts its
  text's mismatches, 0 without one). `wide` is one pattern with every kind of field, as a user can change the panel's:
  tags, technical info, file stats, the path, and a function. A mismatch only there doesn't change the verdict on the panel's patterns, and is flagged.
- **Off main, in the gate.** It runs in a `GateHeld`, on a worker of its own, in no trial's timed window. Timing trials don't pay for it: it's its own kind.
- **What it writes.** `# shadow` lines, counts and the first 5 mismatches by index, so nothing from the library reaches the file. A failed run writes
  `# trial_error`, which stops the driver. A `DEBUG` build compiles `runDetectionShadow` too, with nothing to call it, as only this trial kind does.

It can run in the sandbox: a run copy has `metadb.sqlite`, which is all the reads go to, and the trial asks for nothing past what `format_title` did
on the same second process. Not run in the app yet.

## In-flight shutdown

Whether a quit gets through with a worker inside `queryMultiParallel`, the part S16 adds to the crash at quit (D49). It replaces speed section 11's
"installed and watched". S18 waits on a pass.

```bash
M=./Scripts/measure_open_path.sh
$M --inflight --label s16-inflight --dry-run
$M --inflight --label s16-inflight
```

A plan's `then: quit` only comes after settled, by when detection has finished. So this trial doesn't wait for settled:

1. A fresh run copy, with the `10k` fixture opening and no anchor on either fixture, so `50k` has no layout file. Its window is read on main first, as for any list that has none, and the whole list on the worker, which is the read this quits in.
2. A `quiet`, for the host's own switch. Then the trial waits for art loads and rechecks to come back, so that a crash can only be detection's.
3. It opens `50k`. A `queryMultiParallel` marks `query_called` on its way in. Its first answer, on one of the host's threads, marks `query_entered` and sends main a hop.
4. The first hop to find its query still out marks `quit_requested`, writes `# trial_end` and `# plan_done`, flushes, and calls `[NSApp terminate:nil]`. So what's in the file then isn't what's lost in a crash. A chunk's read is a few ms, and main is busy with the open as the first ones go by, which is why every query gets a hop and not only the first. If none has found its query out by the trial's 60 s, as main was busy for all of the read, the timeout does the same in the last hop's query, which is back. No hop at all by then is `# trial_error reason=no_query_in_flight`, which stops the driver, as a list that opens with no query isn't something a retry changes.
5. `on_quit` marks `gate_closed`. The worker sees the flag at its next chunk, stops and leaves its place.
6. `quit-check`: the process reached its `on_quit`, its wait has an end, and 5 s after it's gone no crash report has its pid. Only that report can show a crash inside `exit()`, and `wait` can't judge this launch as it goes by `# plan_done`.

**Overlap** is that query not having come back when the quit was asked for: no `query_returned` with its number before `quit_requested`. So a chunk that came back before it doesn't count, nor does a query from before the trial. What's left to lose it is the moment between that look and the mark, and a try where no hop found its query out. With no overlap, the driver tries again on a fresh copy, up to 3 tries in all, each as `r1`, `r2`, `r3`. All 3 without one is a failure, exit 2. A crash, a hang or a failed `quit-check` is one under the two-attempt rule: one retry of that try, then exit 2.

**Pass** is an overlap and a clean exit with no crash report on one try. The report's table says for each try how long it took from the request to the gate, how many queries came back on the way, whether the worker was in a query at the gate, by `query_called` against `query_returned`, as a query's first answer comes some way into it, and what the wait at quit took. A folder from before `query_called` goes by `query_entered`, and misses that part. A pass with the worker out of its query by the gate says so, as that part wasn't shown. The plan's pass doesn't ask for it, and a detection that's done before the gate closes can't show it.

## Estimated groups, held

What the view does with an estimated group, which is only up until the correction lands: about a second on a first read of 50k, so
no hand gets a steady look. It stands in for the hand checks of S17 and S18 that only need a window up. Not a timing trial.

```bash
M=./Scripts/measure_open_path.sh
$M --estimated --label af13-est --dry-run
$M --estimated --label af13-est
```

Two launches, each on a fresh run copy with the `10k` fixture opening and both at their deep anchors, so `50k` has no layout file and
lands at 40,000 with estimated groups each side. A `quiet` first, for the host's own switch.

**The hold.** `DetectionHold` in `OpenPathProbeCore.h`, with tests on real threads, called from `-detectAsync:` under
`#if SIMPLAYLIST_PROBE`, so normal builds have none. Armed, a worker waits there before its first query, polling every 2 ms, marks
`worker_held`, and goes on when the trial lets go. It goes on when its `cancelled` says so as well, which reads the shutdown gate's flag, so
a held worker lets a quit go, and marks `worker_released` with `a` = 0. The window on main isn't held: only the correction.

**The first launch** (`r1`), trial `estimated`, with `styles` from the plan, 0 to 3, and glass off:

1. Opens `50k` with the hold armed, and waits for the worker at the hold and the draw settled (`isEstimatedStepSettled`: a draw since the
   step that has stood for 150 ms, no art to come in view, a provider's answers in, or 15 s, which it counts and goes on from). Two clicks on a
   real group, the control.
2. In each style through the config overlay, as a shot does, with K and the hold as they are, it goes to two places. **Above:** the last estimated
   group before the window, 10 pt from the top of the view. **Below:** the first after it, half way down. Each gets a look, a shot and the clicks.
3. **The look** is a draw of what's in view through `cacheDisplayInRect:`, with no layer in between, and each row's pixels inside it, less 1 pt
   top and bottom. An estimated header or padding row is blank if it's all one colour. So is that group's part of the art column. A real header and
   real art column have to not be, or the look can't see anything. So style 3's text is covered by the art column, and the "no text, time, badge, line" by
   the band: nothing but the background can be one colour across it. `noteArtRect` counts art look-ups by group as well.
4. **The shot** is the real window with `CGWindowListCreateImage`, as a return trial's: `estimated-<trial>-style<n>-above.png` and `-below.png`, then
   `estimated-<trial>-before.png` and `-after.png` around the release, in the launch's folder, as they show the library.
5. **The clicks** are real `NSEvent`s through the view's own `mouseDown:` and `mouseUp:`, and not through the window, which would bring it to the
   front of whatever you're doing. Plain, cmd and shift, on the band, in the art column on the band and on padding, and on a track in the art column and past
   it. A shift first gets an anchor from a plain click on the group's first track. Between each, the selection clears, and it's read after a hop, which has
   been through the host and back. Each is a `# estimated_click`, with what it selected, whether all of the group is in that, what it should have been,
   whether the view moved, and `host_same`: 1 if the host's selection mask on the active playlist is the view's `selectedIndices`, index for index,
   read then (BT1). So a push that went missing, or into another playlist, shows.
6. Back at the first style and where it landed, with nothing selected: `before`. It selects three tracks and presses on the second, and with the mouse
   down it lets the worker go. When `groups_complete` has come and the draw has settled the mouse comes up, as the one click here that straddles a
   correction. Then what the anchor track did, and how far each track of the window moved on screen, `after`, and the end line. Its
   `# estimated_straddle` has `host_same` too, read a hop after the release.

**The provider.** `probe_sandbox.sh launch --decorator` sets `SPL_PROBE_DECORATOR=1`, and the probe's constructor then registers its own
`jl_row_decorator_provider`, a local static as `DebugDummyDecorator.cpp` has it, so every launch but these and `--decorated`'s ("Decorated rows") has none. It tints and marks every track and badges every group
it's asked about, so anything asked of it shows. `noteGroupBadgeAsked` in `playlistView:groupDecorationForGroup:` and `noteGroupPrepared` just inside the guard
in `prepareDecorationsForRowRange:` (and for each group in `prepareDecorationsForGroupRange:`, which Grid and List's header style 3 call) count by group. With the gutter it adds, these launches' columns start 16 pt further on, which is why they aren't timed or compared.

**The second launch** (`r2`), with `quit_held`: opens the same way, and with the worker at the hold it quits, `quit-check` judges the quit, and the gate has to end the
hold with no task left and no crash report.

**The report** has "Estimated groups, held": pass or fail per check, in the words of the hand checks it stands for, with what each rests on, and a row per kind of click and
modifier, with in how many the host's selection was the view's. Anything failing is under Flags too, and the driver exits 2. `probe_report.py --estimated-verdict <folder>` is the same for one launch.

| Check | Goes by |
|---|---|
| Estimated rows were in view above and below the window | Each place's group within the rows drawn, and `probeEstimatedGroupInView` |
| An estimated header draws as a blank band with no text, time, badge, line or art | Every band and padding row one colour, with a real header not, in the same render |
| No cover, placeholder or style 3 text in an estimated group | Every art column one colour, some in style 3, no art look-up for an estimated group, a real art column not |
| A click, cmd-click or shift-click on a band or an estimated group's art column selects no group | Each selected nothing and moved nothing |
| A track row in an estimated group selects that track, in its art column too | That track, or with shift from the anchor to it, and moved nothing |
| A click on a real group's band or art column does select it | The control |
| The host's selection is the view's after every click | `host_same=1` on every `# estimated_click` and on the `# estimated_straddle`. A label from before BT1 has none, and fails it as "not recorded" |
| With a decorator provider: no group badge on an estimated header, and no prepareGroup for one | 0 and 0, with a real header's badge there and `prepareGroup` having run for real groups |
| Track decorations on its rows still show | Each track row of an estimated group has its decoration, and drew something |
| The window stayed up: no query off main and no correction until the hold let go | No `query_called` with `b` = 1 or `groups_complete` from `worker_held` to `worker_released`, which has `a` = 1, and one rebuild |
| The anchor track held across the correction: shift 0 rows, 0 px | The top track and its offset either side, and where it landed |
| The window's rows didn't move | Each of the window's tracks, how far below the view's top, within 0.01 pt |
| A click across the correction acts on the track that was under the mouse | Only that track selected. If its row didn't change the line says that shows nothing |
| A quit with the worker held goes through: the hold ends at the gate | Its `worker_released` with `a` = 0 from `gate_closed` on, 0 tasks at the end of the wait, `quit=clean` |

**What this leaves to a hand:** a knob really dragged, and a correction during it, as this scrolls through the clip view and the mouse is only the view's own events.
`--knob` ("Knob held") tries the session's half of that: what's held back while the knob is held and taken at its release.
A drop across a correction, as this only has a press. A double-click whose second press is held while a correction lands: it plays the track pressed, not the one
under the mouse at the release (FX3). A press on a track in a multi-selection, held while the list changes and that track stays at its index (tracks added below it,
or a tag edit): the release selects it alone, where any change used to drop it; and held while a track above it is removed, so another takes its index: the release
does nothing (FX3). `-[NSWindow sendEvent:]`, hit testing, and a click on a window that isn't key aren't exercised. And what only the
daily profile or a real quit can show: a first visit with a deep focus, a cold start with a focus and no saved position, Focus Playing Now into a list with no file, a quit during detection, a grouping preset change on a large list.

## Knob held

What a correction does when it comes back while the scroller's knob is held (S23, `docs/GROUP_SUBGROUP_DETECTION.md`, "While the
knob is held"): it waits, nothing moves, and one commit lands when the live scroll ends, with the viewport captured then. Not a
timing trial.

```bash
M=./Scripts/measure_open_path.sh
$M --knob --label s23-knob --dry-run
$M --knob --label s23-knob
```

One launch on a fresh run copy, with the `10k` fixture opening and both at their deep anchors, so `50k` has no layout file and lands at
40,000 with estimated groups each side, as for `--estimated`. A `quiet` first, for the host's own switch. Trial `knob`:

1. Opens `50k` with `DetectionHold` armed, and waits for the worker at the hold and the draw settled (`isEstimatedStepSettled`, with no
   provider to wait for). `# knob_landed`: where it landed and which groups are real.
2. Holds the knob: `-probeSetKnobHeld:YES`, so the knob watcher's `-isKnobHeld` (`SimPlaylistKnobWatcher`) reads held, as it
   would between `NSScrollViewWillStartLiveScrollNotification` and its end with the left button down. `# knob_held`. Then lets the
   worker go.
3. Waits for the answer to be waiting (`-probeKnobWaiting`), or for a `groups_complete`, which is the failure this is for, up to 60 s.
   Stays held 500 ms more with a draw asked for, then `# knob_look when=held`: the top track and its offset, how many of the window's
   tracks moved on screen since the knob was held (0.01 pt), whether the window's groups are still the ones up, whether an answer
   waits, and `groups_complete` since the hold.
4. Lets go: `-probeSetKnobHeld:NO`, which calls what `NSScrollViewDidEndLiveScrollNotification` calls, so the session takes the answer
   before it returns. `# knob_released` is the moment before the call, and `# knob_look when=released` is right after it, in the same
   turn. Then a settled draw and `when=settled`.

**Why not a real drag.** An `NSScroller` drag is the scroller's own tracking loop on mouse events, which can't be made without bringing
the sandbox window to the front and taking the mouse from whatever you're doing, as the estimated trial's clicks go to the view and not
through the window for the same reason. So the knob test is told it's held, and the release goes through the same call. A real drag
into the undetected region with a correction landing during it stays on the hand-check list: whether AppKit's live scroll and the
button read as held, and the knob's feel at the release.

**The report** has "Knob held": pass or fail per check, with what each rests on. Anything failing is under Flags too, and the driver
exits 2. `probe_report.py --knob-verdict <folder>` is the same for one launch.

| Check | Goes by |
|---|---|
| The window was up with estimated groups around it when the knob was held | `# knob_landed`: real groups other than all of them, and a `# knob_held` |
| The correction came back while the knob was held, and waited | `worker_released` with `a` = 1 and `knob_wait` with `a` = 1 from `knob_held` to `knob_released`, and an answer waiting at the held look |
| Nothing committed while it was held | No `groups_complete` or `anchor_drift` in that time, 0 completions and the window's groups up at the held look |
| No row moved while it was held | 0 of the window's tracks moved, and the top track and offset as when it was held |
| One commit at the release, the answer that waited, with the viewport captured then | From `knob_released` to the end, one `groups_complete` and one `anchor_drift`, a window's (`b` = 1) that waited (`c` = 1); 1 completion and nothing waiting at the released look, in the release's turn, and still 1 once settled |
| Anchor drift at that commit is 0.00 | That `anchor_drift`'s `a` |
| The window's rows didn't move at the release | 0 moved and the same top track and offset at the released and settled looks |
| The whole list's groups are up after it | No estimated group in view and not the window's groups at the settled look |

## Background builder

N1's builder (`Integration/BackgroundLayoutBuilder.h`) writes the layout file of each playlist that has none, after launch, one at
a time. In an armed probe it's off unless the plan has `"background_builder"`, so no other trial or shot has it running, and a
cold, first visit or shot launch sees what it saw before N1. With it, it starts by its own rules: some seconds after the first
open, once that list is idle with its art in view, and in quiet. Three modes, each with its own label:

```bash
M=./Scripts/measure_open_path.sh
$M --background-builder --label n1-bld --dry-run
$M --background-builder --label n1-bld      # what it costs on the whole profile
$M --builder-switch --label n1-bsw          # an open while a build is running, against the same open with none
$M --builder-inflight --label n1-binf       # a quit inside one of its reads
```

**`--background-builder`**, two launches on one run copy with its layout files taken out (`prepare-run --no-layouts`), the art
store kept: `r1 os` on a fresh copy, so every read is a first read, then `r2 app` on the same copy, with the OS cache warm and the
files taken out again. The host's own active playlist opens, which the builder skips as the panels' own. A `quiet`, then a `builder`
trial, which waits for the pass to end, up to 15 min, and writes `# trial_end ... kind=builder status=done|timeout|off elapsed_ms=
built= skipped=`. The plan's end then waits for art loads and rechecks, as after a switch.

The report's `## Background builder` has a column per launch: when the pass began after `loadView` and how long it took, the
playlists in it, files written and their bytes (`bld_write`, from the store's queue), what was skipped and why (`bld_skip`), each
build's outcome (`bld_hop`), tracks read, reading summed over builds (from its first chunk to its last, pauses and the sleeps
between chunks in it), the builder thread's CPU (`bld_read`'s `c`), both per track, waits and paused time (`bld_yield`,
`bld_resume`), main-thread time (`bld_handles`, the list taken and the patterns compiled, and `bld_hop`), the largest build, and why
the pass ended (`bld_done`). Then a row per build, largest first, by playlist index: labels and counts only. A trial that didn't end
`done`, a pass that didn't end or ended early, a build the host threw in, a file that failed to write, a file over the decode cap
(read again at every launch) and one read and then refused for the budget are flags.

**`--builder-switch`**: a launch that warms the OS cache for both fixtures, as `--matrix miss`'s does, then three pairs on that
copy. Before each, with the process down: no layout files, the `cached` playlist active, both fixtures at their deep anchors. In
`build.r<n>` the plan turns the builder on with `{"first": "probe 10k"}`, which puts that fixture at the front of its pass, and the
switch has `"during_build": true`. Everything before `switch_req` that isn't the switch comes first, before the wait (FX4): the target
resolved, its saved anchor read, the load, the events so far written out and `trial_begin`, whose item count is the host's first touch
of the list (8 to 41 ms on a first switch in earlier runs), which would otherwise come between the chunk's start and the switch. Then
it waits, polling every 2 ms for up to 180 s, until a build with a chunk read begins its next: one poll sees it between chunks, in its
pacing sleep or a pause, and the next sees a chunk out, so the switch comes within a poll of that chunk's start and its query. It notes
`# builder_at_switch index= reading= chunks= chunk_out= tries=`, looks at the chunk once more, and if it has ended goes back to waiting
for the next, up to 20 tries, each with its own note (the report takes the last); then it opens the 50k fixture at 40,000, a miss,
with the anchor labelled `deep-build`. In
`nobuild.r<n>` there's no builder and the same switch at `deep`. A switch that finds no build to land in is `# trial_error
reason=no_build_in_flight` (or `builder_off`, `builder_done`), after its `trial_begin` since FX4, and so is one whose chunk ended
before `switch_req` 20 times; either stops the driver.

Each side has its own timing table. `## An open during a build` sets them side by side: first, positioned and grouped paint, Sync
detection and what it read, Unaccounted, Full detection; how many opens had a build reading at the switch, and a chunk of it out;
in how many one of the builder's reads (`query_called` with `b` = 2) was out while the window was read on main, `sync_build`; and in
how many the build paused after the switch (`bld_yield`). First paint with a build running 2 ms or more later in the median than
without is a FLAG, and so is an open with no build reading, or no chunk of it out, at the switch: it shows no open beside a chunk,
whose cost D115 asks to measure again. Whether one of the builder's reads was out during the window's read is counted, and since N1F
not flagged. That was N1's question, whether the host's metadb lets the two reads through at once, answered at 4ec0ce1 with
256-track chunks: the switch came 0.5 to 2.4 ms after the builder's query began and the window's read 1.5 to 5.0 ms after the
switch; that query, 4 to 11 ms alone on the warm copy, took 14 to 27 ms beside the open, overlapped 3 of 3, and everything on main
slowed while it was out: contention, not a lock held for the chunk (D114). A 64-track chunk is about a quarter of that query alone,
so it may be back before the window reads, and fewer than 3 of 3 is no failure: such an open began beside a chunk and shows what
that costs, not whether the two reads wait on each other. The switch's chunk could also end before `switch_req`, in the time the
switch took after the poll that saw it: at 4ec0ce1 the builder's query to `trial_begin` was 0.49, 2.11 and 2.36 ms in the three
opens, the poll's lag in it, the first version of this said "at most 0.49 ms", which was the shortest. Since FX4 that prework comes
before the wait and the chunk is looked at once more just before `switch_req`, so a chunk that ends in between sends the switch back
to wait for the next. So an open that switches has a chunk out at `switch_req` by construction, and 'A build reading at the
switch' and 'A chunk of it out at the switch' read 3 of 3 whenever every open switched: their FLAGs can't fire any more. What
can still fail is no switch at all, `no_build_in_flight` after `kBuilderSwitchTries` looks. Both sides are misses held to 100 ms as well. A
risk to the comparison: the 50k fixture holds the 10k fixture's tracks, so a chunk the builder read before the switch could be warm
for the window. The switch lands after the first chunk, 64 tracks (256 before N1F), and the window at 40,000 is in another source
playlist's part.

**`--builder-inflight`**: as `--inflight`, up to three tries, each on a fresh copy with no layout files, with `quit-check`. Nothing is
opened: the trial has `"reads": "builder"`, and the first hop from one of the builder's reads (`query_entered` with `b` = 2) whose
read is still out marks `quit_requested` with `b` = 2 and quits. The report's in-flight table is headed `, the background builder`,
and its column is `In a read at the gate`, by the build's own marks: `bld_read_b` before `gate_closed` and its `bld_read_e` after.
The builder holds its place in the gate from its first chunk to its end, the sleeps between chunks in it, and looks at the flag
only between chunks, so a quit waits for it with or without a query out (N1F; until then it went by its queries, and called a
quit in the sleep after a chunk not in one). From FX4 its pacing sleep and its pauses wake when the gate closes, so a quit in one
waits for nothing more, and one in a chunk for the rest of that chunk. A folder without those marks goes by the builder's queries only. Pass is an overlap
and a clean exit, as for detection.

**For the gate:** `--background-builder` ends `done` in both launches with the pass ended because every playlist was looked at, no
failed build or write, and main-thread time in milliseconds, not more. `--builder-switch` has 3 of 3 with a build reading and a
chunk of it out at the switch, no FLAG in `## An open during a build`, and both sides under 100 ms; how many had one of its reads
out during the window's read is read, not held to 3 of 3 (N1F). `--builder-inflight` passes on one of its tries. Run at 4ec0ce1
with 256-track chunks (D114), not yet with 64.

## List operations

What the panel's list operations do, step by step, as state with no time in it, so a label can be held against another field
for field (BT3, `code-reviews/2026-11-05-v2/p4-design.md`). Phase 4 moves every one of them, and none had been measured in the app:
the reference shots can't see a drop or an undo. Not a timing trial.

```bash
M=./Scripts/measure_open_path.sh
R=./Scripts/probe_report.py
$M --listops --label p4-base --dry-run
$M --listops --label p4-base
$M --listops --label p4-base-2
$R ~/Projects/Foobar2000-probe/out --label p4-base-2 --compare p4-base    # exit 0: the same, field for field
```

One launch, always on a fresh run copy (`--reuse-run` is refused: each step's state rests on base's lists, queue and undo
history), with the `10k` fixture made active. A `quiet` first, for the host's own switch. Trial `listops`:

- **Setup, in the run copy only.** Three scratch playlists from the 10k fixture's first tracks' handles: `spl listops A` (40
  tracks), `spl listops B` (the 20 after them) and `spl listops C` (A's tracks again, so identical tracks). They're found by GUID
  from then on, as tabs move. A is made active. A has been edited by the tabs step, so `tabs_same` fills C again from A as it is
  then, through the host as at setup (BT3f): when that step captures, C holds A's tracks at the indices it drags.
- **Each step** goes through what a hand reaches. Clicks are real NSEvents to the view's own `mouseDown:` and `mouseUp:`, on a
  track's row past the art column, as the estimated trial clicks, not through the window. Keys are NSEvents to `keyDown:`, and
  Cmd+Z and Cmd+Shift+Z go to `performKeyEquivalent:` after `makeFirstResponder:`, which its gate needs; the first responder before
  is put back at the end. A drag begins as `-mouseDragged:` begins one past its threshold, with no session (`-probeBeginDrag:`,
  BT2's `-buildDragStart:` and its install), and is dropped through the view's `draggingEntered:`, `draggingUpdated:`,
  `prepareForDragOperation:`, `performDragOperation:` and `concludeDragOperation:` with a hand-made `NSDraggingInfo`: the view as
  source, the target row's top edge in the window, and a pasteboard of its own holding the internal data, released after. Option
  is held or not for each drop by `-probeSetOptionHeld:`, as the keyboard can't be, and `-probeEndDrag` does what the session's
  end does but for the pasteboard. A host call stands for what isn't the panel's: a tab clicked (`set_active_playlist`), a tab
  moved (`reorder`), an edit from elsewhere (`playlist_insert_items`), a playlist removed.
- **Settled** after every step: a look on the main queue posted after the step has run, and again while it finds nothing out,
  until three in a row find no note of the item callbacks waiting for its flush (`changesPending`) and `probeEditWorkPending`
  NO (`ListopsSettle` in `OpenPathProbeCore.h`, with a table test). State, as D21 asks: the 5 ms poll only spaces the looks while
  something is out. A step that hasn't settled in 60 s is a trial error, and so is the Finder-open policy acting during the
  trial (a `finder_exit` of `finder_acted` or `finder_cleared`, BT1's marks). Either way it puts everything back and ends.
- **Cleanup**, on every way out: the playlist active before is made active again, the three are removed, the queue is cleared.
  No media file is opened or written, and the playback guard keeps playback off.

The steps, `# listops_step`'s `name`:

| # | Step | What |
|---|---|---|
| 0 | `setup` | A made active |
| 1-3 | `click`, `cmd_click`, `shift_click` | A click on track 2, Cmd+click on 5, Shift+click on 8 |
| 4 | `queue` | Q through `keyDown:` |
| 5 | `delete` | Delete through `keyDown:` |
| 6-8 | `undo`, `redo`, `undo_again` | Cmd+Z, Cmd+Shift+Z, Cmd+Z |
| 9-10 | `build_select`, `drag_build` | Tracks 1, 3, 4 and 10 selected (a click, then Cmd+clicks), and a drag begun and ended: the drag-build record |
| 11 | `move` | That selection dragged and dropped before track 20 of A as a Move: the reorder |
| 12-13 | `copy_select`, `option_copy` | Tracks 20-22, dropped before track 0 with Option: a copy in the same playlist |
| 14-16 | `edited_select`, `edited_capture`, `edited_move` | Tracks 5-7 dragged, B's first track put at the top of A by the host, then a Move before track 30: M5's copy fallback and its line |
| 17-19 | `cross_select`, `cross_capture`, `cross_move` | Tracks 10-12 dragged, B made active, dropped before B's track 5 as a Move |
| 20-22 | `cross_undo_dest`, `cross_back`, `cross_undo_source` | Cmd+Z in B, A made active, Cmd+Z in A |
| 23 | `tabs_same` | C emptied and filled with A's tracks as they are now, in order, by the host (`playlist_clear`, `playlist_add_items`): no undo point, nothing selected, A untouched and on screen |
| 24-26 | `tabs_select`, `tabs_capture`, `tabs_move` | Tracks 2-4 of A dragged, C moved just ahead of A, B made active, dropped before B's track 0 as a Move: only A may lose tracks, though C, at A's old number, holds the same tracks at those indices |
| 27-30 | `removed_open`, `removed_select`, `removed_capture`, `removed_move` | C made active, tracks 0-3 dragged, B made active and C removed, dropped before B's track 1 as a Move: a copy only |
| 31 | `locations` | A foobar2000 locations drop of the fixture's first 3 tracks before B's track 2, from no view, as the album list drops |
| 32 | `cleanup` | The way back, above |

Each selection comes a step before its drag, so the click's selection push has landed by the drag, as it has under a hand. Return,
double-click, Space and URL imports aren't here: playback is blocked, and an import reads files. Those stay with the unit tests and
the hands-on list.

**What a step writes**, all straight to the file:

```
# listops_step     <t_ns>  index= step= name= driven=0|1 why= op=move|copy|none|- readback_found= readback_missing=
                           active=A|B|C|start|other|none
                           a_count= a_order= a_sel= a_focus= a_undo= a_redo=  (and b_, c_; <x>_count=gone once it's gone)
                           queue= view_count= view_sel= view_focus= console=
# listops_drag     <t_ns>  index= step= name= tracks= writers= urls= promises= other= promised=0|1 first=item_promise|item_url|pasteboard_item|none
                           internal=<key:type,...> internal_same=0|1 snapshot=0|1 source_same=0|1 indices_same=0|1 paths=
# drag_entities    <t_ns>  index= step= name= n= tracks= captured= same= local=0|1 first=item_promise|item_url|pasteboard_item|none
# listops_console  <t_ns>  index= step= line= text=<the line>
# trial_end        <t_ns>  index= kind=listops status=ok|error elapsed_ms= steps= driven= not_driven= left= active_ok=
```

- Per scratch playlist: its tracks; `order`, FNV-1a 64 over its tracks' location hashes in order (path and subsong, so identical
  tracks hash the same, as handles compare); `sel`, the same over its selection's runs; its focus, `-1` for none; undo and redo
  available. `queue` is the queue's count. `view_*` are the view's count, selection runs and focus. `op` is what the view's
  `draggingUpdated:` said a drop in the step would do. `readback_found` and `readback_missing` count the step's `move_readback`
  marks (BT3f): a Move to another playlist reads its insert back from the index `playlist_insert_items` gave before it takes
  anything out of the source (`PanelCommands.cpp`'s local drop since B4a, the controller's own
  before), and the mark says whether the tracks were there, `a` 1 or 0, with the tracks in `b` and that index in `c`.
  `cross_move`, `tabs_move` and `removed_move` are the steps that make one.
- `driven=0` is a step the probe couldn't drive, with `why`: `no_window`, `no_row`, `not_first_responder`, `key_not_taken`,
  `no_drag_start`, `no_drag` (its capture wasn't driven), `drop_not_taken`, `no_playlist`. Such a step does nothing.
  `makeFirstResponder:`, synthetic keys and a hand-made `NSDraggingInfo` do drive the view in a background launch: 33 of 33
  steps driven at `p4-base` and at every batch tip since (below). A step that can't stays a hands-on check.
- `# listops_drag`, for each drag begun: its file writers, how many are written as URLs and how many only promised, the first
  item's kind, the internal data the first item carries by key and value type and whether it reads back as the payload, whether
  there's a capture, whether `sourcePlaylist` is the host's number for the playlist on screen and `indices` the ones given, and
  how many paths, never the paths. URLs against promises goes by the volumes mounted, so two labels compare only with the music
  volume in the same state.
- `# drag_entities` (W10), for each drag begun, on a line of its own so `--compare` holds `# listops_drag` field for field
  against a label from before it: the JL entity list on the drag's one item, read back as another component's drop reads it
  (`jl_pb::readEntities`, on a pasteboard of the probe's own holding the item's value, so no file URL is written and no promise
  read). `n` locations read back, `tracks` dragged, `captured` the capture's tracks, `same` how many read back with the capture's
  location and subsong at their place, `local` the reader's `allLocal`, `first` the item's kind. Not compared; the report checks
  it (below).
- `# listops_console`: each SimPlaylist line (`[SimPlaylist] ` at its start, not the probe's) printed on main during the step, from
  a `console_receiver` the constructor puts in the chain in an armed probe only. A word with a slash or a backslash, a path or a
  URL, is `<path>` (`listopsConsoleLine`, with a table test). Workers' lines aren't taken, so one can't land in one label's step
  and not another's. Nor is a line on main that no step causes, which comes when it comes (BT3f):
  - inside `SPL_CONSOLE_ASIDE()` (`OpenPathTimers.h`, nothing in a normal build), a scope on main the trial takes nothing in:
    the orphan sweep 30 s after the first panel ("Removed N saved position(s) of playlists that no longer exist", from Z8
    "Removed N group cache row(s) left by SimPlaylist 1.6.x" and its "no config transaction", its guard's "Orphan sweep
    failed", a config error from its reads, list or deletes); the layout store's "layout cache isn't saving to disk", which a
    write on its queue sets off and the next call on main says; the playing-playlist guard, a 2 s timer and a hop after any
    playlist's edit ("Kept playback in ...", "Playing-playlist guard check failed"); the library viewer's re-sort ("Library
    selection sort failed"); the background builder's looks and its answers' hops ("Background layout builder failed",
    "Background layout build done failed", a store line from its write); a volume mounting ("A volume mounted: cleared N
    missing art key(s)"); and every draw ("Column formatting failed", asked only by a draw, whose time is the runloop's and
    which a covered window in a background launch doesn't make);
  - by text, in `listopsConsoleLine` (`kListopsAsideLines`): the guards of a lookup of changed tracks' hops ("Changed tracks
    found failed", "Changed tracks failed failed"), which answer the host's metadb notes. Each hop runs the flush of what the
    callbacks noted first, which can be the step's own edit, so a scope there would hide the flush's lines too.

  The callback flush and the panel's handlers aren't held out: the step's edits and switches are what put them there, and the
  settle waits for them. A metadb note from elsewhere can share a flush with the step's, and that flush's "Callback handler
  failed", were it to throw, would land with the step. Art loads, detection and decorator providers print off main. The
  preferences pages, a column change from another panel, the knob watch, the end of a live scroll and an import need a hand,
  and the trial makes none.

**The report's `## List operations`**: a row per step (hashes cut to 8 digits), a row per drag start, the console lines by step, and
checks for what the design expects of the M5 steps, each with what it rests on:

| Check | Goes by |
|---|---|
| The source changed during the drag, so the Move into it copied, and said so (M5) | A grew by the tracks dragged from `edited_capture` to `edited_move`, and the copy line in `edited_move` |
| Each drag start carried the JL entity list: a track each, in order (W10) | Every drag start's `# drag_entities`: `n` the tracks dragged, and `captured` and `same` equal to it. No such line at all (a probe from before W10) fails |
| A Move to another playlist took the tracks out of A, into B | From `cross_capture` to `cross_move`: A less and B more by the tracks dragged |
| playlist_insert_items gave the first index it inserted at (M5's open question) | `cross_move`'s `readback_found` and `readback_missing`, the read-back's own mark: `yes` if it found the tracks where the insert said, `no` if it didn't, `not shown` with neither (a Move not driven, no read-back, or a build from before BT3f). The Move counting as driven isn't enough, as `performDragOperation:` takes any drop with a capture whatever the controller does with it. An answer, never a failure |
| Tabs moved mid-drag with C holding A's tracks: only A lost tracks | The case first: at `tabs_select`, what the drag captured from, and at `tabs_capture`, after the tab move, C's count and order are A's. Then from `tabs_capture` to `tabs_move`: A less and B more by the tracks dragged, C's count and order the same. Without the case it fails |
| The source removed mid-drag: the Move only copied | From `removed_capture` to `removed_move`: B more by the tracks dragged, C gone, and the copy line |
| Back as it was | `cleanup`: the three gone, the queue empty, the playlist from before active |

A check that fails, a step not driven and a trial that didn't end `ok` are under Flags. The driver prints `probe_report.py
--listops-summary` for the launch and exits 0: the checks are what the design expects, and the gate is the comparison. It exits 2 on
a trial error (a step that didn't settle, the Finder-open policy acting), as for any trial that couldn't run.

**Label against label.** `probe_report.py <out> --label <name> --compare <label>` adds `### Compared with <label>` to the report:
every field of every step that differs, with this label's value first, the drag starts' fields, the console lines and the trial's
end, or a line saying they're all the same. Times and load aren't compared. It prints the same and exits 2 if anything differs, 0 if
nothing does, 1 if either label has no list-operations launch. For the batch gates: `p4-base` is recorded twice and the two must
compare the same before anything is compared with it (design section 3); every later batch tip's `--listops` label must then
compare the same with `p4-base`, and a difference can be run down to the commit with `--component` on each commit's archive.

**Run in the host at every phase 4 batch tip.** `p4-base` was recorded twice on BT3f's archive (31331c0, decisions.md D139): 33
steps, 33 driven, the checks 5 of 5, M5's answer `yes` (the read-back found the tracks where `playlist_insert_items` said), and
the two runs the same field for field. Every batch tip since compared the same with it, field for field: P4-2 to P4-6 (D141,
D143, D145, D147, D149), through the moves of every list operation into `PlaylistCommands` (now `PanelCommands`), the drop parsing into
`SimPlaylistDropPayload`, the drag source to the delegate's side and the split of the view's protocol. P4-7's tip and the phase
exit are recorded in decisions.md after the batch.

**An old build.** A probe from before BT3 has no list-operations trial: it writes `# trial_error ... unknown_kind=listops` and the
driver stops with "a trial couldn't run".

## Panels

What each panel of a layout shows in the real host window, for phase 5's shell work: every panel the host made, where the layout
put it, its fills, blur, header, how much of its width the columns leave, what its covers show, and the window as the window server
has it, at four steps. One launch on a fresh run copy built by "Shell run copy" above. Not a timing trial, and no timing matrix runs
on these layouts.

```bash
M=./Scripts/measure_open_path.sh
L=./Scripts/layouts
A=~/Projects/Foobar2000-probe/components/<commit>.component
$M --panels --layout $L/shell-tabs.txt --add-component foo_jl_shell --no-art-store --label <name> --component $A --dry-run
$M --panels --layout $L/shell-tabs.txt --add-component foo_jl_shell --no-art-store --label <name> --component $A
$M --panels --layout $L/shell-typed.txt --no-art-store --label <name> --component $A
$M --panels --layout $L/shell-chrome.txt --label <name> --component $A
$M --panels --layout $L/shell-tabs.txt --add-component foo_jl_shell --no-art-store --hold 15 --label <name> --component $A
$M --panels --layout $L/styles-pinned.txt --label <name> --component $A
```

**The launch.** `reset` (with `--component`'s build), `prepare-run --layout <file> [--add-component <name>] [--no-art-store]`,
then as every launch: `manifest-before`, `prefs-before`, `launch`, `wait`, `prefs-diff --restore`, `manifest-diff`, and
`quit-check`. No `--active` and no anchors: what opens is what base opens. A crash or hang gets one retry on a fresh copy.
The run copy is then marked as the label's (`.measure_owner`, `<label>.panels`), and `--reuse-run` refuses a copy so marked; any
run without it resets first. `--hold <s>` (at most 600) keeps the window up that long after the last step, for a capture from
outside; the wait's limit grows by as much. A rerun with the same label does nothing once its launch has passed.

**The plan** is `{"kind": "panels", "hold_s": 0}`, alone. The trial waits for the first draw and the panels' quiet
(`waitForPanelQuiet`), turns the config overlay on for the rest of the process, so no write of any panel's reaches
`config.sqlite`, and runs four steps in turn:

| Step | What it does |
|---|---|
| `glass0` | `glass_background` 0 |
| `glass1` | `glass_background` 1 |
| `header` | `glass_background` 0, `column_header_size` 2, `header_accent_color` 1 |
| `resize` | On the first visible panel the shell's parameters reached (`host=1`), else the first visible one: `-probeResizeColumnBy:steps:` drives the columns controller's header delegate, 40 pt in 4 calls of `headerBar:didResizeColumn:toWidth:` on the first column that is neither locked nor the fill column, each followed by marking the header bar for display as its `mouseDragged:` does, then `headerBar:didFinishResizingColumn:`, which stores the layout (in the overlay) and tells the other panels |
| `global_rows` | Only with the plan's `"global_rows": 1` (W8, `styles-pinned.txt`, "Pinned style" below): `display_style` 1, over the run-wide pin's List (D183) |

A settings step writes its keys to the overlay as ints and posts `SimPlaylistSettingsChangedNotification`, as the shots do; each
panel marks `settings_applied` whatever differs. **Settled** (`isPanelsStepSettled`, with a table test): every panel has marked
`settings_applied` since the step began (settings steps only), then every visible panel has an answer in memory for each cover in
view (`art_unanswered` 0) and none waiting to be drawn (`-probeArtRedrawScheduled`, and no `art_redraw` without a draw since),
then a second with no draw anywhere, from when those held. A step that hasn't settled in 30 s goes on, and its line says
`settle=timeout`.

**What each panel's covers show** comes from its own draws, from its first: a plan with this trial says so at `on_init`, which
comes before any panel (D19), and from then each draw folds what it looked up into a map of that view's own, by group, as Visible
art does for one panel (`ArtRectShown`). The fold runs after `draw_e`, outside the draw's own span.

**After each step**, in this order: `# panels_step`, the window's image is taken (CGWindowListCreateImage of the first visible
panel's window, which needs no permission for the process's own window, D83), a `# panel` line per panel in
`SimPlaylistCallbackManager_probeControllers()`'s order, then the image as `panels-<step>.png` next to the plan, which shows the
library and stays in the launch's folder (`# panels_png`). After the last step, with `hold_s` above 0, `# panels_hold
window=<number> s=<n>`, then the wait. Then `trial_end`.

```
# trial_begin    <t_ns>  index= kind=panels label=- hold_s= panels= menu_preview=0|1 bound=0|1 f10k=0|1 f50k=0|1 role=0|1 playlists= mode=
                         global_rows=0|1
# panels_resize  <t_ns>  step=resize i= column= width_before= width_after= stored_before= stored_after= ticks=4 points=40
# panels_step    <t_ns>  step=glass0|glass1|header|resize|global_rows|<a bound step>|<a role step> settle=ok|timeout waited_ms= panels=
# panel          <t_ns>  step= i= host= slot= chrome= bind= hidden= frame_px= fill= blur= header_hidden= header_accent=
                         scroll_top= scroll_h= clip_w= content_w= band_pt= fill_index= stored_fill_w= alpha0_pct= bg_rgb=
                         art_in_view= art_held= art_noart= art_unanswered= art_held_placeholder= draws= style=
                         ref= count= top_index= active=0|1 sel= focus= opens= rows_hash= text_ok=0|1|- band=name|not_found|-
                         band_h= header_h= bind_form= bind_ref= s_differs=0|1|- style_pin=list|rows|grid|-
# panels_png     <t_ns>  status=ok file=panels-<step>.png w= h= | status=failed reason=no_window|no_function|no_image|no_file
# panels_hold    <t_ns>  window= s=
# trial_end      <t_ns>  index= kind=panels status=ok|timeout elapsed_ms= steps= timeouts= panels= bound_steps= role_steps=
```

From W2 (`code-reviews/2026-11-05-v2/p7-design.md`), the trial_begin says whether the plan asked for the bound steps and named
each fixture, the trial_end how many bound steps it recorded, and each `# panel` line has what "Bound panels" below reads, in
every step: the fields after `style=`, and the bound steps' lines take the same form. From W14 the trial_begin also says
whether the plan asked for the role steps (`role`), the playlist count and `jl.browsing.enabled` as the probe reads it then, and
the trial_end how many role steps it recorded ("Role panels" below).

| Field | What |
|---|---|
| `step`, `i` | The step, and the panel's place in the probe's list |
| `host slot chrome bind` | The layout parameters as the panel parsed them (`Core/PanelHostParams.h`, `describe`, with its `shell` named `host`) |
| `hidden` | The panel's root view is hidden, under a hidden view, or in no window |
| `frame_px` | The root's frame in the window's pixels, `x,y,w,h` from the window's top left, as in the image; `-` in no window |
| `fill` | 1 if the scroll view draws its background, 0 if not; `mixed` if the header's or the view's `glassBackground` disagrees with it |
| `blur` | 1 if an `NSVisualEffectView` is a subview of the root |
| `header_hidden`, `header_accent` | The header bar's `hidden` and `accentMode`. Hidden with `jl_chrome=none`, and from Y4 in a display style with no column header (Rows, then Grid), whatever the chrome |
| `scroll_top`, `scroll_h` | The scroll view's top and height in the root, in points from the root's top. At the panel's full height they are 0 and the root's height, which is `frame_px`'s h over the window's scale. From W7 a bound panel's band sits above the header, so its `scroll_top` is `band_h` plus `header_h` (below) |
| `clip_w`, `content_w`, `band_pt` | The clip view's width; the group column, the gutter and the widths of the view's columns; `band_pt` is the first less the second |
| `fill_index`, `stored_fill_w` | The column that fills the width (`columns::Fitter`'s fill index), and its width in the stored layout; -1 for none. A classic panel prints -1 for both (its fitter has forceFill NO); a shell panel (`host=1`) prints its fill column (the widest left-aligned one, else the last), and that column's stored width, which the fill never changes |
| `alpha0_pct` | The share of alpha-0 pixels in the scroll view's rect, from a render of the panel's root offscreen at the window's scale into a cleared bitmap (`cacheDisplayInRect:`, as a shot). Glass's blur draws an opaque grey there (Reference shots, "Limits"), so a pixel at alpha 0 is one nothing filled; `-` for a hidden panel |
| `bg_rgb` | The median RGB, in sRGB, of the window's image over the scroll view's pixels where that render holds its most common value: what shows under the list. Reported, judged by no check; `-` where the image isn't of the panel's window or its scale differs |
| `art_in_view`, `art_held`, `art_noart`, `art_unanswered` | Covers in view, by what memory has for each (`-probeArtForGroup:held:noArt:`) |
| `art_held_placeholder` | Covers in view that are held, were drawn in this layout, and aren't shown as that cover all the way down their rect in view: the placeholder, in whole or in part. A cover not drawn since the layout's last reload isn't counted |
| `draws` | The panel's draws since the step began, the trial's own renders left out |
| `style` | The display style the panel's view took (`-probeDisplayStyle`): 0 List, 1 Rows, 2 Grid, -1 with no view. Appended at Y4; a line from an older probe has none, and the report shows `-`. The run-wide pin (D183) keeps it 0 in this trial, as the trial writes no style key |
| `ref` ... `s_differs` | W2's, under "Bound panels" below. Appended after `style=` as Y4 did; a line from an older probe has none |
| `style_pin` | The display style the panel's `jl_style` fixes (W8, D221), by its layout word, `-` with none. Appended last; a line from an older probe has none, and the report shows `-` |

The render offscreen draws what memory has, so it folds nothing and counts as no draw; the art fields are read before it.

**Probe methods**, Foundation signatures only and compiled out of a normal build: `-probePanelSummary` and
`-probeResizeColumnBy:steps:` on the controller, `-probeFillIndex` and `-probeStoredWidthAt:` on the columns controller.
`-probeStoredWidthAt:` reads the stored layout document itself (`kColumns`, through the overlay while it's on) and takes the shown
column's entry by its place in the layout, hidden columns included; -1 if it can't be read whole.

**The report** has "Panels": how each step ended, the drag, the images, the hold, and a table, a row per step and panel with
every field above in order. No verdict: what the numbers must be is the phase's to say. Under Flags: a step that didn't settle or
has no lines, a capture that failed, a trial that didn't end. A launch with this trial isn't flagged for having more than one
panel. `probe_report.py --panels-summary <folder>` is one launch in a line, which the driver prints. A step that ran out of time is
a fact for the record, so the driver still exits 0; a trial error stops it, as anywhere.

**How long.** About 2 minutes a launch, not measured yet: the reset and prepare-run, startup and the first quiet, four steps of a
second or more each, the plan's end waiting for art loads (up to 60 s), the quit, and the quit check's 5 s.

**Untested in the host.** What tabs mode passes, the layouts' syntax, the prefs keys they add, whether the shell's page is visible
at launch (`hidden` says), and whether the render offscreen of a panel in the real window gives what the shots do.

**An old build.** A probe from before this trial writes `# trial_error ... unknown_kind=panels`, and the driver stops with "a
trial couldn't run".

### Pinned style (W8)

`jl_style=list|rows|grid` fixes one panel's display style (`code-reviews/2026-11-05-v2/p7-design.md` 3.11, D221): the
controller folds it into every settings load (`DisplayStyle.h`, `withLayoutStyle`), so that panel ignores the stored
`display_style`, and its Display Style menu has the other two styles disabled under "Set by the layout", with no live preview.
`Scripts/layouts/styles-pinned.txt` puts `jl_style=grid` beside a plain panel, side by side:

```bash
$M --panels --layout $L/styles-pinned.txt --label <name> --component $A
```

The driver knows the layout by its name (any other layout with `jl_style` is refused, and so is `--menu-preview` with it) and
adds `"global_rows": 1` to the plan; `trial_begin` says `global_rows=1`. After the four steps a fifth, `global_rows`, writes
`display_style` 1 through the overlay, over the run-wide pin's List (D183), and settles as any settings step: each panel marks
`settings_applied`, the pinned one with no class, as nothing differs for it. Its lines and `panels-global_rows.png` follow as
for any step.

**The verdict** (`probe_report.py --styles-pinned-verdict <folder>`, which the driver prints as "Pinned style: ..." and exits 2
on; the report's "Pinned style" section has the checks, and a failed one is under Flags):

| Check | What it rests on |
|---|---|
| The plan asked for `global_rows`, and the trial ran to its end with all five steps settled | the plan, `trial_begin`'s `global_rows=1`, `trial_end`, each `# panels_step` |
| Two visible panels: one with `jl_style=grid`, one with none | `style_pin` and `hidden` on every line |
| The pinned panel shows Grid with no column header at every step, `global_rows` included | `style=2 header_hidden=1` at the five steps: the view's style and the controller's header agree |
| The plain panel shows List with its header until `global_rows`, and Rows with none from it | `style=0 header_hidden=0` at the four steps, `style=1 header_hidden=1` at `global_rows` |

and K2's guard, as every verdict. A build with this probe that ignored `jl_style` would fail the last three, both panels plain,
List then Rows (the self-test's `pinned_ignored`); an archive from before W8 has neither the fifth step nor `style_pin`, and
fails all four.

**Not shown here.** The Display Style menu of a pinned panel (its "Set by the layout" title, the disabled items, no preview) and
a choice made from it: `Tests/SimPlaylistStyleMenuTests.mm` and `DisplayStyleOptionsTests.mm` hold them, the app doesn't.

### Menu preview (Y14)

The live style preview in a real menu, which only a launch can show: whether the panel repaints while an `NSMenu` tracks, and
the order of the menu's close, its action and the return of `popUpMenuPositioningItem` (`p6-design.md` §8). Opt-in, after the
four steps:

```bash
$M --panels --layout $L/shell-typed.txt --no-art-store --menu-preview --label <name> --component $A
```

`--menu-preview` adds `"menu_preview": 1` to the plan, and `trial_begin` says `menu_preview=1`. After the `resize` step, on the
panel that step drove (`panelsResizeTarget`), the probe (`panelsMenuPreview`, `OpenPathProbe.mm`):

1. Picks the track in the middle of the panel's view (`probeTrackInView`), renders the panel and every other visible panel
   offscreen at 2x, and starts recording the component's config writes and the `style_menu` and `style_preview` marks.
2. From a run loop timer's callout, not a main-queue block, so the main queue is served while the menu tracks, as under a real
   right-click: pops the track menu on the right-click path (`-probePopTrackMenuAt:`: the view delegate's
   `contextMenuForIndices:atPoint:` with that track, at the middle of its row). This blocks while the menu tracks.
3. Timers in the common modes, which fire while a menu tracks: 300 ms in, `-probeStyleMenuHighlight:` tells the Display Style
   menu last built that Grid medium (choice 7) is highlighted, through its delegate as AppKit tells it, first opening it through
   its delegate (`menuWillOpen:`) when AppKit hasn't, as the pointer never reached the submenu (`highlight=3`). 700 ms later the
   panel's draws since the highlight are counted, the panel and the others are rendered again, and the top menu's tracking is
   cancelled, as a click outside it would (`-probeStyleMenuCancelTracking`). A safety timer at 8 s cancels it if nothing else did.
4. After the return, waits for the panel to settle (no preview session, every cover in view answered and drawn, then a quiet
   second; at most 30 s), renders it once more, and writes `# menu_preview`. `menu_preview-first.png`, `-tracking.png` and
   `-final.png` are the panel's renders, in the launch's folder (`# menu_preview_png`): they show the library.

```
# menu_preview  <t_ns>  status=ok|no_panel|no_track i= track= choice=7 tracking=0|1 highlight=0|1|3 highlight_ms= cancel_ms=
                        returned_ms= safety=0|1 draws_tracking= preview_shown=0|1 preview_diff_px=<n>|- active_during=0|1
                        settle=ok|timeout final_equal=0|1 final_diff_px=<n>|- others= others_unchanged=0|1|- others_diff_px=<n>|-
                        config_writes= keys_written=<keys>|- active_after=0|1 order=<what happened, in order>
```

| Field | What |
|---|---|
| `tracking` | 1 when the highlight and the cancel both fired before the pop returned, and the trial's own cancel ended it: the menu really tracked |
| `highlight` | 1 the menu was there, 3 the probe opened it through its delegate too, 0 none |
| `highlight_ms`, `cancel_ms`, `returned_ms` | From the pop |
| `draws_tracking` | The panel's draws between the highlight and the cancel (the panels trial's own count, its renders left out) |
| `preview_shown`, `preview_diff_px`, `active_during` | The render while it tracked against the first, pixels apart outside the scrollers; whether a session was under way |
| `final_equal`, `final_diff_px` | The render after it settled against the first |
| `others`, `others_unchanged`, `others_diff_px` | The other visible panels, and the most pixels any differed by outside its scrollers, while it tracked and after; `-` with none |
| `config_writes`, `keys_written` | The component's config writes from step 1 to the line, and their keys |
| `order` | The `style_menu` marks (open, highlight:choice, close, action:choice, return, revert, end:1 if it put the panel back) and `style_preview` marks (apply:choice:classes, apply_revert, apply_commit, and apply_look for the welcome sheet's look, D310, which no menu trial makes), in order |

**The verdict** (`probe_report.py --menu-preview-verdict <folder>`, which the driver prints and exits 2 on; the report's
"Panels" has the checks, and a failed one is under Flags): the menu tracked; the panel drew while it tracked
(`draws_tracking` ≥ 1); the preview showed in the panel while it tracked (`preview_shown`); the panel came back as it was
(`final_equal`, settled); the other panels didn't change (or there were none); nothing was stored (`config_writes` 0); no
session was left. With no draw while it tracked, C2 applies (`p6-design.md`): choosing an option applies it, and resting on one
previews nothing. Since the preview's apply ends with `[window displayIfNeeded]` and `[CATransaction flush]` from the start
(the design's fallback), a draw counted here is that forced draw or the display cycle's.

**Not shown here.** The submenu's own `menuWillOpen:` and `menuDidClose:` from AppKit (the pointer never reaches it, so the probe
opens it through its delegate and AppKit closes only the top menu; the controller's end a turn after the return puts the panel
back), an option's action from a real click, and whether `menu:willHighlightItem:` comes for keyboard navigation: a hands-on check.

## Bound panels

Phase 7's exit (W2, `code-reviews/2026-11-05-v2/p7-design.md` section 4, K1, K7): panels bound by `jl_bind=guid:{…}` show
their own playlist whichever is active, and selection, edits, ⌘Z, Q and drags act on that playlist. The probe and the
scripts landed before the binding (W2), so W2's own archive, with the steps and fields and no binding, is the negative
control: there the panels show the active playlist, and the verdicts fail on what they show, not on missing fields. W5 binds
`jl_bind=guid:{…}` panels and adds the two drag steps (K6).

```bash
M=./Scripts/measure_open_path.sh
L=./Scripts/layouts
A=~/Projects/Foobar2000-probe/components/<commit>.component
$M --panels --layout $L/bound-pair.txt --label <name> --component $A      # the bound verdict
$M --panels --layout $L/bound-mixed.txt --label <name> --component $A     # the mixed verdict
$M --edits --bound --label <name> --component $A                         # X1's replace on a bound panel's playlist
```

**The layouts' GUIDs.** The templates (`Scripts/layouts/bound-*.txt`, under "Shell run copy") carry `@F10K@` and `@F50K@` and
no GUID, so none lands in the repo. `prepare-run --layout` fills them in after every other check: `base_fixture_guid` reads the
fixture's GUID from base's index.txt by its name on `FIXTURE_NAMES` (upper case, as the host prints it) and refuses a base
without it; the result goes to `run/.layout.txt`, a file of the run root's that the next reset takes, `check_layout` holds it as
it holds a template, and `write_layout` writes it, its line naming the template. Any `@…@` left after that, or a layout the
GUIDs take over 64 KiB, is refused, and the file goes with the refusal. A refusal leaves the run copy as it was.

**The panel line's fields** (every step, from W2):

| Field | What |
|---|---|
| `ref` | The playlist the panel shows (the session's current), by class: `f10k`, `f50k`, `scratch` (S, below), `browser`, `nowplaying`, `other`, `none`. `browser` and `nowplaying` (W14) are the play router's role playlists by its resolved owner (K15): a tagged copy reads `other`, and with Browsing off every playlist does, with nothing read. A probe from before W14 prints `other` for them |
| `count`, `top_index`, `sel`, `focus` | The view's tracks, the anchor's index (-1 for none), its selected count and its focus |
| `active` | 1 if the playlist it shows is the active one |
| `opens` | The session's opens so far (`Counts::opens`): an edit applied as an edit leaves it, a reopen adds one |
| `rows_hash` | FNV over the location hashes of the rows in view, from the playlist it shows; `-` with none |
| `text_ok` | For each row in view, the data source's text in every column that's a title format with something in its pattern against `playlist_item_format_title` with that pattern on the panel's own playlist: the one its jl_bind names, a role panel's the one on screen (W14), or the active one. Not the queue column, nor Playing, whose empty pattern formats to "" for every track, so compared alone any playlist passed. 0 on a cell not the same or a row past the own playlist's end; `-` with no row in view, no such column, or no compared cell with any text, which fails like 0 |
| `band` | The band's state (W7, `Core/RoleBandText.h`, D224), never its text: `name` (the playlist's name) or `not_found` ("Playlist not found", the playlist gone); from W14 a role panel's (`Core/RolePanelPlan.h`): `waiting` (before the router has applied the mode, or while its playlist is being made), `browsing_off` ("Browsing is off" with [Turn On…], D226), `browser_removed` and `nowplaying_removed` (the owner recorded and gone, [Create]), `browser` and `nowplaying` (the role's playlist, with its list's label while it holds it, K18); `-` for a panel with no band (one that shows the active playlist, or `jl_chrome=none`), and from BC-F for a band whose state `-refreshBand` never set (the state starts unset, so a band never refreshed can't pass as `name`). W17 adds "Playing from". A probe from before W7 prints `-` |
| `band_h`, `header_h` | The band's height and the column header's, in points, each 0 where there's none or it's hidden, so `scroll_top` is `band_h` plus `header_h`. A probe from before W7 prints `band_h=-` and no `header_h` |
| `bind_form` | jl_bind's text as the host passed it, with no GUID: `braces` (`guid:{…}`), `bare` (`guid:…`, the braces lost on the way), `guid` (other `guid:` text), `role`, `active`, `other`, `-` for none. `bind=` (the parse) says only `guid` or `unknown` |
| `bind_ref` | What jl_bind's GUID names: `f10k`, `f50k`, `other`, `-` with no GUID; from W14 a role bind's role, `browser` or `nowplaying`. A panel plays its part in the steps by this, read from the text, so the steps hold on a build that doesn't act on jl_bind |
| `s_differs` | K7: 1 if S has another track than the panel's own playlist at one of the rows in view at least (so `text_ok` can fail when a panel shows S). Only an index both lists have is compared, as S has 20 tracks and a view of more rows isn't a difference by itself; `-` with no S or no index both have, which fails |

**The bound steps**, with the plan's `"bound_steps": 1`, after glass0, glass1, header and resize and before the menu preview,
on the run copy's fixtures and a scratch playlist S, never starting playback. Panel A is the visible one bound to the 10k
fixture, B the one bound to the 50k fixture or, in a layout with none, A; the Active panel the first visible one with no GUID
in its jl_bind.

| Step | What it does |
|---|---|
| `bound_start` | Nothing: what each panel shows before. The fixtures' selection and focus, and the active playlist, kept for put_back |
| `switch` | S made from the 50k fixture's last 20 tracks, reversed (K7: its rows differ from both panels'), and made active |
| `edit_active` | S's last track added at its top, through the host |
| `edit_bound` | A made first responder (`pre_sel` and `pre_selection` then: A's selected count and Properties' count), `playlist_undo_backup` on the 10k fixture, then its first track added at its top, selected (W6f): A's selection grows by one through an edit the session builds on |
| `select_active` | S's rows 0-2 selected through the host: 3, so `focus_*` can tell it from B's 5 |
| `select_bound` | B scrolled to its top and made first responder, as `-[NSWindow sendEvent:]` makes a clicked view before its `mouseDown:` (in bound-mixed, where B is A, it already is, since `edit_bound`) (`pre_sel` and `pre_selection` then: B's selected count and Properties' count), then a click on row 0 and a shift-click on row 4, through the view's own `mouseDown:` and `mouseUp:` |
| `undo_bound` | A first responder, then ⌘Z through its `performKeyEquivalent:` |
| `queue_bound` | Q through B's `keyDown:`, with its rows 0-4 selected (in bound-mixed, where B is A, with what undo_bound restored) |
| `focus_bound` | B first responder. Where B is A (bound-mixed), undo_bound restored the undo point's selection and left A first responder, so first the Active panel is made first responder and the 10k fixture's rows 0-4 are selected through the host. A selection reaches a panel a main-queue hop later (`dispatchToControllers`), so A becomes first responder only a poll (100 ms) after that, once it has heard the 5 while not first responder: `pre_sel` and `pre_selection` on the step's line are A's selected count and Properties' count just before the focus change |
| `focus_active` | The Active panel first responder; `driven=0 why=no_panel` in a layout with none (bound-pair) |
| `drag_bound` | W5, K6: a drag of B's rows 0-4 begun as `-mouseDragged:` begins one, with no session (`-probeBeginDrag:`, as listops'), and ended at once; its archived payload, the internal data a reader in another process gets, unarchived and checked as a drop does, into the step's `drag_*` fields. S is active, so D220 has it archive `indices` as an empty array. Then A's playlist, the 10k fixture, made active |
| `drag_bound_active` | The same drag of A's rows 0-4, its playlist active now and the step before settled: its `indices` |
| `put_back` | The queue flushed, S removed, the 10k fixture's track taken out if no undo did (`restored=1`), both fixtures' selection and focus as at bound_start, the playlist active then active again, the first responder back |

Each settles as a panels step does (`isPanelsStepReady`), with no note waiting for its flush and no panel's work out
(`changesPending`, `workPending`), or after 30 s, then `# panels_step`, `# bound_step`, the panel lines and
`panels-<step>.png`. A trial error on the way puts back at once.

```
# bound_step  <t_ns>  step= settle=ok|timeout driven=0|1 why=<reason>|- via=<panel i>|-1 active=<class> s_count=<n>|gone
                      f10k_count= f10k_order= f10k_undo=0|1 f50k_count= f50k_order= f50k_undo=0|1 queue= queue_f10k= queue_f50k=
                      queue_s= selection=<ui_selection_manager's count>|- restored=0|1 pre_sel=<n>|- pre_selection=<n>|-
                      drag_indices=<n>|none|- drag_source=<class>|none|- drag_ref=<class>|none|- drag_paths=<n>|-
                      drag_active=<class>|-
```

`active` is the active playlist's class; `*_order` an order hash over each fixture's tracks (FNV, as listops'); `queue_*` the
queue's entries by the playlist each names (`m_playlist`); `selection` what Properties would show, as a count; `pre_sel` and
`pre_selection` only at `edit_bound`, `select_bound` and bound-mixed's `focus_bound`, `-` elsewhere: the panel's selected
count and Properties' count, at `edit_bound` once A is first responder and before its edit (W6f; `-` from a probe before it),
at `select_bound` once B is first responder and before its click, at `focus_bound` before the focus change, a poll after the
selection. `drag_*` only at the two drag steps, `-` elsewhere (and absent from a
probe before W5): the payload's `indices` count (`none` with no array), the playlists its `sourcePlaylist` and `sourceRef`
name by class (`none` with neither), its `paths` count, and the active playlist's class when the drag was taken.

**The verdicts** (`probe_report.py --bound-verdict` and `--mixed-verdict <launch folder>`, which the driver prints for
bound-pair and bound-mixed and exits 2 on; the report's "Bound panels" has each check and what it rests on, and Flags each
failure):

- **bound** (the exit): two visible panels side by side (different `frame_px` x), bound to the 10k and the 50k fixture;
  every bound step ran and settled (`focus_active` may find no panel); each panel shows the playlist its jl_bind names, with
  `text_ok=1`, at every bound step; `switch` and `edit_active` leave both panels' `ref`, `count`, `top_index`, `rows_hash`
  and `opens` as at bound_start, with S active; `edit_bound` raises only A's count, by 1, with its opens unchanged and a draw;
  `select_active` changes neither panel's `sel`, `select_bound` only B's, to 5; `undo_bound` brings A's count back and leaves
  S's; `queue_bound` adds 5 entries naming the 50k fixture; `s_differs=1` for both at the switch (K7); D220's writer side
  (K6): `drag_bound`, taken with S active, reads back `drag_indices=0` with `drag_source` and `drag_ref` the 50k fixture and
  5 paths, and `drag_bound_active`, taken with the 10k fixture active, `drag_indices=5` with both the 10k fixture; after
  `put_back` both fixtures' order hashes are as at bound_start, S is gone and `panels-put_back.png` is kept. And from W7 the
  band (D224): at every bound step each panel's `band=name` with `band_h` above 0, and the list under band and column header,
  `scroll_top` equal to `band_h` plus `header_h` (to the hundredth). A probe from before W7 fails this check.
- **mixed**: two visible panels side by side, one Active and one bound to the 10k fixture; every bound step ran and settled;
  each shows its own playlist (the Active one the active playlist's class) with `text_ok=1` at every bound step; from W7
  the bound panel's band as in bound, and none on the Active panel (`band=-`, `band_h=0`, `scroll_top` its header's alone,
  as before the band); the Active panel never reopens on bound edits (its `opens` the same across `edit_bound`, `select_bound`, `undo_bound` and `queue_bound`,
  with the 10k fixture really edited); and "Properties follow first responder (W6)": `selection` at `focus_bound` is the bound
  panel's `sel`, which is 5 (the rows focus_bound selected, so an empty selection can't pass as 0 and 0), at `focus_active`
  the Active one's, and the two differ; and at `focus_bound` the 5 had reached the bound panel before the focus change
  (`pre_sel=5`) while Properties didn't show them yet (`pre_selection` a count, not 5), so it was the first responder change
  that moved Properties, not the selection's arrival. D209's other half, the bound panel's own selection changing while its
  view is first responder (the W6 review): "Properties follow a click in the bound panel, its view first responder (W6)":
  at `select_bound` the bound panel's `sel` is 5, Properties' `selection` is 5 too, and `pre_selection` was a count other
  than 5 (Properties as the panel became first responder, before the click), so the clicked rows reached Properties through
  the selection change; and "Properties follow the selection Cmd+Z puts back in the bound panel (W6)": with Properties at the
  clicked 5 at `select_bound`, `undo_bound`'s `selection` equals the bound panel's `sel` there, which isn't 5 (the undo
  point's selection, edit_bound's, through the list's reopen); and (W6f) "Properties follow an edit of the bound panel's own
  playlist, its view first responder (W6)": at `edit_bound` the bound panel's `sel` is `pre_sel` + 1 (the track added
  selected), Properties' `selection` equals it, and `pre_selection` was another count, so the panel's set after the edit
  (`PanelSide::editFinished`) moved Properties. Whether the host also sends a selection change for a track added
  selected isn't measured; either way Properties shows the panel's set after the edit. A probe from before W6f records no
  `pre_sel` there and fails that check. And (the W6f review) "Properties keep the bound panel's tracks through a selection
  in the active playlist, its view first responder (W6)": with the bound panel first responder from `edit_bound` on
  (driven, with its `pre_sel`), at `select_active` the Active panel's `sel` is 3 (S's rows 0-2), the bound panel's is
  another count, and Properties' `selection` equals the bound panel's. While any holder tracks, the core stores the active
  playlist's selection again after every change there and every switch. The bound panel never hears those, so the
  Active panel lets go of tracking at the bound panel's set (`PanelSelection::letGoOfTracking`). Without that,
  `selection` reads 3 there. A probe from before W6f (no `pre_sel` at `edit_bound`) fails this check too. K6: W5 gated the
  checks before the Properties ones, W6 those.
  From W5 to W6 the report showed the first Properties check's row as `fail, not gated yet` when it failed
  (`UNGATED_CHECKS` in `probe_report.py`), and the verdict, the driver's exit and the Flags left it out; from W6 every check
  gates, and `UNGATED_CHECKS` is empty, kept for a later step's check that waits for its step.

**`--edits --bound`**: one launch on a fresh run copy with `bound-one.txt`, the 50k fixture active (`prepare-run --active`)
and both fixtures at their deep anchors; a quiet trial, then the edits trial with `"bound": 1`, its target the 10k fixture by
GUID and `active` the 50k fixture, which it makes active itself (and waits for the panel's quiet) if the host's own switch went
elsewhere. Its steps: X1's full replace (`edit_replace_all`) and put back, then `edit_update_content`
(`playlist_update_content` with the 50k fixture's tracks, no undo point) and put back, then `edit_same_count` (cleared and
filled with as many of the 50k fixture's tracks as the target has) and put back. After each step `# edits_bound`:

```
# edits_bound  <t_ns>  index= step=<EditStep, 0 before the first> panel_ref= panel_count= panel_opens= active= target_count=
```

Its verdict, `probe_report.py --bound-edits-verdict`, which the driver prints and exits 2 on: the trial ran to its end with
every step settled; the panel showed the 10k fixture, all of it (`panel_count` equals `target_count`), with the 50k fixture
active, at every record; the full replace held X1's rule (D11: grouped in view in under 50 ms, nothing in view moving after,
the whole list grouped); each of the three put backs left the list as it was. The other two replaces are shown in "Edits on a
large list", not judged.

**The flush a bound edit makes** is `b_edits` (W4, D207): the bound callback's item events, on a playlist a bound panel shows
while another is active, once a flush with the events in `a`, and in no `h_*` mark, which count the panels' own callback's
events, the active playlist's, as before. `g_flushMarks` (what an edits step waits for) and `FLUSH_MARKS` (where the report
finds a step's flush) count it, so `--edits --bound` settles and times its steps by it; so do `g_perturbations` (a shot's
`perturbed`) and `PERTURBING` (a trial's perturbed flag), as a flush that reaches a panel. With no bound panel showing a
playlist there is no bound callback and no `b_edits`, so classic runs mark what they did. Until W5 bound a panel nothing was
watched, so W4's archive fails the bound verdicts as W2's does; from W5 a bound panel's `showing` tells the callbacks which
playlist it shows (`setWatched`), and the bound callback exists while one does.

**The negative control** (orchestrator; agents never launch, K1): bound-pair, bound-mixed and `--edits --bound` on W2's own
archive, which has the steps and fields and no binding. Its panels show the active playlist, so bound fails on what they show
(`ref`, `text_ok`) and on the switch's and edits' checks; mixed on what the bound panel shows; the bound edits on the panel and
on X1's rule, with no flush reaching the panel and every step out of time. And bound-pair on 7e6fc44's archive, whose probe has
neither the steps nor the fields, for one thing only: its panel lines' `bind=` (`guid` if the host keeps the braces, `unknown`
if not; the driver's summary lists each panel's). If the braces are lost, W5 accepts a bare 36-character `guid:` with a test.
The outcome goes into `docs/DEVLOG.md`.

**Measured (K1 outcomes, 2026-11-16):** the host keeps the braces in a layout line's value (`bind_form=braces`), so W5 takes
only the braced form; bound-pair's two panels lay out side by side. **Not verified in the host:** whether a splitter with
one child (bound-one) lays out as the template means; whether `ui_selection_manager` follows a panel that isn't the active
playlist's; how long the steps take (about 20 s more a launch, a guess).

## Role panels

Panels bound to a role, `jl_bind=role:browser` beside `jl_bind=role:nowplaying` (W14, `code-reviews/2026-11-05-v2/p7-design.md`
section 4 W14, 3.12, D210, D211, D224, D226, K4, K15, K17). With Browsing off, every install's state in phase 7 and every run's
unless its plan pins the mode (D230), a role panel shows an empty list under "Browsing is off" with [Turn On…], and nothing is
made, written or read but the router's cached mode. With Browsing on it shows the play router's Browser or Now Playing (the
role's resolved owner, K15), which its open makes one hop later if no owner was ever recorded (D211, K17), and a removed one
stays removed, with [Create] in the band.

```bash
M=./Scripts/measure_open_path.sh
L=./Scripts/layouts
A=~/Projects/Foobar2000-probe/components/<commit>.component
$M --panels --layout $L/role-pair.txt --label <name> --component $A                 # Browsing off
$M --panels --layout $L/role-pair.txt --role-steps --label <name> --component $A    # mode 1, 0, 1 (K4)
```

`Scripts/layouts/role-pair.txt` holds no GUID and no placeholder; the driver knows it by its name and by its `jl_bind=role:`
lines, and refuses a layout with role binds under another name, `--role-steps` with any other layout, and `--role-steps` with
`--menu-preview`. The plan's panels trial gets `"role_panels": 1`, and with `--role-steps` also `"role_steps": 1`.

**Browsing off** (no `--role-steps`): the panels trial's four steps as for any layout. The verdict holds both role panels'
lines at each step to `band=browsing_off ref=none count=0`, and the census to untouched: no playlist made, no property, no
lock, no jl.browsing key, and no `router_lock` or `router_prop` mark (K11).

**The role steps** (`--role-steps`), after the four steps, each pinning `jl.browsing.enabled` through the probe's pin and calling
`browsingChanged`, as Preferences' Browsing box does with the real key:

| Step | Mode | What it shows |
|---|---|---|
| `role_on` | 1 | In a copy that never had Browsing on, each panel's ensure (PanelOpen, a hop after the router's event, K17) makes its role's playlist at the end; the router's refresh puts our lock on the Browser. Both panels show their playlist (`band=browser ref=browser`, `band=nowplaying ref=nowplaying`) |
| `role_off` | 0 | Both panels `band=browsing_off ref=none count=0`; our lock off; the two playlists stay, tagged, as ordinary playlists |
| `role_on_again` | 1 | The same two playlists again: their owners are recorded and found, so none is made; our lock back on the Browser |

A step settles once the router's event for it has come, every role panel shows what the mode gives and our lock is where it
should be (`isRoleStepReady` in `OpenPathProbeCore.h`, with table tests), and then the panel quiet as any step
(`isPanelsStepReady`, `isPanelsStepSettled`); or after 30 s, `settle=timeout`. Then `# panels_step`, `# role_step` and a
`# panel` line per panel:

```
# role_step  <t_ns>  index= step=role_on|role_off|role_on_again mode=0|1 event=0|1 browsing_on=0|1 playlists= added=
                     tagged_browser= tagged_np= browser=<gh>|- nowplaying=<gh>|- lock= lock_browser=0|1 lock_np=0|1
                     panel_browser=<gh>|- panel_nowplaying=<gh>|- role_panels= props= playing=0|1 guard_stops=
```

`added` is the playlist count against `trial_begin`'s; `tagged_*` count the playlists carrying the role tag, whatever the
mode; `browser` and `nowplaying` are the tagged ones and `panel_*` what the two panels show, each by its GUID's census hash
(`gh`, as `# census_pl` names it); `lock` counts our locks anywhere; `props` the `router_prop` marks since `trial_begin`. The
config overlay the panels trial turns on holds the router's owner keys in the process, so the copy's config.sqlite never gets
them; the two playlists and their properties are the host's to save. The run ends in mode 1, so the census at the plan's end
reads our lock while the router holds it.

**The verdict**, `probe_report.py --role-panels-verdict <launch folder>`, pass or fail and which: the probe pinned mode 0 at
launch; the trial ended and every step settled; both role panels say Browsing is off at each of the four steps; then, without
the role steps, the census untouched, and with them each role step's record and lines as the table says (event, mode,
`added=2`, one tagged Browser and Now Playing, our lock on the Browser alone in mode 1 and nowhere in mode 0, the panels on the
two playlists in mode 1 and on none in mode 0, `role_on_again` on `role_on`'s two), index.txt with exactly 2 new GUIDs,
`role_on`'s, and none gone, and at the plan's end exactly 1 lock, mask 0x40, on the Browser; and nothing played (no guard
stop, `playing=0` at every role step: K2's gate is this verdict's own last check, as the router's is). The census verdict of
the role steps' launch reads changed (the two playlists, and K11's marks: its probe pinned mode 0 at launch), which is the
trial's own, and the report flags it as it flags the router trial's. The report's "Role panels" section has the checks, a
launch at a time; a failing launch is flagged; the driver exits 2.

**Not verified in the host** (W14: nothing here has run in the app): what a role panel shows between `loadView` and the
router's start hop (`waiting`, an empty band); [Turn On…] opening the preferences window at SimPlaylist's page; [Create].

## Trial kind styles

Phase 6's exit, "styles switch without re-detection" (`V2_PLAN.md` §3.3, `code-reviews/2026-11-05-v2/p6-design.md` Y1, Y4, Y10, Y11, Y14): a change
of a kLayout setting derives the rows again from the groups already in memory, reads no track and starts no detection, and a
round trip puts the panel back as it was. Not a timing matrix, though each step is timed.

```bash
M=./Scripts/measure_open_path.sh
A=~/Projects/Foobar2000-probe/components/<commit>.component
$M --styles --label <name> --dry-run
$M --styles --label <name> --component $A
$M --styles --first-visit --label <name>-first --component $A
```

**The launches.** `reset` (with `--component`'s build) and a first visiting launch, as the hit matrix's: both fixtures at their
deep anchors (8,000 and 40,000), a `quiet` first, then each visited and switched away from and back, so both have a layout file.
That launch marks the copy as the label's (`<label>.prime`), and a rerun with the same label carries on there. Then one launch
per fixture: `prepare-run` with both deep anchors and the other fixture active, then a `quiet` trial on the other fixture for
the host's own switch (D46), then the `styles` trial on this one. With `--first-visit` each of those two launches' `prepare-run`
adds `--no-layouts`, as the miss matrix's samples do, so the trial's switch is a first visit; the first visiting launch then only
warms the OS cache. With `--no-art-store` (G1) each of the two adds `--no-art-store`, so the covers its Grid steps show are
fetched again: the cold Grid of `grid-art-design.md`. The first visiting launch keeps its store, which the next `prepare-run`
removes. `--art-slots` goes into every plan ("Art store"). Rows are `styles-10k` and `styles-50k`, or `first-10k` and
`first-50k`. Every check of a launch applies. The wait grows by 60 s a step. A crash or hang gets one retry, as anywhere.

**The plan.** The driver's `STYLES_STEPS` lists the steps: a name and the settings it writes, `key=<whole number>`, under the key
without `foo_simplaylist_mac.`, or from Y10 a width step, a name and `width=<points>` alone, or from Y11 an open step, a name
and `grid_open=1` alone, or from Y14 a preview step, a name and `preview=<choice>[,<choice>...]` with `commit=<choice>` after
it for the commit variant (choices are `kDisplayStyleChoices`' indices, 0 to 8: List's four header styles, Rows with and
without group headers, Grid small, medium and large). The driver refuses fewer than two, a malformed one, `width=` or `grid_open=` beside settings, a width or
open step that's first or last, a width of 0 or more than 4,000 points either way, a `grid_open` other than 1, and a last step
that doesn't put back what the first set, and a preview step that's first or last, malformed, or with a choice past 8. Later
commits add steps there, and the probe runs whatever the plan lists. Since Y14, eighteen: thirteen of kLayout settings, two
width steps, an open step and two preview steps.

| Step | Settings | What it shows |
|---|---|---|
| `list` | `header_display_style` 0, `display_style` 0, `rows_group_headers` 1, `grid_tile_size` 1 | List, headers above tracks: the round trip's first render. Its classes may be 0, if the panel already had these. The tile size is here (from Y10) so the first and last steps hold every style key |
| `preview` | preview 4, 7, 3 | The live style preview (Y14), pinned at a track in the middle of the view: Rows with group headers, Grid medium, List under the art, then the revert. The panel as it was, nothing written |
| `preview-commit` | preview 7, commit 0 | Grid medium, then List above tracks chosen, the first step's own List: its two keys written once, this panel's own `settings_applied` with classes 0, the panel as it began |
| `header2` | `header_display_style` 2 | List, inline headers |
| `header0` | `header_display_style` 0 | List, headers above tracks again |
| `rows-light` | `display_style` 1, `rows_group_headers` 1 | Rows with light group headers (Y4-Y5: List's renderer at Rows' metrics; since Y6 Rows' own draw), no column header and no group column |
| `rows-none` | `display_style` 1, `rows_group_headers` 0 | Rows with no group headers |
| `list` | `header_display_style` 0, `display_style` 0, `rows_group_headers` 1 | List again: Y4's round trip ended here |
| `grid-m` | `display_style` 2, `grid_tile_size` 1 | Grid, medium tiles (160 pt covers, 176 pt a column) |
| `grid-m-narrower` | width -200 | The panel 200 pt narrower: a column or two fewer at medium |
| `grid-m-wider` | width 200 | And back: as many columns as before |
| `grid-l` | `grid_tile_size` 2 | Grid, large tiles (200 pt) |
| `rows-light` | `display_style` 1, `rows_group_headers` 1 | Rows, between two Grid sizes |
| `grid-s` | `display_style` 2, `grid_tile_size` 0 | Grid, small tiles (120 pt) |
| `grid-s-open` | grid_open 1 | A click on the tile beside the anchor's in its tile row: its group opens under the row (Y11) |
| `list-open` | `display_style` 0 | List, the group kept for Grid: the same List as the last step's, as the open moved nothing |
| `grid-s-back` | `display_style` 2 | Grid again: the group still open, at the same anchor track |
| `list` | as the first | List again: the round trip's last render, against the first |

```json
{"kind": "styles", "label": "50k", "anchor": "deep", "visit": "styles|first", "expect": "hit|miss", "expect_art": "any",
 "name": "probe 50k", "anchor_seed": 40000,
 "steps": [{"name": "list", "settings": {"header_display_style": 0, "display_style": 0, "rows_group_headers": 1, "grid_tile_size": 1}},
           {"name": "preview", "preview": [4, 7, 3]}, {"name": "preview-commit", "preview": [7], "commit": 0},
           {"name": "header2", "settings": {"header_display_style": 2}}, {"name": "header0", "settings": {"header_display_style": 0}},
           {"name": "rows-light", "settings": {"display_style": 1, "rows_group_headers": 1}},
           {"name": "rows-none", "settings": {"display_style": 1, "rows_group_headers": 0}},
           {"name": "list", "settings": {"header_display_style": 0, "display_style": 0, "rows_group_headers": 1}},
           {"name": "grid-m", "settings": {"display_style": 2, "grid_tile_size": 1}},
           {"name": "grid-m-narrower", "width": -200}, {"name": "grid-m-wider", "width": 200},
           {"name": "grid-l", "settings": {"grid_tile_size": 2}},
           {"name": "rows-light", "settings": {"display_style": 1, "rows_group_headers": 1}},
           {"name": "grid-s", "settings": {"display_style": 2, "grid_tile_size": 0}},
           {"name": "grid-s-open", "grid_open": 1}, {"name": "list-open", "settings": {"display_style": 0}},
           {"name": "grid-s-back", "settings": {"display_style": 2}},
           {"name": "list", "settings": {"header_display_style": 0, "display_style": 0, "rows_group_headers": 1, "grid_tile_size": 1}}]}
```

The overlay holds the style keys from the first step on, so the run-wide pin (D183) doesn't answer them in this trial.

**Width steps** (Y10). A step `{"name": ..., "width": <points>}`, a whole number of points, not 0, at most 4,000 either way, with
no settings (the probe refuses anything else, `bad_steps`). It changes the width of the panel's scroll view by that many points
in its own superview, the panel's root (`stylesSetScrollWidth`): the clip's width changes by the step and reaches the view
through the clip's frame change, `-clipFrameDidChange:`, which a live resize also comes through. The window and the host's
frame for the panel stay as they were: a window's change would be split among the layout's panels by the host, and the
panel's root is the host's to lay out. The narrower step comes first, so the panel never reaches past the window. A settings
step that shows or hides the column header lays the header and the scroll view out again (`layoutHeaderAndScrollView`, the
root's width), which would put a width step's change back; the plan's two width steps cancel before any, and a trial that
ends with the scroll view's width not its root's after a width step puts it back itself (`# styles_width restored=1
points=`). A width step posts nothing, so it waits for no `settings_applied` (`StylesStepProgress::widthStep`, with a table
test), and for a draw only if the clip's width changed; the rest of settled is a settings step's. Before it, the probe reads
the clip's width, Grid's column count and the anchor's track (`-probeAnchorIndex:offset:`, the view's capture: the hint, else
the first item at or below the top), and the top of the item that track draws in, from the viewport's top
(`stylesItemY`: `-rectForRow:` of its row, the tile row in Grid); after it settles, the same item's top again.

**Open steps** (Y11). A step `{"name": ..., "grid_open": 1}`, with no settings and no width (the probe refuses anything else,
`bad_steps`). Before it, the probe reads Grid's open group (`-probeGridOpenStart`, by its first track, -1 for none), the
document's height, the anchor's track and its item's top as a width step does. Then it clicks the tile of a detected group
beside the anchor's in its tile row (`-probeGridGroupStartBeside:`: the next, or at the row's end the one before; one column,
the next row's) as a plain click's mouse-up does (`-probeGridToggleGroupAt:`, the view's own toggle): the group opens under
that row, the tile row keeps its screen y, and, the block below the anchor's row, neither the viewport's top nor the anchor's
item moves, so the view keeps its hint (`p6-design.md` §2.4) and the next capture is the anchor as it was. The click doesn't
touch the selection. Not the anchor's own group, whose tracks would move the anchor's item into the block: the List step
after it would then land elsewhere, and so would the round trip's last render. It posts nothing, so it waits for no
`settings_applied` (`StylesStepProgress::openStep`, with a table test), and for a draw only if the view took the click
(`# styles_error step= no_open target=` if it didn't). Every step's line has Grid's open group, which the view keeps in any
style: the `list-open` step after it shows it kept, and `grid-s-back` shows it still open. The plan's sandbox panel (1,013 x
800 pt in Grid) holds a small tile row and a group's block under the anchor's row with no scroll; an open whose block ends
below the view would scroll (as far as keeps the clicked tile row in view) and fail the anchor check.

**Preview steps** (Y14). A step `{"name": ..., "preview": [<choice>, ...]}`, with `"commit": <choice>` for the commit variant,
and no settings, width or `grid_open` (the probe refuses anything else, `bad_steps`). The live style preview as the Display
Style menu drives it, with no menu and no delay (`stylesStartPreviewStep`): the panel rendered first, for the step's own round
trip, then a session pinned at the track in the middle of the view (`probeTrackInView`), as a right-click on it pins it
(`-probeStylePreviewBegin:`); the selection is left alone, so the trial's own round trip still compares. Each choice in turn
(`-probeStylePreviewChoice:`, what a highlight resting on it does), then the end (`-probeStylePreviewEnd:`): a revert, or the
commit, which shows the choice if it isn't shown, writes its two keys and posts `SimPlaylistSettingsChangedNotification` as
the item's action does. Each part waits for a settled panel as a settings step does, with the preview's `style_preview` in
place of `settings_applied` (`StylesStepProgress::previewStep`, with a table test), and each choice's render is
`styles-<step>-<name>-c<choice>.png` (`# styles_preview_png`). The step's line then has, besides every step's fields, what the
session did: its `style_preview` marks, their classes, the parts that settled, the component's config writes and their keys
(counted through the overlay's write hooks, `noteConfigWrite`; the probe's own writes go to the overlay directly and aren't
counted), the panel after the end against the panel before the session, outside the scrollers, and whether a session is
still under way. The plan's two leave the panel at the first step's List, so every step after them runs as before.

**The trial** (`OpenPathProbe.mm`, "Trial kind styles"):

1. Refuses steps that aren't each a dictionary with a non-empty `settings` dictionary, a width step or an open step (`bad_steps`),
   a playlist it can't find, and one already active (`already_active`): the switch is what opens it. `trial_begin` as a timed
   trial's.
2. Switches to the playlist as a switch trial does, and waits for it to settle (`isSettled`, 60 s). `# styles_open`: how that ended,
   how long it took, its `rebuilds` and jobs, its reads, and where the view is.
3. Each step: the config overlay on, and on to the end of the process, so no write of the panel's reaches `config.sqlite` from then
   on; the step's settings written to it (numbers as ints, strings as strings); `SimPlaylistSettingsChangedNotification` posted, the
   path the preferences page takes. Then a wait for **settled** (`isStylesStepSettled`, with a table test): the panel's
   `settings_applied`, a draw since the post if those settings changed anything (its classes aren't 0), no rebuild still detecting
   and no job of the panel's out, every cover in view answered and drawn, no art size still holding (`ArtSizeHold`) and no stale plan,
   then 300 ms with no draw, from the last draw since the post or from the post. A step that hasn't settled in 60 s goes on, and its
   line says `settle=timeout`.
4. After each step: `# styles_step`, with where the render below has the scroll view's scrollers, then the panel's root rendered
   offscreen at 2x into a cleared bitmap, as a shot is (`renderPanelOffscreen`, `cacheDisplayInRect:`), written as
   `styles-<step>-<name>.png` next to the plan (`# styles_png`). It shows the library and stays in the launch's folder. The render
   comes after the line, and neither is in the step's times.
5. At the end, `trial_end`: `round_trip_equal`, the first step's render against the last step's, byte for byte outside both
   renders' scroller rects (`diffRendersOutside`, with a table test), and `anchor_back`, the first step's top track and offset
   against the last step's, the same track within 0.01 pt (`stylesAnchorBack`, with a table test). Both are 0 unless every step
   ran. The scrollers are left out because AppKit draws an overlay scroller's knob as its fade stands when the render is taken,
   which no step decides: at the P6-A tip a first-visit run on 10k failed on 711 px in a 16x48 px patch at the knob, channels at
   most 2 apart, with the list's pixels the same (D187). The PNG files and the classic shots are rendered as before: only this
   comparison changed. What differs inside the scrollers is counted apart, for the record. The knob was also the renders'
   only sign of the List document's height and scroll extent, so from Y4's fix each step's line records the view's document
   height and the clip's (`doc_h`, `clip_h`), and the verdict holds the first and last steps' `doc_h` to each other in its
   place.

```
# trial_begin    <t_ns>  index= kind=styles label= anchor=deep visit=styles|first expect=hit|miss expect_art=any target= items= resolved_by=  loadavg=
# styles_open    <t_ns>  index= settle=ok|timeout waited_ms= rebuilds= jobs= query_called= top_index= top_offset=
# styles_step    <t_ns>  index= step= name= settle=ok|timeout waited_ms= classes= applied= rebuilds= jobs= query_called= sync= dur_walk=
                         apply_ms= first_draw_ms= art_settled_ms= draws= top_index= top_offset= art_bucket= style=
                         scroller_v_px=<x,y,w,h>|- scroller_h_px=<x,y,w,h>|- doc_h=<pt>|- clip_h=<pt>|-
                         kind=settings|width|open applies= asked_style= clip_w=<pt>|- columns=
                         grid_tiles_wanted=<n>|- grid_tiles_visible=<n>|- grid_wanted_bytes=<n>|- grid_open=
                         [width_pt= clip_w_before=<pt>|- columns_before= anchor_index= anchor_y_before=<pt>|- anchor_y_after=<pt>|-]
                         [open_target= toggled=0|1 grid_open_before= doc_h_before=<pt>|- anchor_index= anchor_y_before=<pt>|- anchor_y_after=<pt>|-]
                         [preview_choices=<n,...> commit=<n>|-1 pin_index= previews= preview_classes= parts_settled= parts=
                          config_writes= keys_written=<keys>|- preview_equal=0|1 preview_diff_px=<n>|- preview_scroller_diff_px=<n>|- previewing_after=0|1]
# styles_preview_png <t_ns> status=ok file=styles-<step>-<name>-c<choice>.png w= h= | status=failed reason=no_render|no_file
# styles_png     <t_ns>  status=ok file=styles-<step>-<name>.png w= h= | status=failed reason=no_render|no_file
# styles_error   <t_ns>  step= bad_setting key= | step= no_width points= | step= no_open target=
# styles_width   <t_ns>  restored=1 points=
# trial_end      <t_ns>  index= kind=styles status=ok|timeout|open_timeout|error elapsed_ms= steps= planned= timeouts= rebuilds= jobs=
                         query_called= round_trip_equal=0|1 anchor_back=0|1 first_top= first_offset= last_top= last_offset= active_ok= anchor_ok= anchor_index= anchor_offset=
                         round_trip_diff_px=<n>|- round_trip_scroller_diff_px=<n>|-
```

| Field | What |
|---|---|
| `classes` | What the step's `settings_applied` marks said, ORed: `SimPlaylistSettings.h`'s kAppearance 1, kLayout 2, kGrouping 4. 0 for settings the panel already had |
| `applied` | `settings_applied` marks since the post |
| `rebuilds` | Opens of the list and detection jobs started: `rebuild_b` (`PlaylistViewportSession::open`, every open: a switch, a kGrouping change's redetect, an edit planned Redetect, a refresh that opens the list again) plus `job_compile_b` (`GroupDetectionService::detectAsync`, every detection job's start). Never a derive. Not an edit's refresh that doesn't open the list: since S20 `PlaylistViewportSession::applyEdits` moves a window, reads a span or puts up flat rows through `commitEditedLayout` and `applyRawLayout` with no `rebuild_b`, and a span read on main (`detectSpanNow`, `delta_span_inline` or a lookup's) has no `job_compile_b`. The verdict reads those from the events instead (below). The counter is `StylesCounts::rebuilds` |
| `jobs`, `query_called`, `sync`, `dur_walk` | `job_compile_b` marks, tracks read (`query_called`), every `sync*_b` mark (`sync_b`, `sync_handles_b`, `sync_build_b` and the rest) and `dur_walk_b` marks |
| `apply_ms` | The `apply` spans' time: `PanelSide::push`, the derive, the model and the rows |
| `first_draw_ms`, `art_settled_ms` | From the post to the end of the panel's first draw, and to the end of the last draw before it settled, which put the last cover in view on screen; `-` with no draw |
| `draws` | Draws since the post |
| `top_index`, `top_offset` | The top track and its offset once settled, as `PanelAccess` gives them |
| `art_bucket` | The pixels the panel asks its covers for (`artPixels`), as in a shot |
| `style` | The settings' display style as the panel's view took it (`-probeDisplayStyle`, from `SimPlaylistSettings::displayStyle` through `DisplayStyle.h`'s accept): 0 List, 1 Rows, 2 Grid, -1 with no view. Until Y3 it was the configStore key `display_style` as the probe read it, absent 0 |
| `scroller_v_px`, `scroller_h_px` | The scroll view's vertical and horizontal scrollers in the step's render, `x,y,w,h` in pixels from its top left, grown to whole pixels; `-` for a scroller that's hidden (`autohidesScrollers`) or a panel with no render. From Y4 |
| `doc_h`, `clip_h` | The view's document height (its frame's) and the clip's (`viewportHeight`), in points once the step settled; the two apart are its scroll extent. `-` with no view, or for the clip with no scroll view. What the scrollers' pixels showed before the round trip left them out. From Y4's fix |
| `kind` | `settings`, `width` for a width step, or from Y11 `open` for an open step. From Y10; a line without it is a settings step's |
| `applies` | `apply_b` marks since the post: apply spans begun, each a derive (`PanelSide::push`). From Y10 |
| `asked_style` | The display style the plan's settings so far asked for, the last `display_style` a step wrote; -1 before one did. From Y10 |
| `clip_w`, `columns` | The clip's width in points once the step settled, and Grid's column count (`-probeGridColumns`: 0 outside Grid or with no groups). From Y10 |
| `grid_tiles_wanted`, `grid_tiles_visible`, `grid_wanted_bytes` | In Grid, the art window the view gives the plan (`-probeGridArtWanted:`): the detected tiles wanted, those in view, and the wanted bytes, tiles x the panel's decode pixels^2 x 4, against D175's 48 MiB (`kGridArtMaxBytes`). `-` outside Grid, with no groups or nothing in view. From Y10 |
| `width_pt`, `clip_w_before`, `columns_before`, `anchor_index`, `anchor_y_before`, `anchor_y_after` | A width step's: its points, the clip's width and Grid's columns before it, the anchor's track before it (-1 with none) and the top of that track's item from the viewport's top before it and once it settled (`-` with no such track) |
| `grid_open` | Grid's open group once the step settled, by its first track, -1 for none (`-probeGridOpenStart`): kept in any style, so List and Rows steps show it too. From Y11 |
| `open_target`, `toggled`, `grid_open_before`, `doc_h_before` | An open step's: the first track of the group beside the anchor's it clicked (-1 for none), whether the view took the click, the open group and the document's height before it; then `anchor_index`, `anchor_y_before` and `anchor_y_after` as a width step's. From Y11 |
| `preview_choices`, `commit`, `pin_index` | A preview step's: its choices, the choice its end commits (-1 for a revert), the track it pinned. From Y14 |
| `previews`, `preview_classes`, `parts_settled`, `parts` | Its `style_preview` marks (one a choice, one the end), their classes ORed, and its parts (the choices and the end) that settled out of all |
| `config_writes`, `keys_written` | The component's config writes from the step's start to its line, and their keys: none for a revert, the choice's two keys once for a commit |
| `preview_equal`, `preview_diff_px`, `preview_scroller_diff_px`, `previewing_after` | The panel after the end against the panel before the session began, the same outside both renders' scrollers, the pixels apart outside and inside them; whether a session is still under way |
| `steps`, `planned`, `timeouts` | Steps that ran, steps the plan listed, and steps that didn't settle |
| `rebuilds`, `jobs`, `query_called` on `trial_end` | The same, from just before the switch to the end, the open's included |
| `round_trip_diff_px`, `round_trip_scroller_diff_px` | Pixels of the first and last renders that differ outside every scroller rect of the two (which `round_trip_equal` holds to 0), and inside one; `-` when the two weren't compared (a render missing, or another size). From Y4 |

The counts come from `mark()` while the trial runs (`g_stylesCounting`), from its start to its end: no other trial turns that on,
so none pays for it.

**The verdict** (`probe_report.py`, "Styles", and `--styles-verdict <folder>` for one launch, which the driver prints and exits 2
on): pass only if every check passes and the trial ended `ok`.

| Check | Goes by |
|---|---|
| The list opened and settled before the first step | `# styles_open` with `settle=ok` |
| The plan's list was the active one at the end | `trial_end`'s `active_ok=1`. The driver's `check_trials` stops on `active_ok=0` for a switch trial only |
| The open landed at the seeded anchor | `anchor_ok=1` (the panel's saved anchor is the plan's `anchor_seed`), and `# styles_open`'s `top_index` and `top_offset` at `trial_end`'s `anchor_index` and `anchor_offset` by the timing trials' rule, `at_anchor`: the same track, the offset within `ANCHOR_TOLERANCE_PX` (1 px), as a timed trial's paint must be or it's "never at the anchor" |
| The switch's open was the cache case its plan says | The first `cache_e` after the first `rebuild_b` from `switch_req` on (`open_cache`, which the timing tables' cache column goes by too): `a=1`, a hit, for `expect=hit` (a layout file), anything else a miss, for `expect=miss` (`--first-visit`). Without it a first visit's one job could be a hit's and a step's |
| Every step applied its settings and settled | `planned` steps ran, each with `settle=ok` and a `settings_applied`, and the trial ended `ok` |
| No step's change is outside kLayout | Every step's `classes` has no bit but 2 |
| Every step after the first changed the layout | Every step's but the first's `classes` is 2: a step that changes nothing proves nothing about a switch, and the first may find its settings already there |
| No step opened the list again or started a detection job | Every step's `rebuilds` is 0 |
| No step read a track | Every step's `query_called` is 0 |
| No step had a job, sync or dur_walk event | Every step's `jobs`, `sync` and `dur_walk` are 0 |
| No edit or span read reached the list from the switch to the end | No begin of a span named `delta*` (`applyEdits`' `delta` and the spans in it, on every flush with an edit to the list on screen, whatever its `DeltaPath`; `delta_handles`, the list taken again for an edit or a lookup), `span_sync` (a span read on main) or `span_bg` (one off main) from `switch_req` to `trial_end` (`is_refresh_mark`). A style switch edits nothing and detects nothing again, and none of these is a `rebuild_b` |
| The first and last steps' renders are the same | `round_trip_equal=1`, and `round_trip_diff_px` 0 where the line has it (a probe from before Y4 compared every byte and has no count) |
| The first and last steps' documents are the same height | Every planned step ran, and the first and last steps' `doc_h` are within 0.5 pt (`STYLES_HEIGHT_TOLERANCE_PT`): both are List with the same settings, so the same rows. In the scrollers' place, which the renders leave out. A probe from before Y4 has no `doc_h` and passes, since its round trip compared every byte, the scrollers' too; one from Y4 until its fix left them out with no `doc_h` and fails, as nothing held the height |
| The view came back to the same track and offset | `anchor_back=1` |
| Every step drew in the style its settings asked for | Every step whose `asked_style` isn't -1 has that `style`: a Grid step a build from before Y9 draws in List would pass every other check. A probe from before Y10 has no `asked_style` and passes |
| Every step's line has the fields its kind needs | Every line with a `kind` (Y10 on) has `kind`, `applies`, `asked_style`, `clip_w`, `columns` and the three `grid_` art fields, a width step's line its width fields and an open step's its open fields, the anchor's three each; and a Grid step with tiles in view and an `art_bucket` has `grid_wanted_bytes` of at least those tiles x `art_bucket`^2 x 4, as the wanted tiles hold the visible ones (D175). Until Y10's fix the probe built a width or open step's fields and the art window in 64 bytes (`formatted`), so each was cut at 63 characters: the anchor's fields gone, the bytes their first two digits, and the anchor checks failed on "track -'s item - pt". A probe from before Y10 has no `kind` and passes |
| Each width step changed Grid's column count | Width steps only: each has `columns_before` and `columns` above 0 and apart. At medium tiles a column is 176 pt, so 200 pt crosses at least one threshold |
| Each width step kept its anchor's tile row where it was | Width steps only: each has an `anchor_index`, and its `anchor_y_after` within 1 pt (`STYLES_WIDTH_ANCHOR_PT`) of its `anchor_y_before`: the view scrolls the anchor's item back to its screen y when the columns change (D176, §2.4) |
| No width step applied settings, derived the rows or opened the list | Width steps only: each has `classes`, `applied`, `applies` and `rebuilds` 0. Grid takes a width inside the view, and the session never sees it (D176) |
| Each open step opened a group in Grid | Open steps only: each drew in Grid (`style` 2), clicked a group (`toggled=1`, `open_target` 0 or more) with none open before it (`grid_open_before` -1), that group open after it (`grid_open` = `open_target`), and its `doc_h` above `doc_h_before`: the block |
| Each open step kept its anchor where it was | Open steps only: each has an `anchor_index`, its `top_index` once settled is that track, and its `anchor_y_after` within 1 pt of its `anchor_y_before` (the view kept its hint, §2.4) |
| No open step applied settings, derived the rows or opened the list | Open steps only: each has `classes`, `applied`, `applies` and `rebuilds` 0: no push. Grid opens a group inside the view (D176) |
| The open group stayed open across another style and back to Grid, at the same anchor track | Open steps only: the first later step in Grid after a step in another style has the open step's `grid_open` and its `top_index`. Fails with no such step. The push each style switch makes keeps the group, as a detected group still starts there (§2.4). The offset may differ by up to the column header's height: Grid to List and back re-bases the anchor (D177) |
| Each preview step came back as it was, with nothing stored | Revert preview steps only (Y14): each settled, with a `style_preview` for each part and every part settled; `preview_equal=1` and `preview_diff_px` 0; `config_writes` 0; `applied` and `classes` 0; no rebuild, read, job, sync or dur_walk; no session after it |
| Each committed preview stored its choice once and applied nothing more | Commit preview steps only (Y14): `keys_written` is `display_style` and the choice's own option's key, once each (`config_writes` 2); one `settings_applied`, classes 0: this panel already showed the choice; every part settled; no rebuild, read, job, sync or dur_walk; no session after it |
| One detection job in the whole trial, the first visit's | `--first-visit` only: `trial_end`'s `jobs` is 1, the switch's continuation |

A width, open or preview step is held to the checks of every step but two: "Every step applied its settings and settled"
takes it as settled with no `settings_applied` of its own, and "Every step after the first changed the layout" leaves it out,
as its own check holds it.

A styles launch's plan also has a `rows_columns` (S44): Duration, drawn as with nothing stored, and an entry that can't be read,
which any ordinary load copies to `rows_columns.corrupt`. So the revert step, whose first choice is Rows, fails on its
`config_writes` if a preview loads Rows' columns other than read-only. The first Rows step after it makes the copy. The document
names its launch's row, as a copy already there isn't written again.

**Grid's art** (Y10, report only): the section lists each Grid step (`style` 2) with its columns, tiles in view and wanted, the
art bucket, the wanted MiB and post to art settled, then the most any step wanted against the 48 MiB cap, and the covers in
view after each switch to or within Grid, post to art settled of the Grid settings steps. A width step's row is in a table of
its own, with the clip, the columns, the anchor's item before and after, and its `settings_applied`, apply spans and rebuilds.
An open step (Y11) is left out of the covers after a switch, and has a table of its own: the group clicked, the open group and
the document's height before and after, the anchor's item before and after, and its `settings_applied`, apply spans and
rebuilds.

The report's section has a table of checks per launch, the renders, and a table of every step's record. A failed check is under
Flags too.

**How long.** About 2 minutes a launch, not measured yet: the reset and the first visiting launch, startup and the quiet, the
switch, a step of a second or more each (sixteen from Y11, eighteen from Y14, a preview step a part of a second or more
each), the renders and their PNGs, the plan's end waiting for art loads (up to 60 s), the quit. The driver's wait grows by
60 s a step, so 1,080 s on top for Y14's eighteen.

**Verified in the host** at the batch tips (decisions.md D187, D191, D195, D196). `header_display_style` 0 to 2 and back comes
back to the same render and track (P6-A). Overlay scrollers do show in a render of the real panel: at P6-A a knob's fade state
differed (D187), so the round trip leaves the scroller rects out. The width steps reach the view through the scroll view's
frame change and keep the anchor's item (4, 3, then 4 columns, the item at 28.00 pt before and after); the open step opens the
group beside the anchor's with no scroll in the sandbox panel, and the view keeps its hint; the round trip through Rows and
Grid comes back to the same track and offset with the same document height, on 10k and 50k, with a layout file and on a first
visit (P6-C, 92f9131). **Not verified in the host:** whether a legacy scroller showing or hiding on the way moves the clip's
width by other than a width step's points, and the preview steps (Y14), which the P6-D tip runs first. The step times are in
each run's report; phase 6's exit entry in `docs/DEVLOG.md` tabulates the P6-D tip's.

**An old build.** A probe from before Y10 refuses a plan with width steps, one from before Y11 a plan with open steps, and
one from before Y14 a plan with preview steps (`# trial_error ... reason=bad_steps`), and the driver stops with "a trial
couldn't run".

**An old build.** A probe from before this trial writes `# trial_error ... unknown_kind=styles`, and the driver stops with "a trial
couldn't run".

## Reference shots

Whether classic is unchanged, for the code the benchmark's checksum doesn't cover: `V2_PLAN.md` §4.1.
A set of PNGs of the panel, taken offscreen in one sandbox launch, and compared pixel by pixel with an
earlier set.

**Run in the host.** `cacheDisplayInRect:` draws this layer-backed hierarchy in a window that's never
shown: shots have been captured and compared at batch tips since before the art batch's gates (decisions.md
from D67 on), and at every phase 4 batch tip that could change what's drawn the set was 29 of 29 the same as
`s18-tip`, primed, stable (D139, D141, D145, D147, D149). A shot of one colour would still say a draw
failed: its status is `blank`, and D22's fallback is `screencapture -l`. The scripts also pass against a
fake tree and generated images (`--self-test`).

### Running it

From the component directory, with the probe build up to date and nothing else building:

```bash
C=./Scripts/capture_refshots.sh
R=~/Projects/Foobar2000-probe/refshots
$C --list                                     # the shots
$C --label baseline --dry-run                 # what it would do; starts nothing
$C --label baseline --stability               # the gate: two launches, compared
$C --label tip-abc1234 --prime                # and a pass with covers from the art store: 2 launches

# On a batch's tip:
$C --label tip-abc1234
./Scripts/compare_shots.sh $R/baseline $R/tip-abc1234 $R/tip-abc1234/diff

# On a difference, to find the commit (D20). --only keeps it to the shots that differ:
$C bisect --ref baseline --good <last commit that matched> --bad <tip> --only <shot,shot>
```

Bisect captures only shots the reference has, by its `manifest.tsv`. Without `--only`, against a reference from before
shots were added to its set (a styles set from before Y10 or Y11), it takes the set's shots the manifest names, as if
given as `--only`, and prints which it left out: the comparison (`--subset`) would count the others as extra and stop at
the first capture. `--only` naming a shot the reference hasn't is refused before anything starts.

Agents don't launch anything. They run `./Scripts/build_probe.sh --archive` after each commit that
could change what's drawn, and `./Scripts/compare_shots.sh --self-test` if they touch the tooling.

A capture starts from a reset, so its covers are all fetched and the store is empty. `--prime` adds a pass
as `<label>.primed`, on a fresh run copy that keeps only the art store (`reset --keep-art-store`), so covers
come from the store and everything else is as it was for the first pass. A reset that fails on the way leaves the store in
`art-store.keep` under the probe root, and the next `--keep-art-store` takes it from there; a plain reset removes it. A plain second launch on the same copy
wouldn't compare: a shot's `saved` is what the copy opens with, and the first pass moved that. It compares the
two with tolerance 0 and no mask, as a hit has to show what a miss shows, and exits 2 if they differ.

The stability gate has to pass first: two captures of one build, every shot the same. It writes
`STABLE` into the set, or `unstable.txt`, which comparisons then skip (D22). Bisect only reaches
archived commits, so it names the first archived commit that differs and how many unarchived ones lie
before it. It assumes a difference stays once it has come. Its sets are named by commit and by a hash of the
shots' plan, so a rerun reuses a set of the same shots and no other. A set is never overwritten.

### The set

29 shots, named `<playlist>-<position>-<variant>`. `cached` and `p4` are `guid_cached` and `guid_p4`:
a playlist on the cache-hit path and one on the large path. `saved` is the position the run copy
opened with, read once, before anything has switched.

| Shots | Count |
|---|---|
| `ungrouped` (a preset with an empty header pattern) and `style0` to `style3`, at `top` and `saved`, on both playlists | 20 |
| `defaults`: art 64, group column 80, style 0, on `p4` at `top` and `saved` | 2 |
| `aqua-style0`, `aqua-style2`: light appearance, on `cached` at `saved` | 2 |
| `glass-style2`: on `cached` at `saved` | 1 |
| `selection`: 5 tracks, through the host. `playing`: a fake playing index, since the guard allows no playback. `queue`: an entry, through the host, with the queue column in the shot's columns. All style 0, on `cached` at `saved` | 3 |
| `hidesingleoff`: single subgroups shown, at `subgroup`, the first subgroup in the list, on `guid_subgroups` | 1 |

`capture_refshots.sh` holds the list. The same shots with layout parameters are a shell set (below).

### Shell sets

The classic shots, with the layout parameters a layout line (`simplaylist jl_host=shell jl_slot=main`) or the shell
would hand the panel at instantiate. The phase 5 batch tips capture them as:

```bash
SHELL_SHOTS=cached-saved-style0,cached-saved-style1,cached-saved-style2,cached-saved-style3,p4-saved-defaults,cached-saved-aqua-style0,cached-saved-glass-style2,cached-saved-selection,cached-saved-playing,cached-saved-queue
$C --label p5-1-shell --stability --params jl_host=shell,jl_slot=main --only $SHELL_SHOTS
./Scripts/compare_shots.sh $R/<classic label> $R/p5-1-shell $R/p5-1-shell/diff --subset
$C --identity --params jl_host=shell,jl_slot=main --only $SHELL_SHOTS   # what bisect names its sets by
```

- **`--params k=v[,k=v]`.** Keys are `jl_` and lowercase letters, values letters, digits and `_:{}.-`, each key
  once. Anything else is refused before anything starts. They go into the shots trial as `panel_params`, and into the
  set's `provenance.txt` as `params <k=v,...>`.
- **In the probe.** `startShots` hands `panel_params` to `-initWithParameters:` (anything that isn't a dictionary is
  nil, as a classic panel gets), the path `instantiate` takes in `Main.mm`. `# shots host_params=<describe>` says
  what the controller made of them, in `PanelHostParams.h`'s form: `host_params=shell=1 slot=main chrome=full
  bind=active`. A classic set's line says `shell=0 slot=- chrome=full bind=active`.
- **Names.** A shell set keeps the classic names, so `compare_shots.sh --subset` compares it with a classic set and
  later with earlier shell sets. Until a commit changes what the shell looks like on purpose, every shot is `same`.
  At F1 nothing reads the params.
- **Identity.** Without `--params` it is the hash of the shots alone, exactly as before `--params` existed, so the
  classic sets' names, bisect's reuse and the manifests don't change. With them it is the hash of
  `{"panel_params": ..., "shots": ...}`, so a shell set's bisect never reuses a classic capture, or the other way.
- **Bisect** takes the params from the ref set's `provenance.txt`, checked as `--params` would check them, and takes
  no `--params` of its own.

### Styles sets

The display styles' own shots (D183): `--set styles`. The classic set stays List's 29 and is the default, so
`--set classic` and no `--set` are the same set, with the same identity. Rows' 9 came at Y7; Grid's 9 join at Y10, after
Rows', so Rows' shots run as before them; Y11 adds `cached-saved-grid-open` last, so the 18 before it run as before it. A
styles set from Y10 on is re-baselined, and its Rows shots are compared with a set from before Y10 by name, with
`compare_shots.sh --only` and the older set's names: `--subset` is the other way round (the new set holds only some of the
shots), and without either Grid's 9 are extra, exit 2. A Y11 set against Y10's goes the same way: `--only` with Y10's 18
names.

```bash
$C --list --set styles
$C --label p6-b-styles --set styles --stability --prime     # the first baseline: three launches, both comparisons
$C --label p6-c-styles --set styles --stability --prime     # Y10's baseline, Rows and Grid
./Scripts/compare_shots.sh $R/p6-b-styles $R/p6-c-styles $R/p6-c-styles/diff-rows \
    --only "$(awk -F'\t' 'NR > 1 { print $1 }' $R/p6-b-styles/manifest.tsv | paste -sd, -)"   # Rows' 9 against Y7's
./Scripts/compare_shots.sh $R/p6-c-styles $R/<later styles label> $R/<later styles label>/diff
$C --identity --set styles                                  # what bisect names its sets by
```

| Shot | Settings over the base | State |
|---|---|---|
| `cached-saved-rows-light` | Rows, light group headers | |
| `cached-saved-rows-none` | Rows, no group headers | |
| `cached-top-rows-light` | Rows, light | |
| `p4-saved-rows-light` | Rows, light | |
| `cached-saved-rows-ungrouped` | Rows, light, the classic ungrouped preset | |
| `cached-saved-rows-selection` | Rows, light | 5 tracks selected, as `selection` |
| `cached-saved-rows-playing` | Rows, light | a fake playing index, as `playing` |
| `cached-saved-rows-aqua` | Rows, light | light appearance |
| `cached-saved-rows-glass` | Rows, light, `glass_background` 1 | |
| `cached-saved-grid-m` | Grid, medium tiles (160 pt covers) | |
| `cached-top-grid-m` | Grid, medium | |
| `cached-saved-grid-s` | Grid, small tiles (120 pt) | |
| `cached-saved-grid-l` | Grid, large tiles (200 pt) | |
| `p4-saved-grid-m` | Grid, medium | |
| `cached-saved-grid-ungrouped` | Grid, medium, the classic ungrouped preset: every track a List row, no tiles | |
| `cached-saved-grid-selection` | Grid, medium | 5 tracks selected, as `selection`: a ring round each of their tiles |
| `cached-saved-grid-playing` | Grid, medium | a fake playing index, as `playing`: a play badge on its group's tile |
| `cached-saved-grid-aqua` | Grid, medium | light appearance |
| `cached-saved-grid-open` | Grid, medium | the first track in view's group open under its row of tiles (`grid_open`, Y11): the band, the header row and the group's tracks as List's rows |

- **Settings.** The classic `base_settings` (`glass_background` 0, `display_style` 0), and each shot's own settings: Rows'
  `display_style` 1, `rows_group_headers` 1 or 0 and `header_display_style` 0; Grid's `display_style` 2, `grid_tile_size`
  0, 1 or 2, `rows_group_headers` 1 and `header_display_style` 0. The style keys go in the shot's settings, in
  the overlay, which a pinned key gives way to: the plan's `pin_settings` is one value for the whole run, and the base's
  `display_style` 0 in the overlay would win over it anyway. The header style is there although Rows draws none of it, so
  the profile's can't change what the derive is given. Playlists, positions and states are the classic shots', with
  `rows-` or `grid-` in front of the variant. A Grid shot's position is the saved anchor applied in Grid, so the anchor's
  track's tile row is at the top; its selection and playing row count from the first track in view, as Rows' do.
- **`grid_open={"offset": n}`** (Y11), a state like `select`: once the position is applied, the probe clicks the tile of the
  group holding the track `n` after the first in view, as a plain click's mouse-up does (`-probeGridToggleGroupAt:`): that
  group opens under its row of tiles, which keeps its screen y (or, with a block that would end below the view, scrolls up as
  far as keeps that row in view). It refuses with `bad_grid_open` outside Grid, for an estimated group, or with a group already
  open. The shot's end clicks it closed again, so the next shot starts with none.
- **Identity.** The hash of `{"set": "styles", "shots": ...}`, with `panel_params` beside them under `--params`, so no
  styles set's name is ever a classic set's. On this machine's `local.conf` it was `7f8d6640f2b6` at Y7 (Rows' 9),
  `62c82b4ecdf9` at Y10 (18) and is `47bf50e3c049` from Y11 (19); `--identity --set styles --only <Rows' 9>` still prints
  `7f8d6640f2b6` and `--only <the 18 before grid-open>` `62c82b4ecdf9`, as each commit's shots changed none before them.
  The classic identity is still `1fb6b587a552`. All depend on `local.conf`, as the shots carry the playlists' GUIDs.
- **Provenance.** A styles set's `provenance.txt` has `set styles`; a classic set's has no `set` line, as every set from
  before sets. Bisect takes the set from the ref's provenance, as it takes the params, and takes no `--set`. Against a
  styles reference from before Y10 or Y11 it bisects with the shots that reference has (its manifest), by itself.
- **Comparing.** `compare_shots.sh` goes by name and reads the manifest's fields by the header's names, so a styles set
  compares with a styles set as a classic one does. Against a classic set every shot is missing or extra, exit 2. Against
  a styles set from before Y10, `--only` with that set's names, as above.
- **The manifest's `style`** is the view's (`-probeDisplayStyle`): 1 in every Rows shot, 2 in every Grid shot. A 0 there is
  a shot that drew List, as the loader reads a style it doesn't accept yet (a build from before Y9 for Grid).
- **The manifest's `grid_open`** (Y11, the last column) is Grid's open group when the shot was taken, by its first track
  (`-probeGridOpenStart`): -1 in every shot but `cached-saved-grid-open`, which has its group's first track. Empty in a set
  from a probe before Y11.
- **Grid's art rects** (`.art.tsv`) are the tiles' cover rects as the draw notes them, one a tile, so `--masked` leaves out
  each cover.

### The columns set

`--set columns` (K3, unified-search S44): one shot, `cached-saved-rows-columns`, Rows with light headers and the five columns of
`Scripts/fixtures/rows_columns_five.json` in its settings' `rows_columns`. It is for the eye: no reference holds it, and it is a
set of its own so that the styles set keeps its shots and its name. Its spec's `rows_drawn` is how many columns its rows must
draw, 5; another number drawn is the status `rows_columns`, and the shot isn't ok. The `# shot` line's `rows_columns=` is the
number drawn, in every set: 1 in Rows with nothing stored, -1 outside Rows.

```bash
$C --label k3-columns --set columns
```

### Roles sets

The band's states and the echo (p7-design W17, D224, D225): `--set roles`, 14 shots of one panel bound to the cached
playlist by `jl_bind=guid:{<guid_cached>}`, so it has a band above its column header and shows that playlist whichever is
active. The sandbox makes no role playlist and plays nothing (Browsing is pinned off, K2), so each shot sets what it shows
itself: the band through `-probeSetBandText:state:` (the state by the probe name `band=` uses, and the text that state says,
as the panel's own `-refreshBand` would show them, the button by its title), the echo row through `-probeSetEchoIndex:`, as
the playing shots set the playing row. The list under every band is the cached playlist's, not what that state would show
in the app (an empty list under "Browsing is off", say): the set is about the band's and the echo's drawing. The label is a
placeholder, "Test Album".

```bash
$C --list --set roles
$C --label p7-d-roles --set roles --stability     # two launches, compared: the gate
$C --identity --set roles                          # what bisect names its sets by
```

| Shot | Style, appearance | Band (state, text) | Echo |
|---|---|---|---|
| `cached-saved-band-name` | List | the panel's own: the playlist's name | |
| `cached-saved-band-browser` | List | `browser`, the label: "Browser · Test Album" [Save] | |
| `cached-saved-band-browser-plain` | List | `browser`, none: "Browser" [Save] (K18's stale label) | |
| `cached-saved-band-nowplaying` | List | `nowplaying`: "Now Playing · Test Album" [Save] | |
| `cached-saved-band-playing-from` | List | `playing_from`: "Playing from Test Album" [Save] | |
| `cached-saved-band-saved` | List | `saved`: "Saved as Test Album" | |
| `cached-saved-band-not-found` | List | `not_found`: "Playlist not found" (a guid panel's playlist gone) | |
| `cached-saved-band-browsing-off` | List | `browsing_off`: "Browsing is off" [Turn On…] | |
| `cached-saved-band-browser-removed` | List | `browser_removed`: "Browser was removed" [Create] (a role missing) | |
| `cached-saved-band-aqua` | List, light | `browser`, the label | |
| `cached-saved-echo` | List | `browser`, the label | offset 8 |
| `cached-saved-echo-aqua` | List, light | `browser`, the label | offset 8 |
| `cached-saved-rows-echo` | Rows | `browser`, the label | offset 8 |
| `cached-saved-grid-echo` | Grid, medium tiles | `browser`, the label | offset 8: the outlined badge on its group's tile |

- **`band={"state": s, "text": t}`**, a state like `select`: once the position is applied, the band says state `s`
  (`Core/RoleBandText.h`'s probe names) with text `t`, [Save] on the states that have it. `bad_band` for a panel with no band
  or a name no state has. The shot's end reads the band again (`-refreshBand`), so the next shot starts with the panel's own.
- **`echo={"offset": n}`**, likewise: the view's `echoIndex` at the track `n` after the first in view, as `playing` sets the
  playing row; `bad_echo` past the end. The shot's end sets it back to -1.
- **The bound panel.** The trial's `panel_params` are `{"jl_bind": "guid:{<guid_cached>}"}`, from `local.conf` at run time,
  never in the repo. A bound shot panel shows its own playlist, so the trial switches nothing for it: a shot on any other
  playlist ends `bound_elsewhere` (`-probeFollowsActive`, `-probeShownPlaylistIndex`). `# shots host_params=` says
  `bind=guid`. The set takes no `--params`: its panel's are its own.
- **Settings.** Every style key in each shot, as the styles set's: `display_style` 0, 1 or 2, `rows_group_headers` 1,
  `grid_tile_size` 1, `header_display_style` 0.
- **Identity.** The hash of `{"set": "roles", "panel_params": ..., "shots": ...}`: `851bfd36b0aa` on this machine's
  `local.conf` at W17. The classic and styles identities are unchanged (`1fb6b587a552`, `47bf50e3c049`).
- **Provenance** has `set roles`, and no `params` line. Bisect takes the set from it, as for a styles set.
- **Comparing.** Against a classic or styles set every shot is missing or extra, exit 2: compare a roles set with a roles
  set. The manifest is the classic one: the band's state and the echo row aren't columns, and a shot whose band or echo
  couldn't be set isn't `ok`.

### What a shot does

`shots` is one trial, after the panel has drawn and gone quiet. The real panels are detached first
(`-probeDetachFromHost`): the shot panel is then the only one that rebuilds, the settled tests' counts
are its own, and the art cache holds only its art. They stay on screen as they were.

The shot panel is a real `SimPlaylistPanelController` in a borderless window at 1280 x 800 pt, never ordered
in and never first responder, so no focus ring, with its scrollers off, because their style is a system
preference and an overlay scroller's fade would be in the shot. It renders at 2x whatever the display, and
its covers are decoded for 2x as well (`-probeSetArtScale:`), or the art would depend on the display too. The
manifest's `art_bucket` is the size it asked for: since AF1 the exact pixels it draws at, 2 x points between 32 and 512, where a set
from before then has the bucket above that, which is why the name. `art_px` is the largest side of any cover it drew, which
can't be above `art_bucket`, and is below it only if every cover's source is.

Each shot says its whole state, so any subset can run alone. Each step waits for the one before:

1. **Layout** (`isShotLayoutSettled`, with table tests): after a change of playlist or settings, a
   rebuild has begun, the latest has signalled `groups_complete`, and a main-queue hop has let a
   deferred restore run. A settings change with no detection in it, which is any that doesn't change
   the groups, begins no rebuild: it ends with the panel's `settings_applied` instead. There is no
   draw in it, because nothing draws by itself in a window that's never shown.
2. **Position and state:** scroll, then set the selection, playing row or queue entry (and in a roles set the band and
   the echo row), then a hop for the host's callbacks.
3. **Art** (`isShotArtSettled`, with table tests): only a render asks for art, so it renders, waits
   while a key in view is waiting, and renders again, until no group in a render is still on the
   placeholder with nothing pending. Overscan isn't waited for: it draws nothing in the shot. A panel whose
   plan is stale counts as pending: it may be showing a cover at another size, which isn't a placeholder. So does
   a panel whose size is still holding (`ArtSizeHold`, 150 ms): it hasn't asked yet, and it draws what it has.
4. **Two renders**, 500 ms apart. They must match byte for byte, or the status is `unstable`.

Then the undo, and the `# shot` line. 60 s without settling is `layout_timeout` or `art_timeout`: a
timeout never settles a shot, and no capture script trusts one.

### Settings: the config overlay

There are two overlays, for two stores. The prefs overlay above is for `NSUserDefaults`. SimPlaylist's
settings are in `fb2k::configStore`, which it doesn't touch, so shots have their own: a `#if
SIMPLAYLIST_PROBE` hook in each of `ConfigHelper.h`'s four accessors, and `ConfigOverlay` in
`OpenPathProbeCore.h`, with table tests. While it's on, reads look in memory first and every write stays
there. That covers the shot panel's own writes too, such as its anchors, so nothing
reaches `config.sqlite`, not even the run copy's. It stays on until the process ends. Off, which is
every other trial, a config read pays for one relaxed atomic load and a function call, in a probe build
only, and from Y3 an int read also takes the overlay's lock to look among the pinned keys (below).

Settings come from the plan: numbers go in as ints and strings as strings, under the key without
`foo_simplaylist_mac.`. Base settings first, `glass_background=0` and `display_style=0`, otherwise the user's. Then
`SimPlaylistSettingsChangedNotification`, the path the preferences page takes, with
`SimPlaylistColumnsChangedNotification` first if `columns` or `rows_columns` (K3) changed.

**The style pin** (D183, from Y3). The sandbox clones the daily profile, so once the display style is tried there every
timing trial and classic shot would run in that style. So the three style keys, `display_style`, `rows_group_headers` and
`grid_tile_size`, are pinned for the whole run (and from Z1 `display_size`, Normal by default, p8-design L4: a row size
changed in the daily profile would otherwise move listops and the timings after a new clone; base holds Normal): `ConfigOverlay::pinInt`, set by the plan's `pin_settings` before any panel
reads its settings, List's values (0, 1, 1) by default (and from Z5 `welcome_seen`, 1 by default, "Welcome sheet"; a plan's
`null` unpins a key, `ConfigOverlay::unpinInt`, and the table is `applyPinSetting`, tested in "pin settings"). A pinned key answers its pinned value whether the overlay is on or
off, unless the overlay is on and holds the key itself, as a shot's or a styles step's settings do; a shot that drops the key
gets the pin back, not the real store. Writes go where they went: with the overlay off, to the real store, which the pinned
reads don't see. Table-tested in `OpenPathProbeCoreTests.cpp` ("config overlay pin"). `capture_refshots.sh`'s
`base_settings` has `display_style: 0` as well, outside the set's identity, so the classic sets keep their names. From Y7
`measure_open_path.sh --style` sets the pin for a whole run ("Display style" under Timing), and the styles set's shots set
the keys in their own settings ("Styles sets").

**Rows' columns** (K3, unified-search S44) are pinned too, by `ConfigOverlay::pinString`: `rows_columns` reads as nothing stored,
so Rows draws Duration alone whatever the daily profile chose, in every launch whose plan has no `rows_columns` of its own
("Plan file").

### Comparing

`Tests/PixelDiff.mm`, CoreGraphics and ImageIO only, built by `compare_shots.sh` into `build/tools`.
Both images are drawn into an sRGB RGBA8 premultiplied bitmap, so the file's colour space and alpha
encoding don't count. `--mask <file>` leaves out rects, for D7's sized art decode. That's the one commit
whose art pixels change on purpose: S26's comparison is masked, against the set before it, then its art gets
a look by eye and a new set is captured from it for what follows.

`compare_shots.sh <ref> <new> <diffdir>` goes by name, and writes `summary.tsv` and a `.diff.png` per
difference: differing pixels solid red, the rest of the reference at 25% opacity. Its header has the
verdicts and exit codes. `--masked` uses each shot's `<name>.art.tsv`, and art rects that moved count as
a difference, since the layout moved. `--only <shot,shot>` (Y10) compares those shots alone and no other either set
has, neither missing nor extra; each is held to both sets as without it, so one in neither is missing. It is how a set
with more shots than its reference is compared, as a styles set from Y10 on against one from before ("Styles sets").

**A retry isn't a diff (D20).** A pixel differs and a shot's `no_image` count differs between the sets:
the art didn't arrive in one of them. The same for a `perturbed` count, a metadb or playlist event during
the shot. A new shot whose status isn't `ok` is a retry whatever its pixels. A shot with the same
`no_image` in both isn't: that is an album with no art, and any other difference in it is real. A lost
mount is refused before the launch, and stops the capture storing anything after it.

**What `--masked` can't see in the pixels.** A cover that's gone keeps its rect, and what's drawn instead is
inside it, so no pixel that counts changes. So with no pixel differing, a shot whose `no_image`, `art` or
`loading` differs between the sets is a retry, with the counts printed under it. So is one in the new set
with `art_px` above `art_bucket`: a load is at most the size it's for, so that's a larger size standing in for one
that didn't come. A loss that repeats stays a retry, and never reads as `same`, so the same shot retrying
twice is a bug to find rather than a capture to repeat. A set with no manifest, or without one of the three
counts, is an error. A wrong cover, and a smaller size standing in, still show only to the look by eye:
`art_px` is the shot's largest, and a small source stays small.

The same goes for a reference shot's status: a shot from a set captured without `--stability` may be
`art_timeout` or `blank`, and what differs from it proves nothing. A failed capture can leave a manifest
line and no image, so under `--subset` only a shot with neither counts as not asked for. A comparison
that finds nothing to compare is an error, or bisect would read a broken commit as a good one.

### What's in a set

```
<name>.png        The shot, 2560 x 1600.
<name>.art.tsv    Its art rects: x y w h in image pixels, from the top left, grown to whole pixels and
                  cut to the visible list.
manifest.tsv      One line per shot, from its "# shot" line. A set from Y1 on has classes, rebuilds and style
                  after elapsed_ms, and one from Y11 on grid_open last; compare_shots.sh reads columns by the
                  header's names, so a set from before them compares with one after them, either way round.
provenance.txt    Commit, binary hash, OS version; params under --params, and "set styles" or "set roles" for those sets.
STABLE            Passed the gate, when.
unstable.txt      Failed it: the shots comparisons skip.
```

### Limits

- No vibrancy: `NSVisualEffectView` doesn't blur offscreen. It paints an opaque grey there instead: in
  `p4-6-tip`'s `cached-saved-glass-style2`, (46,46,46,255) behind the rows, 99.8% of the pixels opaque, none at
  alpha 0, where `cached-saved-style2` has (23,23,23,255) [measured, phase 5 design maps]. So the glass shot checks
  content over that grey, not over a transparent background. The bitmap starts cleared, so offscreen alpha 0 means
  nothing filled that pixel, and a panel that draws no background and no blur of its own (F5) can be gated offscreen.
- No window-server compositing, so copy-on-scroll stale pixels won't show. An installed, on-screen
  screenshot stays the rule for UI changes at milestones.
- An OS or foobar2000 update can change text rendering. Re-baseline by capturing from the pre-change
  commit with the new OS.
- The system accent colour is in the `selection` shot and in any tinted header. Changing it between
  captures is a difference. `-AppleAccentColor` on the launch might pin it, untested (D26).
- `--only` changes what came before a shot in that launch. Every shot sets its whole state, but
  anything the app keeps across shots, such as the art cache, can't be ruled out as a cause in bisect.
- Decorator providers aren't waited for. `base` has none, as the BPM component is excluded. Their
  results arrive by invalidation, which only the second render would catch.

### Unverified in the host

- That setting the rep's `size` is what gives a 2x render, which the art rects rely on. `cacheDisplayInRect:`
  itself draws the hierarchy (above).
- Whether a selection, queue or settings callback lands in the one hop allowed for it. If not, the
  shot is `unstable` rather than wrong, and `# shot`'s `selected=` and `queue=` say what the panel saw.
- Whether `-probeRemoveScrollers` leaves the columns' widths as a real panel with overlay scrollers
  has them.
- The time a set takes.

## Plan file

```json
{ "sandbox": "<probe root>/run", "out": "<probe root>/out/<name>", "launch": 1,
  "art_fault": {"delay_ms": 5000, "answer": "hang", "recheck": false},
  "art_slots": {"loads": 8, "background": 4},
  "sample_load_view": true,
  "trials": [{"kind": "smoke"}], "then": "quit" }
```

`art_fault` is optional, and under "Art store". The probe logs it as `# art_fault`. `art_slots` is optional, `{"loads": n,
"background": m}` (G1), under "Art store": the probe logs `# art_slots loads= background=` once applied, and
`# art_slots_error reason=not_a_dictionary|not_whole_numbers|out_of_range` for what it refused, with the build's own slots
kept; the report flags that. `pin_settings` is optional, a dictionary of
`display_style`, `rows_group_headers` and `grid_tile_size` to whole numbers, under "Settings: the config overlay" (the style
pin): any key it leaves out keeps List's value. From W12 (D230) it also takes `jl.browsing.enabled`, the suite's Browsing switch,
which the probe pins to 0 (Browsing off) unless the plan gives it, by its full configStore name as SimPlaylist's shared
config reads ask for it (`simplaylist_config::getSharedConfigInt`): the sandbox clones the daily profile, and whatever that
holds, a run is in mode 0. From Z1 (p8-design L4) it also takes `display_size`, which the probe pins to Normal (1) unless
the plan gives it, so a row size changed in the daily profile can't move listops or the timings after a new clone (base holds
Normal, so nothing draws otherwise). From Z5 (p8-design P8-11) it also takes `welcome_seen`, which the probe pins to 1 (the
welcome sheet answered) unless the plan gives it ("Welcome sheet"). From P13 S1 it also takes `album_colors`, which the probe
pins to 0 (off) unless the plan gives it, so a daily profile with album colors on can't wash the shots, and a plan that pins it
1 runs with them on. From A2a it also takes `linked_display_style` and `search_display_style`, which the probe pins to their
defaults (1 and -1) unless the plan gives them, and the marks key `jl.playlist.kinds` is pinned to "" in every run ("Kinds
trial"). From S50 it also takes `radio_display_style`, pinned to its default, 1, the same way. From U3-1 P6 it also takes `search_split_local`, which the probe pins to 0 (Local as one source) unless the plan
gives it ("Search host trial", "Search flow trial"), and from S43 `search_mode`, pinned to 0 (Preview) the same way ("Search
flow trial"). A JSON `null` for any of these keys unpins it, so that key reads the real store. From P9-1 the switch is `jl.browsing.enabled` (N16), and an unpinned one reads 0 unless the
overlay holds it: the build doesn't offer Browsing, so the store isn't read (`--browsing-hidden`). The probe logs
`# pin_settings from=plan|default display_style= rows_group_headers=
grid_tile_size= jl.browsing.enabled= display_size= welcome_seen= album_colors= search_engine= linked_display_style=
search_display_style= radio_display_style= search_split_local= search_mode=` at the plan's start, in every armed launch, each a number, or
`real` for a key the plan unpinned, and `# pin_error reason=not_a_dictionary|unknown_key|not_a_whole_number
key=` for what it refused, which keeps its default; `probe_report.py` lists each under Flags, whatever the launch's trials.
`measure_open_path.sh --style` writes it, into every plan of the run ("Display style" under Timing), and `--router`,
`--roles` and `--browser` write `{"jl.browsing.enabled": 1}` into their plans ("Router", "Roles", "Browser replace and the 200k
Browser"), and from Z6 `--welcome` writes each run's unpins into its launches 1 and 2 ("Welcome trial"); nothing else does.
`--kinds` writes `{"jl.browsing.enabled": 1, "search_display_style": 1}` into its search launch's plan ("Kinds trial").
`--search-host --split-local` and `--search-flow`'s launch 4 write `"search_split_local": 1` beside their engine pin, and
its launch 5 `"search_mode": 1`.
`rows_columns` is optional, from K3: Rows' column set as the string the key would hold, a JSON document, pinned for the whole run
in place of nothing stored. The probe logs `# rows_columns status=pinned columns=<n>`, or `status=refused` for what isn't such a
document, which keeps nothing stored and which the report flags. `--rows-columns` writes it, and `--styles` in its two launches.
`welcome_fault` is optional, from Z6: `"extra_write"`, the welcome trial's negative control ("Welcome trial"). The probe logs
`# welcome_fault extra_write`, and `# welcome_fault_error reason=unknown_fault` for any other value, which runs no fault and
which the report flags.
`browsing_offered` is optional, from P9-1 (N11): `true` makes the probe build read the stored switch as a build that offers
Browsing would (`browsingModeRead` with offered true), the negative control of `--browsing-hidden` ("Browsing hidden"). The
probe logs `# browsing_offered on`, and `# browsing_offered_error reason=not_a_bool` for a value that is neither `true` nor
`false`, which changes nothing. A normal build has no such field: it never offers Browsing (`kBrowsingOffered`).
`status_fault` is optional, from S6 (p9s-design section 6, C4): `"nocoalesce"` has the status line host read every change at
once, and `"noguard"` has the status trial's quit step stop the host without its guard, each a negative control that must
fail exactly its own checks ("Status line"). The probe logs `# status_fault nocoalesce|noguard`, and `# status_fault_error
reason=unknown_fault` for any other value, which runs no fault and which the report flags. A normal build has no such field.
`group_preset` is optional, from P9-5: `"invariant"` pins the group pattern trial's preset B as `group_presets` for the whole
launch, before any panel reads its settings ("Group pattern"). The probe logs `# group_preset name=invariant status=pinned
spec_hash=`, and `# group_preset status=unknown` for any other value, which pins nothing.
`sample_load_view` is optional, and under "The
gap before the first draw": it makes the launch useless for timing. `background_builder` is optional, `true` or `{"first": "<name>"}`
with the name of the probe's own playlist to build first, and under "Background builder": without it the builder is off in an armed
probe. The probe logs `# background_builder on first=given|none`, and never the name.

`launch` writes it, from `--trials` or from `--plan-file`, setting `sandbox` and `out` itself. Output
goes next to it. Trials run in order on the main queue, after `on_init`, and `then: quit` ends the
process cleanly with `[NSApp terminate:nil]` after the last one.

If that last one is `cold`, `switch`, `flick`, `edits`, `return`, `shots`, `shadow`, `estimated`, `builder`, `knob`, `listops`, `panels`, `styles`, `router`, `roles`, `browser`, `browsing_hidden`, `shell_trial`, `status`, `decorated` or `fields`, the plan first waits for every art load out
to come back, overscan's too (`planEndWaitsForLoads`, with a table test), as settled only waits for keys
in view. `# loads_wait` says how long, and after 60 s it quits anyway and the report flags it, or
`capture_refshots.sh` warns, as no report runs on a shot launch. Then it
stops the rechecks: none queues from there, what's queued is cancelled and the running one gets its abort,
as they all would at quit a moment later, and it waits for that one. `# recheck_wait` says how long, and
after 3 s it quits anyway, flagged the same way. A worker in the host at `exit()` is the crash at quit
(D49), and only `smoke-check` and `quit-check` read crash reports, so a label or shot launch that crashed there would go
unreported. The other kinds quit with whatever is running, as a smoke launch is what found that crash.

Kinds:

- `smoke`: waits for the panel's first `drawRect:`, and after 30 s without one calls
  `orderFrontRegardless`, then waits 15 s more. Then it records the profile path,
  `NSHomeDirectory`, the playlist count, whether it's playing, whether `drawRect:` fired,
  `occlusionState` and whether there's a modal window.
- `probes`: the table above.
- `notify_check`: under "configStore notify check (A0)". `probe_sandbox.sh launch --trials notify_check` writes it.
  It writes one probe key, `jl.probe.notify_check`, to the run copy's store and deletes it.
- `shots`: under "Reference shots". `capture_refshots.sh` writes it.
- `flick`: under "Flick". `measure_open_path.sh --flick` writes it. With `"browser": 1` (W18) it scrolls the playlist the panel
  shows, not the active one.
- `browser`: under "Browser replace and the 200k Browser". `measure_open_path.sh --browser` writes it, last: the fork at 200k
  and the cleanup.
- `status`: under "Status line" (S6). `measure_open_path.sh --status` writes it, with `provider` (false for `--no-provider`),
  `f10k` and `f50k`, and `rule` (`panels` or `mixed`) for a rule layout. With a rule it makes a scratch playlist in the run copy
  and removes it; the glass image sets a setting in the config overlay and takes it out.
- `decorated`: under "Decorated rows" (S7, S8, C9). `measure_open_path.sh --decorated` writes it, with its `steps`, each a
  `name`, the `settings` it writes through the config overlay and, for the verdict alone, `groups` on a step whose group asks
  it checks. It changes nothing in the run copy.
- `fields`: under "Fields refresh" (P9S-F). `measure_open_path.sh --fields` writes it, with `f10k` and `f50k`, `gap_ms`, its
  `rounds` (each a `layout`, `contiguous`, `scattered` or `all`, and a `k` but for `all`) and its `storm` (`rounds`, `k`,
  `gap_ms`). It edits no list; its group header goes in the config overlay, and the fixtures' layout files under that header
  stay in the run copy.
- `search`, `search_offmain`: under "Search trial" (U1-0). `measure_open_path.sh --search` writes them. Custom indexes only;
  one metadb row for the tag-edit check's track.
- `search_host`: under "Search host trial" (U1-4). `measure_open_path.sh --search-host` writes it, with `f10k` and `engine`
  (U3-1 P0: 1 own, 0 core), which the trial echoes, and with `--split-local` `split_local` 1 (U3-1 P6). It writes nothing to
  the run copy; the engine's and the split's pins go in the config overlay.
- `search_flow`: under "Search flow trial" (U2-1), and with `"stream": 1` under "Search stream trial" (U3-2). `measure_open_path.sh --search-flow` writes it, with `f10k`, over a
  jl_search layout, in launch 4 `split_local` 1 (U3-1 P6), in launch 5 `instant` 1 (S43), in launch 6 `plain` 1 (K6) and in launch 7 `shell` 1. With Browsing on, its Shows write the run copy's Browser, and
  its fork Now Playing.
- `welcome`: under "Welcome trial" (Z6). `measure_open_path.sh --welcome` writes it. It waits for the welcome sheet, draws it,
  sets its controls and answers it, or leaves it up for the quit.
- `edits`: under "Edits on a large list". `measure_open_path.sh --edits` writes it. It edits the run copy's list and puts it back.
  With `"bound": 1` (W2, `--edits --bound`) its target is the playlist the spec names, by GUID from the trial's start, while
  the spec's `active` stays active: "Bound panels". With `"browser": 1` (W18, `--browser`) its steps are Shows into the
  Browser a role:browser panel shows, from the spec's `f10k` and `f50k`: "Browser replace and the 200k Browser".
- `return`: under "Art after a return". `measure_open_path.sh --return` writes it.
- `shadow`: under "Shadow check". `measure_open_path.sh --shadow` writes it.
- `inflight`: under "In-flight shutdown". `measure_open_path.sh --inflight` writes it. It ends the process itself, with `then` never reached.
  With `"reads": "builder"` it opens nothing and quits in one of the background builder's reads: `--builder-inflight`.
- `builder`: under "Background builder". Waits for the background builder's pass to end. `measure_open_path.sh --background-builder`
  writes it. A `switch` with `"during_build": true` waits for a build to begin a chunk first: `--builder-switch`.
- `estimated`: under "Estimated groups, held". `measure_open_path.sh --estimated` writes it. With `quit_held` it ends the process itself too.
- `knob`: under "Knob held". `measure_open_path.sh --knob` writes it.
- `listops`: under "List operations". `measure_open_path.sh --listops` writes it. It makes three scratch playlists in the run copy,
  edits them through the panel, and removes them.
- `panels`: under "Panels". `measure_open_path.sh --panels` writes it, with `hold_s`, and from W2 `f10k` and `f50k` (each
  `{"name": ...}`, the fixtures, for every panel line's `ref`), and for a bound layout `"bound_steps": 1` and `bound_layout`
  (`pair`, `mixed` or `one`): "Bound panels". It sets settings in the config overlay and drags a column of one panel, whose
  layout goes to the overlay too; the bound steps edit, select and queue in the run copy and put all of it back.
- `styles`: under "Trial kind styles". `measure_open_path.sh --styles` writes it, with its `steps`. It switches to its playlist and
  sets each step's settings in the config overlay, or for a width step (Y10) changes the panel's scroll view's width, or for an
  open step (Y11) clicks the Grid tile beside the anchor's.
- `quiet`: waits for the first draw and then for the panel to have settled, with no trial lines of its own. `measure_open_path.sh` puts it first in a first visiting launch.
- `cold`, `switch`, `fixtures`: under "Timing". `measure_open_path.sh` writes these. A timing trial:

  ```json
  {"kind": "switch", "label": "50k", "anchor": "deep", "visit": "first", "expect": "miss",
   "name": "probe 50k", "anchor_seed": 40000}
  ```

  `label`, `anchor`, `visit`, `expect` and `expect_art` are copied to the events file for the report. `anchor_seed`,
  if there, is what the panel should find, `-1` for none. The driver adds `matrix`, `row`, `rep` and
  `phase` to the plan for the report.

An unknown kind logs `# trial_error` and is skipped. Whatever the trials, the playback guard
stops playback at arming if it's playing, and stops any later start, and logs each.

From W12 nothing in a probe build should need it (K2): the guard stops a start only after the host has made it, so what would
start playback is written down instead. The play router's start hook is a recorder in every probe build,
`# router_start playlist=browser|nowplaying|other item=` (D230, `PlayRouterService.mm`); in an armed build
`SdkPlaylistHost::executeDefaultAction`, what a double-click, Return or Grid's group double-click reach, writes
`# default_action playlist=browser|nowplaying|other item=` and starts nothing, and `togglePlayPause`, the Space key's,
writes `# play_pause playing=0|1 paused=0|1` and does nothing. The playlist is named by the router's role only. Every
trial gates `guard_stops == 0` (D233), counted from the launch's `# guard` lines, one per stop at arming or of a later start
and one for a guard that couldn't check or stop:

- `measure_open_path.sh` fails any launch of any mode with one before its verdict (exit 2, the line printed, no retry, no
  `measure.done`), and `capture_refshots.sh` a capture the same way. From BC-F that covers a launch that failed as well (a
  crash, a hang, a wait timeout, a prefs or manifest diff): its guard line ends the run with exit 2 before the two-attempt
  rule could retry it, so a second attempt that doesn't repeat the start can't hide the first one's stop (`guard_gate` in
  both scripts).
- Each pass-or-fail verdict of `probe_report.py` (`--estimated-verdict`, `--knob-verdict`, `--menu-preview-verdict`,
  `--bound-verdict`, `--mixed-verdict`, `--bound-edits-verdict`, `--styles-verdict`, `--browser-verdict`) adds `the playback guard stopped
  playback N times (K2)` to its failures for a folder read on its own; `--router-verdict` has its own check, which also
  reads `playing` and `guard_stops` at each step, and so has `--welcome-verdict` (Z6), over its three launches, with no
  Play recorded.
- `smoke-check` FAILs on one.

The report flags a launch with one, as before.

## Output

All next to the plan file:

| File | Content |
|---|---|
| `refused.txt` | Why the interlock refused, and the paths it saw |
| `probe.pid` | This process's pid |
| `events-<pid>.tsv` | One event per line, under a `#` header of paths and pid |
| `shots/` | A `shots` trial's PNGs and art rects, until the driver moves them into a set |
| `sample-load-view.txt` | What `sample` wrote, in a launch with `sample_load_view` in its plan. It holds paths, so it stays in that folder |
| `return-<index>.png` | The real window at a `return` trial's end. It shows the library, so it stays in that folder |
| `estimated-<index>-*.png` | The real window at each place of an `estimated` trial, and before and after its release. The same goes for these |
| `panels-<step>.png` | The real window after each step of a `panels` trial. The same goes for these |
| `styles-<step>-<name>.png` | The panel rendered at 2x after each step of a `styles` trial. The same goes for these |
| `census-before.txt`, `census-after.txt` | The profile census out of process, `probe_sandbox.sh census` (W1): hashes and counts, no name. See "Census" |

Columns: `t_ns` (`CLOCK_UPTIME_RAW`), `event`, `thread` (mach port; `# main_thread` names
the main one), `a`, `b`, `c`. `OpenPathTimers.h` lists every event and what its integers
mean. `#` lines in the stream, written at once and with `t_ns` as their second field unless
noted: `# state` (playlist count and `is_playing`, when they change), `# smoke`
(`key=value`), `# probe`, `# guard`, `# occlusion`, `# window` and `# split` (autosave name
and what this process's window and split views hold, which `prefs-diff` compares with),
`# prefs_overlay`, `# prefs_diverted`, `# plan_done`, `# trial_begin`, `# trial_end`,
`# trial_skipped`, `# fixture`, `# trial_error`, `# quiet_timeout`, `# loads_wait`, `# recheck_wait`, `# art_fault`, `# art_slots`,
`# art_slots_error`, `# shots`, `# shot`,
`# shot_error`, `# pin_settings`, `# pin_error`, `# router_step`, `# browser_show`, `# browser_band`, `# browser_fork`, `# browser_cleanup`, `# router_start`, `# default_action`, `# play_pause`, `# gap_watch`, `# first_draw`, `# screen`, `# prepared_content`, `# return_png`, `# sample`, `# shadow`, `# edits_skipped`, `# edits_put_back`, `# estimated_landed`, `# estimated_place`, `# estimated_click`, `# estimated_straddle`, `# estimated_png`, `# background_builder`, `# builder_at_switch`, `# listops_step`, `# listops_drag`, `# drag_entities`, `# listops_console`, `# panels_step`, `# panel`, `# panels_resize`, `# panels_png`, `# panels_hold`, `# styles_open`, `# styles_step`, `# styles_png`, `# styles_error`, `# styles_width`, `# census_pl`, `# census_cfg`, `# census_error`, `# welcome_check`, `# welcome_shown`, `# welcome_end`, `# sort_target`, `# sort_step`, `# sort_quit`, `# sort_quit_check`, the search trial's `# search_*` lines (see "Search trial"), and `# trial`, `# dropped` and `# ring_wrapped`, which have no `t_ns`. A timed trial's
begin line:

```
# trial_begin  <t_ns>  index= kind= label= anchor= visit= expect= expect_art= target= items= resolved_by=  loadavg=<1> <5> <15>
# trial_end    <t_ns>  index= kind= status=settled|timeout elapsed_ms= draws= rebuilds= completions= art_pending= ordered_front= active_ok= anchor_ok= anchor_index= anchor_offset=
# trial_end    <t_ns>  index= kind=flick status=settled|timeout elapsed_ms= draws= art_pending= active_ok= rows_columns=
# trial_end    <t_ns>  index= kind=edits status=settled|timeout elapsed_ms= steps= timeouts= skipped= active_ok=
# trial_end    <t_ns>  index= kind=browser status=done|exception elapsed_ms= steps= passed= guard_stops=
# edits_put_back <t_ns> index= same=0|1 count= focus_same=0|1 top= offset= top_before= offset_before= at_start=0|1 timed=0|1
# trial_end    <t_ns>  index= kind=return status=settled|timeout away_status=settled|timeout elapsed_ms= draws= draws_back= rects= covers= no_art= stale= unanswered= rects_at_r= held_at_r= landed= landed_no_art= no_answer= back_ok= art_pending= active_ok=
# trial_end    <t_ns>  index= kind=inflight status=quit_requested elapsed_ms= query=
# trial_end    <t_ns>  index= kind=estimated status=ok|no_correction|layout_timeout|no_panel|error elapsed_ms= draws= rebuilds= completions= art_pending= ordered_front= active_ok= anchor_ok= anchor_index= anchor_offset= step_timeouts= top_before= offset_before= top_after= offset_after= window_tracks= window_moved= estimated_in_view= art_estimated= art_real= badge_estimated= badge_real= prepare_estimated= prepare_real= decorated= decorate_calls= decorate_group_calls=
# trial_end    <t_ns>  index= kind=estimated status=quit_requested elapsed_ms= held=
# trial_end    <t_ns>  index= kind=builder status=done|timeout|off elapsed_ms= built= skipped=
# trial_end    <t_ns>  index= kind=listops status=ok|error elapsed_ms= steps= driven= not_driven= left= active_ok=
# trial_end    <t_ns>  index= kind=panels status=ok|timeout elapsed_ms= steps= timeouts= panels=
# trial_end    <t_ns>  index= kind=styles status=ok|timeout|open_timeout|error elapsed_ms= steps= planned= timeouts= rebuilds= jobs= query_called= round_trip_equal= anchor_back= first_top= first_offset= last_top= last_offset= active_ok= anchor_ok= anchor_index= anchor_offset= round_trip_diff_px= round_trip_scroller_diff_px=
# trial_end    <t_ns>  index= kind=fields status=ok|no_panel|no_provider|no_fixture|lost_fixture|error elapsed_ms= rounds= storm= guard_stops=
# trial_end    <t_ns>  index= kind=search status=ok|no_filter|error elapsed_ms= keys= key_aborted= key_errors= corpora= picks= guard_stops=
# shadow       <t_ns>  index= label= patterns=panel|wide compared= no_info= added_no_info= mismatches= header= subgroup= key= length= batch= unanswered= first=<index,index>|none
# builder_at_switch  <t_ns>  index= reading=0|1 chunks= chunk_out=0|1
```

`anchor_index` is what the panel would open at, read before a switch and after a cold trial settles,
or as the host switches away, since the panel saves where it is as it leaves: `-1` none, `-2` not
known. A cold trial's begin line is only written once it has settled, with the
time the plan started. A cold trial's end line goes on with `first_rebuild_ok= first_rebuild_on=
switch_first= host_switched= host_switch_ms=`: the first rebuild's playlist index against the target's,
`-1` if there was none, and the time from `load_view_b` to the `cb_switch` in question, in ms to the
ns, below zero for `switch_first`, or `none`.

The watch on the gap before the first draw, and that draw's note, with the stack after a tab:

```
# gap_watch   <t_ns>  installed|failed selectors=6/6 install_us= not_swizzled=<selector>
# first_draw  <t_ns>  screen=<w>x<h>|none scale= fps= builtin=0|1 mode= capture_ns=  <image symbol | image symbol ...>
```

The screen, twice a launch (X1), each at the first flush after it with the time it was taken. `when=start` at the plan's start,
at `on_init`: the panel doesn't exist yet (D19's order), so it's the screen with the menu bar, `NSScreen.screens[0]`, which is
where a window opens when its saved place doesn't put it elsewhere. `when=first_draw` at the first draw with the window visible:
the screen the panel's window is on, `screens` read at that flush, and the draw's occlusion as `draw_r3` has it, with `occluded=1`
if `NSWindowOcclusionStateVisible` is off. `name` is `localizedName` with a space, `=` or a control character as `_`; `none`, with
zeros, for no screen. `display` is the `CGDirectDisplayID`, which can change when a screen comes back, so the report doesn't go by
it. `fps` is `maximumFramesPerSecond`, `w` and `h` the frame in points. Only `NSScreen` is kept at those moments, and its fields read
at the flush, between trials:

```
# screen  <t_ns>  when=start window=none name= display= builtin=0|1 scale= fps= w= h= screens=
# screen  <t_ns>  when=first_draw window=panel name= display= builtin=0|1 scale= fps= w= h= screens= occluded=0|1 occlusion= visible=1
```

A `shots` trial's start, a shot's line, and the trial's end. The first `# shots` line counts the real panels it
detached, the second says what the shot panel made of the plan's `panel_params` (under "Shell sets"); the slot is
`-` when there is none, with a space or control character in it as `_`. `no_image` counts groups whose art load ended with no image,
`loading` those still on the placeholder, `art` those with art, all in the last render. `perturbed`
counts the `h_metadb`, `h_modified`, `h_added`, `h_removed` and `h_reordered` marks during the shot: since S19 one a flush
for each kind of change it carries, not one a handler, so a burst of events counts as few. From W4 `b_edits` too, a bound
panel's playlist's flush (D207), which no classic run has. From Y1 the line ends with three
more, which the manifest appends as its last columns: `classes`, what the shot's settings step's `settings_applied` said
(kAppearance 1, kLayout 2, kGrouping 4, ORed; 0 for a shot that changed no setting); `rebuilds`, the `rebuild_b` and
`job_compile_b` marks from that step to the shot's end, the opens of the list and the detection jobs started and never a
derive (nor an edit's refresh that doesn't open the list: see `rebuilds` under "Trial kind styles"), so a playlist switch
before the step isn't in it; and `style`, the settings' display style as the shot panel's view took it
(`-probeDisplayStyle`): 0 List, 1 Rows, 2 Grid, -1 with no view. Until Y3 it was the configStore key `display_style` as the
probe read it, absent 0, which for a classic set is the same 0. A shot that ended before its settings step has 0 for the first
two:

```
# shots      <t_ns>  detached_panels=
# shots      <t_ns>  host_params=shell=0|1 slot=<jl_slot>|- chrome=full|minimal|none bind=active|browser|nowplaying|guid|unknown
# shot       <t_ns>  name= status=ok|unstable|blank|layout_timeout|art_timeout|write_failed|no_playlist|no_saved_anchor|no_subgroup|bad_position|bad_select|bad_playing|bad_queue|bad_grid_open|bad_name|rows_columns|error written= no_image= loading= art= art_rects= art_bucket= art_px= top_index= top_offset= groups= subgroups= selected= playing= queue= perturbed= pending= elapsed_ms= classes= rebuilds= style= grid_open= rows_columns=
# trial_end  <t_ns>  index= kind=shots status=ok|failed shots= written= failed=
```

Prefs overlay lines, with key names only because values can be personal:

```
# prefs_overlay   <t_ns>  installed domain=<id> selectors=17/17 read_back=ok instance_names=ok
# prefs_overlay   <t_ns>  failed domain=<id> selectors=16/17 read_back=ok instance_names=ok
# prefs_overlay   <t_ns>  not_swizzled selector=<selector>
# prefs_diverted  <t_ns>  set|remove|dropped  <key, or the selector for a dropped write>
# prefs_overlay   <t_ns>  total diverted=<n> marked_removed=<n>
```

The first lines come as the events file opens, with the time of installing. `failed` means a
selector couldn't be swizzled or the argument domain didn't read back; the launch goes on and
`prefs-diff` decides. Diverted writes reach the file with the flushes, and writes from before the
interlock wait for the first flush. The total comes at exit, so a killed process doesn't write it.

Events reach the file between trials and at `on_quit`, after the wait for workers there, on the main queue, never during a trial, so
a process that's killed loses what its current trial marked. The ring holds 65,536 entries; if a
flush falls that far behind, the oldest go and `# dropped` says how many. Reusing a slot isn't
synchronized with a flush reading it or another writer in it, so past 65,536 entries an entry can be
torn, even with nothing dropped: `# ring_wrapped` says the launch got that far, and the report flags it.
The largest launch on record wrote under 3,000 lines, before `rl`. `mark_ns` is the measured
cost of one mark, timed off main at startup, about 340 ms before `loadView` in the smoke launches.

## Router

The play router in mode 1 with no playback (W12, `code-reviews/2026-11-05-v2/p7-design.md` 3.6, 3.7, D213, D214, D230, with
K2, K3, K4, K8, K11 and K18). `shared/JLPlayRouter.h` binds the router's core to the SDK; SimPlaylist's one `Instance` is in
`src/Integration/PlayRouterService.mm`, started a main-queue hop after `on_init` and stopped first in `on_quit`. Nothing
outside the probe writes `jl.browsing.enabled` in W12, so in every other run it is the probe's pin, 0.

```bash
./Scripts/measure_open_path.sh --router --label <name> [--component <archived .component>] [--dry-run]
```

From W15 two launches, the second with role panels (below; role-pair.txt's until U2-2, role-trio.txt's since). The first: one launch on a fresh run copy (`prepare-run --active` the 10k fixture), its plan `{"kind": "router", "f10k": {...},
"f50k": {...}}` with `pin_settings` `{"jl.browsing.enabled": 1}`. The config overlay stays off but for the Finder step. Only
playlists the trial makes are written: Browser and Now Playing, which `ensure` makes, and the Finder step's target, `spl
router finder`, which the Finder-open policy makes; the cleanup removes all three. The run copy keeps the owner keys
(`jl.browsing.owner.*`), so it is this label's: no `--reuse-run` runs on it, and its census reads `changed`
(`jl_browsing`), which is the trial's own. Playback never starts: the router's start hook is the recorder, and the fork is
reached through the installed lock's `execute_default_action`, called by the trial through the `Instance`'s pointer, never
through the core's `playlist_execute_default_action` (K2). So whether the core routes its own default action through a
bit-6 lock, and what it does with the queue then (the design's section 11, items 2 and 3), aren't asked here: a hands-on
check, with the user's go-ahead.

Each step writes `# router_step index= step= ok=0|1 why=<reason>|- playing=0|1 guard_stops= <fields>`: counts, comparisons
as 0 or 1, the recorder's last call as `<role>:<item>`, never a name, a GUID or a path. The steps, in order:

| Step | What it does | ok when |
|---|---|---|
| `start` | reads what the start hop left | `browsing_on=1`, an event with `on=1` (K4), both fixtures found |
| `census` | every playlist's two properties and lock | `tagged=0 origins=0 ours=0` |
| `ensure` | `ensure(Browser)`, `ensure(NowPlaying)` (UserAsked), then a hop | 2 playlists more, at the end, named Browser and Now Playing, tags read back, owner keys written; our lock on the Browser with mask 0x40 and `(router 1)` in its name, none on Now Playing; and from BC-F the K11 marks for those writes, `installs=` and `prop_writes=` at least 1 each (`why=no_marks` otherwise), so the mode-0 census that holds `router_lock` and `router_prop` to none is known to see them |
| `show1` | `show` the 10k fixture's tracks | the Browser holds them (count, order), its origin has a generation and the label and holds its list, undo on the Browser (K18) |
| `fork1` | 3 tracks queued by handle, the lock's `execute_default_action(37)`, its hop | the lock said it forks; the recorder at `nowplaying:37`; Now Playing holds the Browser's list with an origin via the Browser at show1's generation that holds it; the Browser and the fixture as they were; undo on Now Playing. The queue's count after is reported |
| `start_only` | the same call again | the recorder again, Now Playing as it was; one `playlist_undo_restore` on it empties it (no second undo point), `playlist_redo_restore` puts the list back |
| `fork2` | `show` the 50k fixture (a new generation), the lock's call at 7 | Now Playing holds the 50k list at that generation; its undo gives show1's 10k list, redo the 50k one (master phase A's undo exit) |
| `browser_undo` | the Browser made active, Cmd+Z then Cmd+Shift+Z through a visible panel showing it, by its `performKeyEquivalent:` (K18) | Cmd+Z gives the first Show's list, and the band reads plain "Browser" or the first Show's label, never the second's (`band=plain\|first\|second\|other`: plain while the origin doesn't hold the list, else the label it names; `plain` and `first` pass, from BC-F; `label_second` says whether the origin still names the second, reported only, as the host's undo may restore the origin too); Cmd+Shift+Z gives the second, which its origin holds. From W18b each read waits for the flush the key brings, in the panels' launch, and `band_undo_ok`/`band_redo_ok` say whether the panel's band shows the probe's own verdict: `-` here, as this panel follows the active playlist and has no band |
| `key_show` | W16: first `# menu_keys opt_return= titles=` (and S43's fields, below), the main menu's items at any depth whose key equivalent is Return or keypad Enter with Option alone of the four modifiers (K14), their titles joined by `,` (spaces, tabs, `=` and `,` in a title as `_`), `-` for none. Then the 10k fixture made active, a visible panel showing it first responder, scrolled to its top, rows 2-4 clicked (a click, a shift-click), Option+Return through the view's `keyDown:`. Since U2-2 (S21) a Show needs a Browser panel in view, and this launch's base layout has none: the record adds `browser_panel=0 show_item=` (`SimPlaylistVisibleBrowserPanelExists()`, and whether the panel's menu would offer Show in Browser), and no undo is made | No Browser panel in view and no Show in Browser item; Option+Return did nothing: no Show reached the router (`shows=0`), the Browser's list and origin as they were, the fixture still active and its list as it was, the Browser not active; no Play recorded, nothing playing; `menu_keys=0`. Until U2-2 (`browser_panel` absent, which the report now fails) the Show took, as the second launch's `key_show` below: SimPlaylist's own Show reached the router once (`shows=1`, `RouterProbeCounts.shows`) and took: the Browser holds those 3 tracks in order (`same=1`) at a new generation, its origin of kind `playlist` labelled with the fixture's name (`label=1`, compared in process, never printed) and holding the list; the fixture still active and the Browser not (K12); the fixture's own list as it was; the undo gives back the Browser's list before the Show and the redo the 3 (one undo point, K18); no Play recorded, nothing playing; `menu_keys=0` |
| `key_delete` | S43 (K1): the same panel on the fixture, its rows 2-4 selected by a click and a shift-click, Backspace through the view's `keyDown:`; then Cmd+Z through its `performKeyEquivalent:` | `remove_item=1` (Remove in that panel's track menu, built and not shown), `removed=3 rest_ok=1` (the fixture without those 3, in order), `restored=1`, the Browser as it was (`browser_same=1`). A Cmd+Z that gave nothing back is made good by the host's undo, and the step fails |
| `finder` | `finder_open_behavior` 1, then 2 with the target, through the overlay: (a) Now Playing active, a Show and a fork into it; (b) the Browser active and a Show | from W13 (D217): the Finder-open policy changed no list (`acts_*=0`, from `finder_exit` acted or cleared) and kept each part's clear of the active role playlist from its detector (`skips_*=1`, from `finder_role_skip`). On W12's archive it acts in each part and skips none: the negative control. The target playlist isn't made from W13 (`target_made=0`, reported) |
| `queue` | the queue flushed, `addToQueue` 3 tracks, `playNext` 1 | 3 entries, all by handle (`m_playlist` infinite); then 4, the new one first and the 3 after in their order |
| `mode_off` | every panel's echo set to row 0 (a stand-in for one drawn in mode 1, as nothing plays), then the pin to 0, `browsingChanged` | an event with `on=0`, `browsing_on=0`, our lock off the Browser, the playlist count and both tags as they were, `roleOfIndex` none; `echoes=0` of `panels=` (BC-F: every panel, the Active one showing the Browser included, reads its echo again at the event; the report holds the step to `echoes=0` too) |
| `cleanup` | the playlist active at the start active again, the trial's playlists removed, the queue flushed | the playlist count as at the start |

**`# menu_keys`, what S43 (K1) asks of the host's menus, reported and not checked.** A menu item can take a track out of the
Browser without passing SimPlaylist. `delete_keys=`: the main menu's items at any depth bound to Backspace or Forward Delete
with any modifiers, each `<title>:<modifiers+key>`. Then, with the Browser active and the panel that shows it first responder
for the line alone (the active playlist and the focus go back after): `edit_enabled=`, the main menu's items titled Remove,
Cut or Crop after each menu's `update`, each `<title>:0|1`; and `ctx_items=`, the items of that panel's track menu that
aren't SimPlaylist's own. `-` for none, `none` for the last two where no panel shows the Browser; spaces and commas in a
title are `_`. The report prints the line in words under the launch's checks.

Then `# trial_end index= kind=router status=done|error|exception elapsed_ms= steps= passed= guard_stops=`. The
`router_fork` span times each fork on main (fork1 at 10k, fork2 at 50k, and the Finder step's), and `router_lock` and
`router_prop` mark the lock and every property write (K11), in every run: in a mode-0 run the census holds both to none.

**The verdict**, `probe_report.py --router-verdict <launch folder>`, pass or fail and which: the plan pinned mode 1, the trial
ran each step, each step's `ok`, nothing played (no `# guard`, `playing=0` and `guard_stops=0` at every step and at the end),
every `# router_start` at Now Playing (at least 3), and no `# default_action` or `# play_pause`. From W13 the Finder step is
gated, on its record and on the marks under it: at least 4 `finder_role_skip` and no `finder_exit` acted or cleared in the
launch (`ROUTER_UNGATED` is empty). From W16 `key_show` is gated on its record and on the record's `menu_keys=0`, whatever
its `ok` says, and since U2-2 on its `browser_panel` (0 here, 1 in the second launch): a main-menu item on Option+Return would take the key before the view's `keyDown:` sees it, which the trial,
calling `keyDown:` itself, can't tell otherwise. From BC-F three more: `browser_undo` on its record's `band` (`plain` or
`first`) and, from W18b, on `band_undo_ok` and `band_redo_ok` (`-` here, `1` in the second launch; a record without them is
from before W18b and fails), `mode_off` on its record's `echoes=0`, and the whole launch on its K11 marks: at least one `router_lock` install
(a = 1) and one `router_prop`, as the mode-0 census gate (`router_marks`) counts those marks and would otherwise pass on
marks that never fire. The report's "Router" section has the checks and the forks' times on main; a failing launch is
flagged. The driver exits 2 when the verdict fails.

**Not verified in the host** (W12: nothing here has run in the app yet): whether `create_playlist` leaves the active playlist
as it is; whether the host fires `on_playlist_created` for a playlist it restores from the recycler (K3, the roles trial's `restore`
measures it);
whether `playlist_undo_restore` on the Browser leaves its properties (the origin) as they were, which `browser_undo`'s
`label_second` answers; whether a configStore notify fires for a write in process (`browsingChanged` is called directly
anyway; the `notify_check` trial asks it of a probe key, "configStore notify check (A0)").

### The second launch: role panels (W15; role-trio.txt since U2-2)

From W15 (p7-design W15, D216, D222, D223, with K2, K15 and K18) `--router` runs a second launch, `<label>.router.r2.app`, on
its own fresh run copy: `prepare-run --layout Scripts/layouts/role-trio.txt --active` the 10k fixture (role-pair.txt's two role
panels until U2-2; role-trio.txt adds a plain panel, which shows the fixture, for `key_show`), the same pin, and
the plan's trial `{"kind": "router", "panels": 1, ...}` (`# trial_begin ... panels=1`; launch 1's says `panels=0`). Its role
panels make Browser and Now Playing at their open (D211's PanelOpen, one hop after the router's start event, K17), and its
keys go through them as AppKit sends them: Return, Space and Q through the view's `keyDown:`, which is where the view takes
them (its `performKeyEquivalent:` takes only Cmd+Z, Cmd+F and Cmd+G, so the design's "Return through `performKeyEquivalent:`"
reads `keyDown:` here), Cmd+Z and Cmd+Shift+Z through `performKeyEquivalent:`, the view first responder. Rows are clicked
through the view's own `mouseDown:` and `mouseUp:`, as listops clicks them. SimPlaylist's own Play from the Browser is the
router's fork made directly (D213), so the recorder has it as the key returns, with `direct=1` and `lock_reached=0`
(`RouterProbeCounts.directPlays`, `lockReached`). Nothing starts playback: the router's start hook is the recorder, and a
Space that toggled would be a `# play_pause` line, which the verdict holds to none.

| Step | What it does | ok when |
|---|---|---|
| `start` | as launch 1's | as launch 1's |
| `panels` | waits for both role panels to show the router's two playlists | each panel shows its role's playlist, the two are the last playlists and the only tagged ones, our lock on the Browser (0x40, `router 1`), none on Now Playing. The count before them (`base`) is the cleanup's |
| `show1` | as launch 1's | as launch 1's |
| `key_return` | the queue flushed; the Browser panel first responder, scrolled to its top, row 3 clicked; Return | the recorder at `nowplaying:3` (`starts_delta=1 direct=1 lock_reached=0`, result 0); Now Playing holds the Browser's list via the Browser at show1's generation, holding it, with an undo point; the Browser as it was |
| `key_space` | playback stopped, the view's focus still row 3; Space | `stopped=1`, the recorder at `nowplaying:3` again, Now Playing as it was (only started: the same generation in the same order, D214) |
| `key_return2` | `show` the 50k fixture (a new generation), row 7, Return | as `key_return`, at `nowplaying:7`, Now Playing the 50k list at the new generation |
| `np_undo` | Cmd+Z, then Cmd+Shift+Z, through the Now Playing panel | Cmd+Z gives the first Show's 10k list back, Cmd+Shift+Z the 50k one |
| `browser_undo` | as launch 1's, through the `role:browser` panel; the Browser never made active. Each read waits until the key's flush has come and nothing of the panel's is out (W18b) | as launch 1's (K18), and the panel's band showing the probe's verdict after each key: `band_undo_ok=1 band_redo_ok=1` (W18b) |
| `key_queue` | the queue flushed; the Browser panel's rows 0-4 clicked (a click, a shift-click), Q; the queue column's map read through the panel (`probeQueueMap`, whether or not a queue column shows); then the Now Playing panel's rows 0-1 and Q; the queue flushed | 5 entries, each by handle (`m_playlist` infinite) holding the Browser's tracks 0-4 in order; the map names rows 0-4 as 1-5; then 2 more by handle, Now Playing's tracks 0-1 |
| `key_show` | since U2-2 (S21): `# menu_keys`, then as launch 1's up to Option+Return in the plain panel showing the 10k fixture, with the `role:browser` panel in view; then one `playlist_undo_restore` and one `playlist_redo_restore` on the Browser | `browser_panel=1 show_item=1`, then launch 1's checks from before U2-2: the Show reached the router once and took (the 3 tracks in order at a new generation, its origin labelled with the fixture), the fixture still active, one undo point; nothing played; `menu_keys=0` |
| `key_delete` | as launch 1's, in the plain panel | as launch 1's |
| `browser_drop` | S43 (K1), no `jl_search` in the layout: in the `role:browser` panel, row 0 clicked, Backspace and Forward Delete through `keyDown:`, Cmd+Backspace through `performKeyEquivalent:`, its track menu built and not shown; then its rows 0-1 dropped before the plain panel's first track with no Option held, Cmd+Z there; then the plain panel's rows 0-1 dropped before the Browser panel's first, Cmd+Z there. The drops are the list-operations trial's: the drag start, the view's NSDraggingDestination methods, no session | `deletes_kept=1 cmd_taken=1 remove_item=0`; `out_op=copy in_op=copy`; the tracks at the top of the other list (`out_added=1 in_added=1`), the list they came from as it was (`browser_same=1 fixture_same=1`); each list back after its Cmd+Z (`out_undo=1 in_undo=1`) |
| `no_links` | S43 (K6), no `jl_search` in the layout: the links trial's columns through the overlay; in the plain panel and the `role:browser` panel, the mouse moved over an artist or album text and the track menu built and not shown; then a click on that text in the plain panel, and the double-click interval and a second waited | `texts=2 links=0 hover=0 hands=0 items=0`: the text is there in both, nothing is live, neither Go to item is in the menu; the click selected its row (`selected=1`), nothing waits (`pending=0`), no Show came (`shows=0 browser_same=1`) |
| `cleanup` | as launch 1's | the playlist count back at `base`, the active playlist back |

The column's map of entries by handle marks `queue_map` (a = the tracks queued by handle, b = the rows that hold one, c = the
playlist), only with Browsing on in a role playlist. The verdict is the same `--router-verdict` on the second launch's folder,
with these steps in place of launch 1's and `key_queue` gated on its record and on a `queue_map` mark with at least the 5
tracks, each on a row. The driver prints `Router:` and `Router with role-trio.txt:` and exits 2 if either fails; the report's
"Router" section names the second launch `(with role-trio.txt's panels)`.

**Not verified in the host** (W15): what the core does with `playlist_execute_default_action` on a Now Playing that isn't
active (the design's section 11 item 4: a hands-on check); Space and Return with real playback. (W16): Option+Return as the
window delivers it, through the menu bar first (`key_show` reads the menu's key equivalents instead), and the context menu's
Show in Browser item, which no step opens. (S43, K1, K6): `key_delete`, `browser_drop`, the new `# menu_keys` fields and
`no_links`, until `--router` runs on an archive from K6 on; the keys there go to the view, so what the menu bar takes first is what
`delete_keys=` says.

## Roles

The router's role playlists across a restart, with no playback (W13, `code-reviews/2026-11-05-v2/p7-design.md` section 4 W13,
D211, D212 as K3 replaces it, D217, K15). Two launches on one run copy:

```bash
./Scripts/measure_open_path.sh --roles --label <name> [--component <archived .component>] [--dry-run]
```

Each launch has the 10k fixture active (`prepare-run --active`) and its plan `{"kind": "roles", "part": 1|2, "f10k": {...},
"f50k": {...}}` with `pin_settings` `{"jl.browsing.enabled": 1}`. Part 1 runs on a fresh copy and quits with what it made in
it; part 2 runs on the same copy and removes it. A failed launch of either runs the pair again from a fresh copy. From W14
part 2's copy gets `Scripts/layouts/role-pair.txt` as its layout (`prepare-run --layout`), so its role panels open on what
the startup scan finds; and a third launch, on a fresh copy with role-pair.txt and nothing pinned but what every run pins
(Browsing off), runs the panels trial with `"role_panels": 1` ("Role panels" above). A failed launch 3 runs again on its own. Only
playlists the trial makes are written: Browser and Now Playing (`ensure`, and in part 2 the Browser a Show makes), two
copies of the Browser made as a user's duplicate is (`playlist_get_sideinfo`, then `create_playlist_ex` with it, which
copies the properties: TIDAL's GUID findings of 2026-11-05), named `spl roles copy`, and the recycler's restore of the
Browser. The owner keys stay in the copy, so it is this label's: no `--reuse-run` runs on it. The config overlay stays off
but for `copy_finder`'s `finder_open_behavior`. Nothing starts playback.

Each step writes `# roles_step index= part= step= ok=0|1 why=<reason>|- playing=0|1 guard_stops= <fields>`. A playlist is
named by its GUID's census hash (`gh`, as `# census_pl` and `probe_sandbox.sh census` name it), its properties by an FNV hash
of its side info, which holds its properties and nothing else. `# roles index= part= browser= nowplaying= copy= copies=
playlists= browser_count= copy_props=` is what part 2 and the census between the launches are held against.

| Part | Step | What it does | ok when |
|---|---|---|---|
| 1 | `start` | reads what the start hop left | `browsing_on=1`, an event with `on=1`, both fixtures |
| 1 | `census` | every playlist's two properties and lock | none tagged, no origin, no lock of ours |
| 1 | `ensure` | `ensure` both (UserAsked), then a hop | 2 playlists more at the end, tagged, owner keys written; our lock on the Browser (0x40), none on Now Playing |
| 1 | `show1` | `show` the 10k fixture's tracks | the Browser holds them |
| 1 | `duplicate` | the Browser duplicated with its side info, then a hop | the copy carries the tag with the Browser's side info; the router has it in `jl.browsing.owner.copies`; `roleOfIndex` none (K15); no lock on it; the Browser keeps its role and our lock; no `router_prop` |
| 1 | `show2` | `show` the 50k fixture's tracks | the Browser holds them; the copy's count and side info as made |
| 1 | `remove` | the Browser removed | our lock went with it (none anywhere, the `Instance` let go), `find` names no Browser, the owner key not rewritten, one recycler entry more (its id kept) |
| 1 | `restore` | that entry restored by its id (`recycler_restore_by_id`), then a hop | a new GUID at the end with the role tag (`restored_tag`, p7-design 11 item 7); the router re-linked it (K3: created after the owner's removal, in this session and mode, with the name the Browser had at its removal, BC-F): `find` and the owner key name it, our lock on it (0x40); the copy still a copy |
| 1 | `roles` | `# roles` | the three found, one live recorded copy, its side info as made |
| 2 | `start` | as part 1's | as part 1's |
| 2 | `scan` | what the router's start hop found; `# roles` again; from W14 first waits (up to 3 s) for every role panel to show a playlist | our lock on the Browser before the trial began (`lock_installs` at `trial_begin`), a tagged Browser and Now Playing, one live recorded copy, tagged, `roleOfIndex` none, no lock; from W14 two role panels, the role:browser one on the Browser found and the role:nowplaying one on Now Playing (`role_panels`, `panel_browser`, `panel_nowplaying`, by census hash) |
| 2 | `k3_off` | K3: mode 0 pinned and `browsingChanged`; the Browser duplicated (a second copy, made with Browsing off) and removed | the event with `on=0`, no lock of ours; the copy tagged; no `router_prop`; the copies and owner keys as they were |
| 2 | `k3_on` | mode 1 pinned and `browsingChanged` | no re-link: `find` names no Browser, the owner key still the removed one; both copies recorded, `roleOfIndex` none for both; no lock of ours anywhere |
| 2 | `k3_show` | `show` the 10k fixture's tracks, then a hop | a fresh Browser at the end, tagged, the owner key naming it, our lock on it; both copies' counts and side info as they were |
| 2 | `copy_finder` | K15: `finder_open_behavior` 1 through the overlay; the second copy made active, cleared and filled with its own tracks, as a Finder open replaces the active playlist; then the same with the Browser | the policy read the copy (`finder_detect` 1, no `finder_role_skip`) and kept the Browser's clear from its detector (a `finder_role_skip`, no detect); neither list changed (no undo point, so the copy's override is refused: `copy_undo` is reported) |
| 2 | `cleanup` | mode 0, the overlay off, the playlist active at the start active again, the trial's playlists removed, the queue flushed | 4 removed, the playlist count part 1 started with |

Then `# trial_end index= kind=roles part= status= elapsed_ms= steps= passed= guard_stops=`.

**The verdict**, `probe_report.py --roles-verdict <part 1's folder> <part 2's folder> <launch 3's folder>`, pass or fail and
which: for each part,
the pin, every step and its `ok` (`copy_finder` also on its marks: a `finder_role_skip`, a `finder_detect` with a = 1, no
`finder_exit` acted or cleared), nothing played (no `# guard`, `playing=0 guard_stops=0` everywhere) and nothing recorded (no
`# router_start`, `# default_action` or `# play_pause`); then across the two: part 1's census after holds 3 GUIDs more than
before, the roles line's three, each with its props file; the copy's props file is the same after part 1 and before part 2;
part 2's roles line equals part 1's (`browser`, `nowplaying`, `copy`, `copies`, `playlists`, `browser_count`, `copy_props`);
part 2's cleanup leaves the count part 1 began with; from W14 part 2's scan record has the role panels on what it found
(a record from before W14, with no panel fields, fails), and launch 3 passes the role panels' checks with Browsing off (both
panels "Browsing is off" at each step, the census untouched, nothing played), each named "Launch 3: ...". With no launch 3
the verdict fails on that. Reported, not gated: whether the recycler kept the role tag (11 item 7)
and whether the playlists were loaded at `on_init` in part 2 (11 item 5: part 2's first `# state` line against the scan's
count). The report's "Roles" section holds the checks and those two notes; a failing pair is flagged; the driver exits 2.

**Not verified in the host** (W13: nothing here has run in the app yet): that the host fires `on_playlist_created` for a
recycler restore before the router's refresh, which the `restore` step needs; whether a duplicate made with
`create_playlist_ex` gets an undo point (`copy_undo`).

## Browser replace and the 200k Browser

What a Show into the Browser costs the panel that shows it, at 10k, 50k and 200k, with no playback (W18,
`code-reviews/2026-11-05-v2/p7-design.md` section 4 W18 and section 6). Probe only: nothing in the product changed for it.

```bash
./Scripts/measure_open_path.sh --browser --label <name> [--component <archived .component>] [--dry-run]
```

Three launches, `<label>.browser.r1.app` to `r3`, each on a fresh run copy: `prepare-run --layout
Scripts/layouts/roles-browser.txt --active` the 10k fixture, and `pin_settings` `{"jl.browsing.enabled": 1}`. The layout has one
panel, `simplaylist jl_bind=role:browser`, so the draw records are that panel's, and its open makes the Browser (D211's
PanelOpen, one hop after the router's start event, K17). Three runs give X1's "3 of 3" (section 5's exit item 4). The run copy
keeps the router's owner keys, so it is this label's: no `--reuse-run` runs on it, and its census reads `changed`
(`jl_browsing`), which is the trial's own. Only playlists the router makes are written: the Browser and Now Playing, which
the fork makes; the plan's last trial removes both. Nothing starts playback.

Each plan has three trials:

```json
{"kind": "edits", "label": "browser", "anchor": "top", "visit": "edits", "expect": "any", "expect_art": "any",
 "browser": 1, "f10k": {"name": "probe 10k"}, "f50k": {"name": "probe 50k"}},
{"kind": "flick", "label": "browser-200k", "anchor": "top", "visit": "flick", "expect": "any", "expect_art": "any",
 "browser": 1, "steps": 40, "step_ms": 16, "step_points": 400},
{"kind": "browser", "f10k": {"name": "probe 10k"}, "f50k": {"name": "probe 50k"}}
```

**The edits trial's browser variant** waits (up to 20 s) for the panel to show the router's resolved Browser (K15), records
the playlist active then, which must stay active while the Browser never is (K12), waits for the panel to go quiet, and makes
five Shows through `Router::show`: an undo point, the clear, the add and the origin in one block on main (K18), so one flush
on the panel's bound callback (`b_edits`). Each is a timed step as X1's full replace is: `edit_b` just before the call (`a`
the step, `b` the count it puts in, `c` the count before), `edit_e` once `isEditStepSettled` holds. A Show the router refuses
changes nothing and brings no flush, so its step ends at once, as timed out. The steps, `edit_b`'s `a` (OpenPathTimers.h,
`EditStep`):

| a | Step | What it shows | Before to after | Judged |
|---|---|---|---|---|
| 10 | show, cold tags | the 50k fixture into the Browser the panel made, empty on a fresh copy: the first time a panel reads those tracks' tags in the process, on a run copy that is a fresh clone (cold to the OS cache, as "OS-cold hit" says) | 0 to 50,000 | reported |
| 11 | show the 10k over the 50k | the 10k fixture | 50,000 to 10,000 | X1's rule |
| 12 | show as many tracks | the 50k fixture's first tracks, as many as the Browser holds: another 10k (the 50k fixture starts with `p1`, the 10k with `p2`) | 10,000 to 10,000 | reported |
| 13 | show the 50k over a 10k | the 50k fixture | 10,000 to 50,000 | X1's rule |
| 14 | show the 200k | the 50k fixture's handles four times over: the scratch 200k Browser, its distinct tracks the 50k fixture's (promote-fixtures takes no 200k fixture) | 50,000 to 200,000 | its blocks on main |

The cold Show covers both fixtures (the 10k fixture's sources, `p2` and the start of `p4`, are in the 50k one too: "Fixtures"), so
the two judged Shows read warm tags, as X1's do. Step 13 starts from step 12's 10k, not the 10k fixture: a count change opens the list again where it lands, at its
top, whichever 10k it held (`PlaylistViewportSession::open`, `openWindow`). Step 12 keeps the count, so the panel keeps the old
groups up until validation has read the list (`showsFullLayout`): the grouped-draw rule can't see those stale groups, so the
report holds the time to the whole list's `groups_complete` instead when the path says the old layout was kept.

After each step, and once before the first (step 0):

```
# browser_show  <t_ns>  index= step= result=<jl_router::Result>|- show_us=|- count= expected=|- same=0|1|- holds=0|1|- undo=0|1|- panel_ref= panel_count= panel_opens= active= active_same=0|1 browser_active=0|1 distinct=|- repeats=|- band_ok=0|1|- hash_us=|-
```

`show_us` is the Show call on main, the host's callbacks inside it. `count` is the Browser's, `expected` the list's shown,
`same` whether the Browser holds that list in order, `holds` whether its origin records it (`holdsList`), `undo` whether it
has an undo point. `panel_ref` is what the panel shows by class (`browser`, `f10k`, `f50k`, `other`, `none`, as the bound
steps name them), `panel_count` its rows. `active` is the active playlist by class, `active_same` whether it's the one at the
start, `browser_active` whether the Browser is. `distinct` is the list's different tracks, by handle, and `repeats` 4 for the
200k list. The 50k fixture's `distinct` can be under its count: a track its sources list twice, in two ranges, is one
handle, and the fixture copies the sources as they are.

From W18b two more. `band_ok` says whether the panel's band shows what the probe's own read says it should:
`roleBandText(Browser, label)` with the origin's label while `holds`, plain "Browser" otherwise. The panel compares in
process (`-probeBandShows:`) and only the answer is logged, as the text names a playlist. `hash_us` is the router's order
hash (`trackKey` and `orderHashAdd`) over the list alone, as the Show makes it: a part of `show_us`, timed after `edit_e`,
so `show_us` times what it always did.

**The undo and redo after step 12** (W18b): between step 12's `edit_e` and step 13's `edit_b`, outside every step's window,
the probe calls `playlist_undo_restore` on the Browser, waits as an edit step does (`isEditStepSettled`: a flush, nothing
of the panel's out, a draw and the quiet after it, or the trial's timeout) and reads; then `playlist_redo_restore`, the same
wait and read:

```
# browser_band  <t_ns>  index= step=12 undo=0|1 undo_settled=0|1 undo_changed=0|1 undo_count_kept=0|1 undo_holds=0|1 undo_band_ok=0|1 undo_hashes= redo=0|1 redo_settled=0|1 redo_same=0|1 redo_holds=0|1 redo_band_ok=0|1 redo_hashes=
```

The host's undo puts step 11's 10k list back, the same count, and leaves the origin step 12 wrote (the router trial's
`label_second=1 holds_after_undo=0` says so), so the band must read plain "Browser": a band that remembered step 12's list
past the undo would show the label. The redo puts step 12's list back and the label must come back. `*_changed` and
`*_same` compare the Browser's list with step 12's, `*_holds` is the probe's own `holdsList`, and `*_hashes` the band's
order hashes over the list in the wait (`RouterProbeCounts::bandHashes`), reported only. Step 13 then starts from step 12's
list, as before.

**The flick** with `"browser": 1` scrolls the panel's playlist, the 200k Browser the Shows left, from its top: Flick's 40
steps of 400 pt every 16 ms. Its target is the panel's playlist (`resolved_by=panel`), and its `active_ok` says whether the
panel still shows it, as the Browser is never the active one. Its row in the report's Flick table is `browser-200k`.

**The browser trial** forks the 200k Browser into Now Playing through the installed lock's `execute_default_action(37)`,
called through the `Instance`'s pointer (K2, as the router trial's `fork1`), then cleans up:

```
# trial_begin      <t_ns>  index= kind=browser playlists= mode= browser=0|1
# browser_fork     <t_ns>  index= ok=0|1 why= took=0|1 came=0|1 lock_reached=0|1 result= start=<role>:<item>|none browser_count= np_count= np_same=0|1 browser_same=0|1 fork_us= playing=0|1 guard_stops=
# browser_cleanup  <t_ns>  index= ok=0|1 why= removed= browser_gone=0|1 np_gone=0|1 active_back=0|1 playlists= queue=
# trial_end        <t_ns>  index= kind=browser status=done|exception elapsed_ms= steps= passed= guard_stops=
```

The fork is ok when the lock said it forks, its hop ran, the router's counts say the lock was reached and forked once with
result 0, the recorder has one call at `nowplaying:37`, Now Playing holds the Browser's list in order, the Browser as it was,
and nothing plays. `fork_us` is `RouterProbeCounts::lastForkNs`; the `router_fork` span times the same call, and the report
takes the span. The cleanup pins mode 0 and calls `browsingChanged`, makes the playlist active at the start active again,
removes the Browser and Now Playing by GUID (found while Browsing was on) and flushes the queue: ok when both are gone.

**The panel's work on main** for a Show is the merged blocks of its spans on the main thread from the Show on: `delta` (the
flush, with the open inside it), `rebuild`, `sync`, `cont_hop`, `val_main`, `span_hop`, `find_hop`, `async_hop`, `bld_hop`,
`job_compile`, `restore_deferred`, `apply`, `reload`, `dur_walk`, `out_save`, `frame_cb` and, from W18b, `band`, merged where
they nest or overlap. The longest block, how many and their sum go in the report per Show. The Show call (`show_us`) and the
draws aren't in it: the Show is the router's and the host's, and the draws are the flick's target.

`band` (W18b) is the role panel's band read again, `-refreshRoleBand`: `a` the order hashes made in it, `b` 1 when it shows a
label, `c` the playlist's count. Each Show reads it twice: in the open, nested inside `delta`, and in the flush's tail
(`refreshRoleBandForChanges`), after the delta and the draw, a block of its own. `band_hash` is the label's check over every
track inside it (`SdkRoleReads::orderHash`, `a` the tracks). Before W18b the tail read ran in the flush's unmarked rest and
outside the gate, so a label from before W18b isn't comparable on item 3: w18b0 is the baseline. The report also gives,
per Show, the band's reads, hashes and ms, and for the 200k Show its flush (`cb_flush`) in parts: the delta, the draws
outside it, the band reads outside it, and the rest. Only the reads outside the delta are taken off: the open's nests inside
it, and taking it off again would count it twice.

Only SimPlaylist's own router's Shows are covered. TIDAL and Cloud Streamer each have their own router instance (D218): their
Shows' origin writes never reach SimPlaylist's band memo, so after such a Show the panel's first band read still hashes the
list once. No trial here measures them; remote providers' result lists are small.

**The verdict**, `probe_report.py --browser-verdict <launch folder>`, pass or fail and which:

- the plan pinned mode 1;
- the five Shows ran and settled, none skipped;
- each Show put its list in the Browser (result 0, `same`, `holds`, `undo`, `count` equal to `expected`);
- the panel showed the Browser, all of it, at every record, the active playlist the one at the start and the Browser never
  active (K12);
- steps 11 and 13 held X1's rule (D11): grouped in view under 50 ms from the Show, nothing in view moving after, the whole list
  grouped;
- the 200k list's count is four times the 50k Show's (step 13's record, else step 10's), its distinct tracks are that Show's,
  and it says so: its duplicates are its count less those, 150,000 only when the fixture holds no track twice;
- W18b: each Show's record has `band_ok=1`;
- W18b: each Show's window has at least one `band` read and no `band_hash`;
- W18b: the `# browser_band` record has `undo=1 undo_settled=1 undo_changed=1 undo_count_kept=1 undo_holds=0 undo_band_ok=1
  redo=1 redo_settled=1 redo_same=1 redo_holds=1 redo_band_ok=1`;
- section 6 item 3: every block of the panel's work on main after the 200k Show under 16 ms, the `band` reads in them;
- section 6 item 4: the flick on the Browser settled on it with its longest draw under 16.7 ms;
- the fork at 200k as above, and the cleanup;
- nothing played (no `# guard`, `playing=0 guard_stops=0` at the fork and at the trial's end), and the one recorded Play is
  the fork's, at Now Playing, with no `# default_action` or `# play_pause`.

The report's "Browser replace and the 200k Browser" holds each launch's checks and records, and section 6's targets over the
label's launches, median / highest:

| Item | What | Target | |
|---|---|---|---|
| 1 | the two judged Shows: edit to grouped draw, how many held X1's rule | under 50 ms in each launch | gated |
| 2 | the same-count Show: the old groups up until validation | under 50 ms | reported; over it, section 6's item 2 (a `startOver` delta as Redetect at equal count, in role playlists only) |
| 3 | the 200k Show: the panel's longest block on main | under 16 ms | gated; a miss is W18b, the Browser list policy, as its own logged decision |
| 4 | the 200k flick: the longest draw | under 16.7 ms | gated (phase 7's exit item 5) |
| 5 | the fork at 200k on main | under 50 ms | reported; over it, a phase C item (StartOnly covers repeats) |
| - | the cold-tags Show: edit to grouped draw, and to the whole list grouped | - | reported |
| - | the 200k Show call on main | - | reported |
| - | the 200k: the router's order hash of the list alone (`hash_us`, W18b) | - | reported |

A missing `band_ok`, a Show with no `band` read, or no `# browser_band` line fails its check, "a probe build from before
W18b". The Shows' times are also in "Edits on a large list" under `browser`, where 11 and 13 are judged and the rest shown, and the
flick's in "Flick". A failing launch is flagged. The driver prints `Browser r<n>: pass|fail: ...` for each launch and exits 2
if one fails.

**Not verified in the host** (W18: nothing here has run in the app yet): whether the host's metadb still holds the 50k
fixture's info at the cold Show though no panel read it (the cold Show is the first read by a panel, not a guaranteed read
from disk); how long the host's own add of 200k items takes inside the Show (`show_us` says, unsplit); whether a scroll
through `-probeScrollBy:` stands for a trackpad flick on a 200k list (as under Flick).

## Welcome sheet

The welcome sheet on the first launch of 2.0 (Z5, `code-reviews/2026-11-05-v2/p8-design.md` sections 4 and 6 with L1, L2, L4
and L8; `src/Integration/WelcomeCoordinator.h`). The sandbox clones a pre-2.0 profile, so every run would otherwise see it.
From P9-2 (`p9-design.md`, D250) it asks only about the look: no Double-click choice, and it neither reads nor writes
Browsing's switch. From P9-WP (D310) the panels preview each change of its controls live: every panel that follows the
global style and is in view shows the sheet's look through the Display Style menu's preview session, with nothing
written (`style_preview` marks of kind 4, `Core/OpenPathTimers.h`); Done keeps it after its writes (a commit step, kind 3,
that applies nothing), and Skip, Escape, closing and the quit revert it (kind 2). A panel pinned by `jl_style` has none.

- **The pin.** `pin_settings` pins `welcome_seen` to 1 (answered) in every armed launch unless the plan gives it, as it pins
  the style keys ("Settings: the config overlay", "Plan file"): no run sees the sheet by chance. A JSON `null` for any
  pinnable key unpins it: that key's reads go to the real store, and `# pin_settings` says `key=real`. A welcome run unpins
  `welcome_seen` (on a copy made with `prepare-run --unanswered`), and any display key it expects written, as the sheet's
  writes are checked by reading them back through the same pin-aware read (L8): a key still pinned reads back as its pin,
  the write counts as not taken, and `welcome_seen` isn't written.
- **What a launch notes**, from the coordinator, main thread, never a name or path. Each line is kept in memory with its
  `t_ns` and written by the next flush, as `# first_draw` and `# screen` are: the first comes at a panel's first `landed()`,
  inside a cold trial's open and before its first draw, where nothing waits for a file ("Timing trials"). So a line's place
  in the file says nothing; its `t_ns` does. SimPlaylist's last flush, at quit, comes after `stopWelcome`, so a quit's
  `welcome_end` is written too. A trial that waits for a line (Z6) waits in process, not on the file. The lines:

```
# welcome_check  <t_ns>  reason=answered|scheduled|no_panel|hidden|busy|showing|quitting
# welcome_shown  <t_ns>  kind=auto|prefs host=classic|shell|- panels=<n>|- chosen=<i>|- pre_style=<n> pre_size=<n> size_key=display_size|grid_tile_size
# welcome_end    <t_ns>  outcome=done|skip|closed via=key|button|quit|window|exception writes=<keys>|- readback=ok|<key>|-
```

  `welcome_check` comes at the first `landed()` of any panel (`answered` with the pin, then nothing more in that launch;
  `scheduled` when unanswered, the check due 1 s later) and at every check after that while unanswered (`no_panel`,
  `hidden`, `busy` wait for a trigger; `quitting` and `answered` end it for the process). `kind` is `auto` for the automatic
  sheet (L1: no install kind) and `prefs` for the one Preferences' Welcome Sheet button shows (Z7), which goes on the
  Preferences window with `host=- panels=- chosen=-`; no plan presses that button, so a `prefs` line in a run is a fault. For
  the automatic sheet `panels` is the panels remembered and alive, `chosen` the index of the one the sheet went on. `pre_*` are what the controls preselect from the values read when it
  showed (`pre_size` is the size pop-up's value: the tile size in Grid, the row size otherwise). `writes` names, in order,
  the keys written (`display_style`, `display_size`, `grid_tile_size`, `welcome_seen`; never a `jl.browsing` key), the unconfirmed
  one last; `readback` is `ok` or the first key that didn't read back, after which nothing was written.
- **Every launch with a panel and the default pin** has exactly one `# welcome_check reason=answered` and no
  `# welcome_shown`. A launch with no panel has no `welcome_check`.
- **The hook.** `simplaylist::probeWelcomeSheet()` is the sheet while it's up. Its `OpenPathProbe` category drives it:
  `-probeChooseStyle:size:` sets the controls as clicks do (each action previewed on the panels as a click's is, D310), `-probePressReturn` and `-probePressEscape` send key-downs
  through the sheet's window (Return first, on a window that isn't key, takes AppKit's key step for the default button
  (D303), then clicks Done itself when the event didn't end the sheet and Done was what Return presses, and says what it
  saw: `welcome_return` under "Welcome trial", D292), `-probeRenderPNG:` draws its content (fixed texts) into a PNG. Z6's
  `welcome` trial ("Welcome trial") uses them; no other plan does.
- **The writes it saw** (Z6, p8-design L5): from a `welcome_shown` to the next `welcome_end`, the probe keeps every config
  write the component's own write hooks get (the overlay's, `noteConfigWrite`, whether or not the overlay takes it), and that
  `welcome_end` adds, at the same `t_ns`:

  ```
  # welcome_writes  <t_ns>  keys=<names, in order>|-
  ```

  A name is SimPlaylist's key without `foo_simplaylist_mac.` or a suite key by its full name (`jl.browsing.enabled`), as
  `welcome_end`'s `writes` names them, and a key that holds a playlist's GUID or name only by its family, as the census
  names them (`anchors`, `v1anchors`, `v1cache`, `jl_other`, `other`: `OpenPathProbeCore.h`'s `welcomeWriteName`, with a table
  test). A write of the value a key already holds changes no file, so the census can't see it; this line can.
- **The fault** (Z6, L5): with the plan's `"welcome_fault": "extra_write"`, Skip also writes `display_size`, a size other than
  the one read when the sheet showed, before `welcome_seen` (`WelcomeCoordinator.mm`, compiled into probe builds only). It
  is the welcome trial's negative control; no other plan has it.
- **In the host**: "Welcome trial" has the runs and the negative controls, and what they have shown so far.

## Welcome trial

The welcome sheet driven in the sandbox, with no playback (Z6, `code-reviews/2026-11-05-v2/p8-design.md` section 6 with L1-L5
and L8; P9-2, the look only). Probe and scripts only: the normal binary has none of it.

```bash
M=./Scripts/measure_open_path.sh
$M --welcome skip --label z6-skip --dry-run
$M --welcome skip --label z6-skip          # and done, style, quit, pair, mode-one
$M --welcome skip --welcome-fault pinned --label z6-np         # negative controls: each must exit 2
$M --welcome skip --welcome-fault extra_write --label z6-xw
```

**A run** is three launches on one fresh copy, with base's layout unless the run names one:

1. **Launch 0** primes the copy: `{"kind": "smoke"}`, the sheet pinned answered as in every run, so phases 2-7's first-launch
   migrations (the schema, column ids, `pre_ids`, anchors by GUID) come here and not in the launch the verdict judges (L3).
   The driver runs `probe_sandbox.sh smoke-check` on it. In mode-one `prepare-run --seed-browsing 1` comes first, so the
   copy holds `jl.browsing.enabled` at 1 from launch 0 on, as a tester's daily profile does (D250).
2. `prepare-run --unanswered` takes `welcome_seen` out of the copy (L4), whatever the clone held.
3. **Launch 1** has the welcome trial, with `welcome_seen` unpinned (`pin_settings` `null`), and every key the run expects
   written unpinned too: the sheet reads each write back through the pins (L8), so a pinned key's write counts as not taken.
4. **Launch 2** keeps those pins, so the answer is read back as the next launch reads it (L6): smoke, and in skip and done
   listops first (`prepare-run --active` the 10k fixture, the host's switch, then listops), the runs whose listops the
   orchestrator holds field for field against launch 2 of a run with the same three launches, `--welcome skip
   --welcome-fault pinned` (L8, D292: `probe_report.py <out> --label <label> --compare <that label>`, which the driver
   prints; the pinned run's driver prints the same with its own label as the reference). Not against p4-base: every launch
   adds the host's `file://YES` to the playlist active at launch (the `YES` of the launch's `-ApplePersistenceIgnoreState
   YES`, taken as a file), so on this copy's third launch listops' cleanup shows that playlist two items longer than
   p4-base's one launch did: `view_count` and `view_focus` 2 more, `view_sel` on its last item. In quit, smoke and then a
   welcome trial that only waits for the sheet again and leaves it up. The driver runs `smoke-check` on it.

The copy holds `welcome_seen` and what the sheet wrote, so it is the label's: no `--reuse-run` runs on it. A failed launch runs
all three again from a fresh copy (the two-attempt rule). The runs, and what launch 1 must write:

| Run | Layout | Unpinned beside welcome_seen | The trial | expect.writes |
|---|---|---|---|---|
| skip | base's | - | another style and row size, previewed (`preview` 1), Escape; the panel back as the sheet preselected (`applied`) | welcome_seen |
| done | base's | - | Return, nothing changed, so nothing previewed (`preview` 0) | welcome_seen |
| style | base's | display_style, display_size | another style and row size, previewed, Return; the panel keeps them with nothing drawn again (`applied`) | display_style, display_size, welcome_seen |
| quit | base's | - | another style, previewed, then the quit with the sheet up, which reverts it | none |
| pair | welcome-pair.txt | - | two panels, one sheet, another style previewed on both, Escape; both back (`applied`) | welcome_seen |
| mode-one | base's, the switch seeded at 1 | display_style, jl.browsing.enabled | another style, previewed, Return, kept (`applied`); the store still holds the switch at 1 and the router reads it as off (`real_mode` 1) | display_style, welcome_seen |

L1 cut the `new` run (no install kind in 2.0). P9-2 took the browsing, browsing-role and browsing-preset runs out with the
sheet's Double-click choice (and `Scripts/layouts/welcome-role.txt` with them), renamed classic to done and added mode-one.
P9-WP (D310) gave skip and pair a change to preview before their Escape, and skip, pair and mode-one `applied`.
On base (a profile from before 2.0: List, Normal rows) the other look is Rows with Large rows, the design's runs; on another
clone the trial chooses relative to what the copy holds, and the verdict checks relative to that too (L4).

**The trial** (`OpenPathProbe.mm`, `runWelcomeTrial`):

```json
{"kind": "welcome", "run": "style", "action": "skip|done|quit", "via": "key|button",
 "style": "keep|other", "size": "keep|other", "applied": 1,
 "expect": {"writes": ["display_style", "display_size", "welcome_seen"], "outcome": "skip|done|closed", "via": "key|button|quit",
            "pre_style": "real", "pre_size": "real", "router_marks": 0, "panels": 2, "sheet_again": 1, "real_mode": 1,
            "preview": 0|1}}
```

From the first draw it reads the real store, past the pins and the overlay (`welcome_seen`, Browsing's switch
`jl.browsing.enabled`, the style and both sizes; two reads with defaults at the ends of the range, so a missing key reads
`-`), and waits up to 10 s for the sheet (`simplaylist::probeWelcomeSheet`), else it ends `no_sheet`. Half a second after it
shows, it draws its content into `welcome-<action>.png` in the launch's folder (fixed texts, no playlist data), sets the
controls as clicks set them, each by its pick (`keep`, the field's default, or `other`: Rows unless the real style is Rows
and then List, Large unless the real size of the key the chosen style shows is Large and then Compact; `welcomeTrialChoice`,
with a table test). When that moves a control from what the sheet preselected (the style, or the size the chosen style's
size pop-up shows), the panels preview it (D310): up to 10 s for every shown panel to preview the sheet's look and draw the
chosen style and size, then 300 ms with no draw, and `welcome_preview` says what it found, the writes the hooks kept since
the sheet showed among it. Then it notes `welcome_answer` and answers: Return or Escape as key-downs through the sheet's
window (`via` key), or a click on Done or Skip (`via` button). AppKit makes no window key in an app in the background, where the sandbox's process runs, and
gives a default button its Return only while its window is key: ordering the window in (`-[NSWindow
_doWindowWillBeVisibleAsSheet:]`) and resigning key clear the default button cell's key equivalent, the cell still the
default button, and `-becomeKeyWindow` gives it back (`_enableEnablingKeyEquivalentForDefaultButtonCell`). A user's sheet
is key, so its Done has Return; the sandbox's never is (D303). So on a window that isn't key, Return first takes that same
step, a private AppKit method looked up by name in probe builds only, which gives back the default button cell's Return
and nothing else (with no default button, which AppKit drops when Done's key equivalent is cleared or another before the
sheet is ordered in, it gives nothing back). Then it reads whether Done is what Return presses (its key equivalent Return
and the window's default button; while Return is parked, Done stays the default button with no key equivalent, so both
are read) and, when the key event
didn't end the sheet and Done was, enabled, clicks Done itself as a key (D292), and notes what it saw in
`welcome_return`. With action `quit` it leaves the sheet up (after its preview), and the plan's quit ends it as Closed,
the preview reverted. Then up to 5 s for the end, the real store read again (the switch with it, for the verdict) and the
router's mode as it applied it (`router_on`, `simplaylist::browsingOn()`); with `applied`, up to 10 s for every shown panel
to draw what the answer leaves with no preview session left (Done the chosen style and size, Skip what the sheet
preselected), then 300 ms with no draw from the end or its last draw. A spec it can't read is a `# trial_error reason=bad_spec`, which stops the driver. Its lines, with the
coordinator's own ("Welcome sheet"):

```
# trial_begin         <t_ns>  index= kind=welcome action= via= style= size= playlists= real_seen= real_mode= real_style= real_size= real_tile=
# welcome_png         <t_ns>  status=ok file=welcome-<action>.png | status=failed reason=no_render
# welcome_choice      <t_ns>  index= style= size= pre_style= pre_row= pre_tile= set=0|1
# welcome_preview     <t_ns>  index= settle=ok|timeout waited_ms= style= want_style= size= want_size= panels= previewing= matching= writes=<keys>|- draws=
# welcome_answer      <t_ns>  index= action= via=
# welcome_return      <t_ns>  index= key_window=0|1 unparked=0|1 event=0|1 default_before=done|none|other default_after= key_before=return|none|other key_after= enabled=0|1 pressed=0|1 ended=0|1
# welcome_keys        <t_ns>  index= welcome_seen= jl_browsing_mode= display_style= display_size= grid_tile_size= router_on=0|1
# welcome_applied     <t_ns>  index= settle=ok|timeout waited_ms= style= want_style= size= want_size= panels= previewing= matching= draws=
# trial_end           <t_ns>  index= kind=welcome status=ok|no_sheet|timeout|ended_early|error elapsed_ms= guard_stops=
```

`real_mode` and `jl_browsing_mode` are `jl.browsing.enabled` as the store holds it (the field keeps its name from before
P9-1's rename). `size` in `welcome_choice` is the size pop-up's item for the chosen style (the tile size in Grid, the row
size otherwise); `playlists` is a count. `welcome_preview` comes only when the choice moved a control (D310): `style` and
`size` are the first-drawn shown panel's (the size its style's size pop-up names: the tile size in Grid, the row size as
drawn otherwise, through the controller's `probeAppliedLook`), `want_*` the choice's, `panels` the shown panels,
`previewing` those with the sheet's preview session under way, `matching` those drawing the wanted style and size, `writes`
the writes the hooks kept since `welcome_shown`, by name or family as `welcome_writes` names them. `welcome_answer` comes
right before the answer; the verdict's window for what the answer leaves opens there. `welcome_applied` has
`welcome_preview`'s fields for what the answer leaves. `welcome_return` comes only for Done by key, right after the answer (D292):
`key_window=1` when the sheet's window was key; `unparked=1` when AppKit's key step gave Done its Return back (D303);
`event=1` when the key event ended the sheet; the window's default button (`done`, `none` or `other`) and Done's key
equivalent (`return`, `none` or `other`) before the event (after the key step) and after the answer; Done `enabled`;
`pressed=1` when the probe clicked Done; `ended=1` when the sheet has ended. Nothing is a name or a path.

**The verdict**, `probe_report.py --welcome-verdict <launch 0> <launch 1> <launch 2>`, which the driver prints and exits 2 on
when it fails, and the report's "Welcome sheet" section, check by check:

- launch 0 pinned `welcome_seen=1`, its checks all `answered`, no sheet;
- launch 1 read `welcome_seen` from the real store, which held none at the trial's start; the trial ended `ok`;
- exactly one sheet, `kind=auto` (on at least `panels` panels where the plan says, pair's 2);
- the controls preselected what `expect` says (`real`: from `trial_begin`'s real values, by `welcomePreselection`'s rules);
- it ended with `expect`'s outcome and via, `readback=ok` (`-` when Closed);
- Done by key (done, style, mode-one): one `welcome_return`, which passes when it says `ended=1`, by the key event or by
  the probe's click on Done. What it rests on is the note's fields, whether AppKit's key step gave Done's Return back
  (D303), and which way it ended, or why the probe didn't click (Done not what Return presses before the event, the window
  not key and the key step giving nothing back, or Done disabled): from that the orchestrator's sandbox run decides whether
  Return fails for users too, Done with no Return once its window is key being a product fix (D292);
- the live preview, by `expect.preview` (D310): with 1, one `welcome_preview` that settled with at least one shown panel
  (`expect.panels` where the plan says), every one previewing and drawing the choice, `writes=-`, and from `welcome_png`
  (noted right before the controls are set) to it, `style_preview` look steps (kind 4) whose classes hold those the change
  brings (the style 2, a row size 3, a tile size 2), no `settings_applied` with classes and no `job_compile_b` or
  `rebuild_b`; with 0, no `welcome_preview` and no `style_preview` from `welcome_shown` to `welcome_end`;
- `welcome_end`'s `writes`, and `welcome_writes`' `keys` (L5), each equal to `expect.writes`, in order;
- `welcome_keys`: `welcome_seen=1` and each other written key the value chosen, every key not written what the store held at
  the start (none for quit, whose sheet stayed up);
- launch 1's census judged exactly, with no migration allowance (L3; a census before with no schema key fails): the codes
  each write must make (`spl:<key>`), and nothing else but the `*` lines and the plan's trial kinds' of the two allowances
  files;
- in every run (P9-2): `welcome_keys`' `jl_browsing_mode` equal to `trial_begin`'s `real_mode` (in quit, whose sheet stays
  up and has no `welcome_keys`, the census alone says), and no `jl:` or `jl_browsing` census delta in launch 1 or 2;
- `real_mode` (mode-one's 1): the store held the switch at that value at the trial's start, so the seed took;
- `router_marks` 0 (every run): Browsing off, either pinned to 0 or, in mode-one, unpinned with `router_on=0`, and no
  `router_lock` or `router_prop` mark (L2);
- `applied` where the panels previewed (`expect.preview` 1, or a `welcome_preview` line; D310), from `welcome_answer` to
  `welcome_applied`, which settled with every shown panel drawing what the answer leaves and no preview session left: Done,
  the keep's step (`style_preview` kind 3) and no `style_preview` or `settings_applied` with classes, so nothing was drawn
  again and nothing reverted (Done's SettingsChanged found the panels showing what it stored); Skip, a revert step (kind 2)
  whose classes hold those the change brought and no `settings_applied` with classes; either way no `job_compile_b` or
  `rebuild_b`;
- `applied` where nothing previewed (a launch from before D310): the panel drew the chosen style; from the answer
  (`welcome_answer`, or before D310 the probe's `welcome_choice`, which came right before it) to `welcome_applied`, a
  `settings_applied` whose classes hold every class the writes bring (`display_style` and `grid_tile_size` kLayout, 2;
  `display_size` kAppearance and kLayout, 3), and no `job_compile_b` or `rebuild_b`. Not from `welcome_end`: the coordinator
  posts SettingsChanged inside its writes, so the panel applies them and marks `settings_applied` before it notes
  `welcome_end` (D306);
- quit with `expect.preview` 1: from `welcome_preview` to the quit's `welcome_end`, a revert step (kind 2) with classes: the
  coordinator reverts the panels before it notes the end, at the quit before the panels save their positions (D310);
- launch 2: its checks `answered`, no sheet, and its census untouched; in quit the sheet once more and its quit Closed with
  nothing written;
- nothing played: no `# guard` line in any of the three, no Play recorded, each welcome trial's `guard_stops=0`.

The report's Flags also hold, for every label, a launch with no welcome trial in its plan that showed the sheet or noted a
`welcome_check` other than `answered` (the P8-B tip's classic check: `reason=answered` in every launch, no `welcome_shown`).

**Negative controls** (L5), on Z6's own archive, each with `--welcome skip`, each must exit 2: `--welcome-fault pinned`
keeps the default pin in launch 1 (no sheet: `no_sheet`, and the verdict names the unpin, the end, the sheet, the writes and
the census), and its launch 2 listops is the reference skip's and done's are held against (D292, above);
`--welcome-fault extra_write` puts the probe's fault in launch 1's plan, with `display_size` unpinned so the extra write
reads back and `welcome_seen` follows (the verdict names both lists of writes, the store and the census, and from D310 the panel not back on what the sheet preselected: the revert shows the extra row size as stored); a plan with a
wrong `expect.writes` is `probe_report_check.py`'s fixture.

**Not verified in the host**: the live preview (P9-WP, D310) until the runs on its archive; before it skip, quit and pair
had no change to preview or changed only the style with nothing previewed. **In the host** (the gate checkout's runs): skip, quit and pair passed at d3f3505a (D303, `p9u-w-*`), quit's two launches with
the sheet attached at the quit among them, and the pinned reference and `extra_write` failed as controls must; done and mode-one
passed at 16410813 (D306, `p9v-w-*`), Return reaching Done after AppKit's key step (`key_window=0 unparked=1 ended=1`), done's
listops the same as the pinned reference field for field. **Not verified in the host**: the style run, which has never passed
(below), until it runs on an archive from P9-WS (f30a8184) on. At the P8 tip the classic run timed out: its Return, then a click
on the default button cell read after the event, never ended the sheet. At d3f3505a the done and mode-one runs read
`key_before=none default_before=done` and timed out too: AppKit's parked Return in a window that isn't key, which the unit test
reproduces with the sheet attached in a process in the background; a user's key sheet has it back (D303). At 16410813 the style
run failed only `applied` (D306): the panel drew Rows and marked `settings_applied` of classes 3 (the style's kLayout and the
row size's kAppearance) 27 us before `welcome_end`, inside the coordinator's writes, where the check's window, then opened at
`welcome_end`, didn't look. The product applied both; the window opens at the answer since.

## Browsing hidden

P9-1 (`code-reviews/2026-11-05-v2/p9-design.md`, with N11 and N16; D250): Browsing is built but no install can turn it on.
`kBrowsingOffered` is false, so the play router reads its switch, `jl.browsing.enabled`, as a probe's value when there is
one (its pin, or a value the overlay holds) and as 0 otherwise, never from the store; the old key, `jl.browsing.mode`,
which a tester's daily profile holds at 1, isn't read at all. Only a probe value turns Browsing on: the router, roles and
browser trials, the role steps and the roles shots pin it to 1 as before, and every other plan pins it to 0.

**Since U2-2 (D496)** the build offers Browsing (`kBrowsingOffered` true): an unpinned switch is read from the store. The
trial stays in the classic set (S15) for what still holds: the old key never counts. `trial_begin` says `build_offered=1`,
and then both bands must say "Browsing is off" with [Turn On…] (`band_buttons=2`) rather than no button; `legacy` and
`offered-legacy` pass on every other check as before, and `new` reads 1, so it is a negative control like `offered-new` and
its verdict must fail.

`measure_open_path.sh --browsing-hidden <run> --label <name>` shows it, with no playback: one launch on a fresh run copy
with `Scripts/layouts/browsing-hidden.txt` (a plain panel beside a role:browser and a role:nowplaying panel), the 10k
fixture active, and `pin_settings` `{"jl.browsing.enabled": null}`, so no pin holds the switch. The run says what
`prepare-run` seeds and whether the plan has `browsing_offered`:

| Run | Seed | `browsing_offered` | What the verdict wants |
|---|---|---|---|
| `legacy` | `--seed-legacy-browsing 1` | no | stored `-` (the new key absent), legacy 1, read 0 |
| `new` | `--seed-browsing 1` | no | stored 1, read 0 |
| `offered-legacy` | `--seed-legacy-browsing 1` | true | stored `-`, legacy 1, read 0: the old key doesn't count even where the build would read the store |
| `offered-new` | `--seed-browsing 1` | true | the negative control: it reads 1 and turns Browsing on, so its verdict must fail (exit 2) |

The trial (`browsing_hidden`) waits up to 10 s for the router's start hop, the plain panel showing the fixture, and each
role panel's band past `waiting`; reads the switch; then sends Option+Return through the plain panel's `keyDown:` with
its third track clicked (K2's default-action recorder, so nothing plays):

```
# trial_begin      <t_ns>  index= kind=browsing_hidden seeded=new|legacy value= offered=0|1 build_offered=0|1 playlists=
# browsing_hidden  <t_ns>  index= settle=ok|timeout waited_ms= stored= legacy= read= on= applied= role_panels= bands= band_buttons= show_item= opt_return= playlists_before= playlists_after= locks= lock_installs= props= shows= playing= guard_stops=
# trial_end        <t_ns>  index= kind=browsing_hidden status=ok|no_panel|error elapsed_ms= guard_stops=
```

`stored` is the real store's `jl.browsing.enabled` and `legacy` its `jl.browsing.mode`, each past the pins and the overlay
(`-` for a missing key); `read` is what the router reads (`browsingModeRead`), `on` the router's cached mode, `applied`
whether its start hop has run. `bands` is the role panels' band states in the layout's order and `band_buttons` how many show
a button; `show_item` whether the plain panel's track menu would offer Show in Browser (the menu's own read); `opt_return` is
`played` (one default action recorded, no Show), `shown` (SimPlaylist's own Show reached the router), `none` or `more`.
`lock_installs` and `props` are the router's since the process began.

`probe_report.py --browsing-hidden-verdict <folder>` passes when: the trial ran and settled; stored and legacy are what the
plan's seed says; read 0, on 0, applied 1; two role panels, both `browsing_off`, no button (two with `build_offered=1`); `show_item=0`;
`opt_return=played`; the playlist count unchanged, no lock, no router lock install or property write (and no `router_lock` or
`router_prop` mark); the census untouched (so no playlist added, no `jl:` delta); nothing played.

**In the host** (D301, 9d9ef06d's archive, `p9t-bh-*`): `legacy`, `new` and `offered-legacy` passed, and `offered-new` failed as
the control must.

## Preferences

P9-4 (`code-reviews/2026-11-05-v2/p9-design.md`, P9-D7, P9-D8, N14): the Preferences page in cards, laid out by the
SDK-free `UI/SimPlaylistPrefsPage` with every control of `Core/PrefsControls.h` carrying its row's id as its identifier, and
the Custom Columns page in the same 660 pt frame, as is the Columns page from K3 on (unified-search S44) and the Behavior
page from S47 on, which took the Behavior and the Browsing and Search card from SimPlaylist's page. Since P10-2
(D339) SimPlaylist's page shows two, three or four columns as
the pane's width allows (`columnsForWidth`: the scroll view's width less a legacy scroller's, a column more 16 pt past
where it fits, one fewer once it doesn't), and a change of count only moves its views. Opening the page writes nothing:
loading only reads, and a pattern field's end of editing saves only text that differs from the preset as stored (the
library sort field's saves and sorts again only when its pattern changed), so a field the window focuses by itself writes
nothing as the window closes.

`measure_open_path.sh --prefs --label <name>` shows it, with no playback: one launch on a fresh run copy with the 10k fixture
active, its plan `{"kind": "prefs", "drive": true}`. From the first draw the trial (`prefs`):

0. Waits for the launch to settle before anything opens or counts (D309, P9-PQ): every `kSettledPollMs` until
   `OpenPathProbeCore.h`'s `isPrefsLaunchSettled` holds, up to the trial timeout (60 s), then `# prefs_settle`. It holds when
   no panel has work out (`workPending` on every panel: the job whose answer holds the viewport to its anchor and saves it,
   `cont_save`), no host note waits for its flush (a switch saves the outgoing anchor) and the panel from the first draw
   has settled as `waitForPanelQuiet` waits (`isSettled`). Before P9-PQ the count began at the first draw, and on some
   builds (0014d62a three times of three) the panel's continuation saved its anchor 64 ms into it: the launch's write, not
   the page's. A timeout or an error goes on to the count all the same, and nothing is left out of the count: a write the
   pages cause, an anchor's included, still fails the open.
1. With the overlay off and `g_recordConfigWrites` on, makes `SimPlaylistPreferencesController`,
   `SimPlaylistBehaviorPreferencesController` (S47), the Custom Columns page and the Columns page (K3; both
   `SimPlaylistColumnsPage`), each in a borderless window far off screen at its page's size (never ordered in),
   makes the header pattern field first responder and lets it go (`makeFirstResponder:nil`), watching for its
   `NSControlTextDidEndEditingNotification`, and the same with Behavior's library sort field (enabled for it, as UI state
   only, and set back after). 1 s later (past the 0.5 s debounced save) it writes each page's layout report and
   the renders `prefs-main-light.png`, `prefs-main-dark.png`, `prefs-behavior-light.png`, `prefs-behavior-dark.png`,
   `prefs-columns-light.png`, `prefs-columns-page-light.png` and
   `prefs-columns-page-dark.png` next to the plan, then lets the
   controllers go and counts every config write the hooks saw since the first was made. The renders show the clone's
   playlist names and a track preview: they stay in the probe's out folder and are never committed or quoted.
   Before the controllers go, Try JL Shell (P9-10's Sandbox part), all of it inside that count:
   - the card as the page opened with it, against the row `Core/ShellTrialCard.h` gives its own inputs (the trial's files,
     the shell's services; `probeShellCardInputs`) and the gate jl_dependency asks for (`probeShellGateWanted`);
   - then, a hop apart, the card laid out from each of `OpenPathProbeCore.h`'s `kPrefsShellCases` through the controller's
     probe override (`probeShowShellCardInputs:gate:`): every mode of the shell trial, LayoutChanged included, with and
     without `jl_shell` resolving, an older shell loaded beside the gate's update, the notes the page's own switch or
     restore leaves (main_restart() false after either, and RecordNotRemoved with [Restart foobar2000]), and since P9-L
     InShell with no layout file before the switch (the way back by hand deletes `UI-Layout.txt`) and InShellEdited with
     `UI-Layout.txt` removed (nothing to keep, N7). Each case gives the
     whole page's layout report (the window follows the page's height), the card against its row and gate, and the card
     cut from the page's render light and dark, `prefs-shell-<case>-light.png` and `-dark.png`. Its inputs fill in what the
     files would with ShellTrialFiles' own wording, and the profile folder and a record's time as the app shows them,
     worked out at run time: the renders show the profile's path, so they stay in the out folder too;
   - then the override off, and the card again on its own inputs.

   jl_dependency's own footprint, which neither the hooks nor the census see, is read at the trial's start and again at the
   count: the values its config domain holds (`jl.dependency.*`, the resume note an install leaves), counted and hashed by
   name with each typed read of each value, and its work folder beside user-components (`.jl-install`, found as
   JLComponentInstaller finds it), its top entries counted and every entry below it hashed by path, kind and size (lstat,
   no link followed). Before P9-L only the two counts were compared, so a value or a file size that changed while its count
   stayed passed. The gate's refresh on open only reads.

   1c. Then, in one turn and still inside the count, the columns (P10-2). The main page and every Try JL Shell case above
   are laid out in a 660 pt window, so at 2 columns. The header pattern field is made first responder (its text is never
   changed, so letting it go saves nothing), its `NSControlTextDidEndEditingNotification` watched. Then SimPlaylist's
   window goes, twice as high as the page at 2 columns for 3 and 4 (one tall card can keep the page as high at every count,
   and the shorter page's place needs a window above it) and as high as the page for 2, to
   `paneWidthForPageWidth(pageWidth(3) + kColumnHysteresis)` (`3`),
   `paneWidthForPageWidth(pageWidth(4) + kColumnHysteresis)` (`4`), `paneWidthForPageWidth(pageWidth(4)) - 1` (`3down`)
   and `pageWidth(2)` (`2`): with macOS 27's 17 pt legacy scroller 1011, 1329, 1312 and 660 pt. After each, the page's
   layout report (`page=cols_<at>`) and a `prefs_columns` line: the columns shown, whether the page still holds the same
   views in the same order, whether the field's editor is still the window's first responder inside the field, whether a
   page shorter than the window shows from its top, and at `2` whether every view is back where it was before 1c. At `3`
   and `4`, `prefs-cols3-light.png` and `prefs-cols4-light.png` (the clone's playlist names: they stay in the out folder).
   Then the field is let go and its notices counted.
2. With `"drive": true`, turns the overlay on (nothing reaches `config.sqlite`), makes a new SimPlaylist page and a new
   Behavior page, and for each row finds the control by its id on the row's own page, sets another value (the next item,
   the other state, 40 px more) and sends its action, the keys its handler wrote in that call held to the row's
   (`prefsDriveExpectedKeys`: the row's key; Album Art's size also `group_column_width` when the fit changed it); then
   sets it back the same way and takes its keys out of the overlay. `sort_library_selection` isn't driven: its handler
   sorts the library selection playlist.
   Then "Use different pattern for the group" (P9-6): its box is clicked twice through its own action, from the state the
   page shows to the other and back, so once ticked and once unticked. After each click it reads the keys the click
   wrote, the overlay's `group_presets` (the active preset's `grouping_pattern_enabled` and `grouping_pattern`, from the
   JSON itself) and whether the field takes input, then waits for the panels to detect again as a timed trial waits (a
   rebuild and `groups_complete` since the click, the draw after it and quiet, up to the trial timeout). `group_presets`
   leaves the overlay after the second click. A box that can't be ticked (the active preset has no header pattern) is
   logged and not clicked.
3. Reads the Behavior page's search mode and split (S43's K5, `prefs_search_rows`): under the engine's pop-up, shown as it
   is, and both following their keys written in the overlay with the settings notification. Then enables List controls and
   checks Album spacing alone for Inline, then both controls for Above tracks or Album art aligned. Restores the original
   header style and display controls.

Then the overlay goes off and `SimPlaylistSettingsChangedNotification` is posted, so every panel reads the real settings
again.

```
# prefs_settle   <t_ns>  index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1
                         (or status=error waited_ms=, after a trial_error)
# trial_begin    <t_ns>  index= kind=prefs drive=0|1
# prefs_layout   <t_ns>  index= page=main|behavior|columns|columns_page page_w= page_h= columns= cards= help= help_texts=
                         overlaps= outside= cut= preview_cut=
# prefs_png      <t_ns>  status=ok file=<name> w= h=          (or status=failed reason= file=)
# prefs_shell    <t_ns>  index= case=open mode= notice= resolves=0|1 version=0|1 card=0|1 gate=0|1 want_gate=0|1 lines=
                         want_lines= texts=0|1 buttons= want_buttons= card_h=
# prefs_layout   <t_ns>  index= page=shell_<case> ...          (then for each case: its layout line,
# prefs_shell    <t_ns>  index= case=<case> ...                 its card,
# prefs_png      <t_ns>  status=ok file=prefs-shell-<case>-light.png w= h=      and its renders, -light and -dark)
# prefs_shell    <t_ns>  index= case=back ...                   (the override off)
# prefs_layout   <t_ns>  index= page=cols_<at> ...              (1c, for at 3, 4, 3down and 2: its layout line,
# prefs_columns  <t_ns>  index= at=3|4|3down|2 want= window_w= clip_w= columns= page_w= page_h= views=0|1 editor=0|1
                         ended= top=0|1|- back=0|1|-              its step,
# prefs_png      <t_ns>  status=ok file=prefs-cols<n>-light.png w= h=          and at 3 and 4 its render)
# prefs_columns  <t_ns>  index= at=end field=0|1 took=0|1 enabled=0|1 ended=
# prefs_dep      <t_ns>  index= keys_before= keys_after= keys_h_before= keys_h_after= folder_before=none|present:<entries>|error
                         folder_after= folder_h_before=<hash>|- folder_h_after=
# prefs_open     <t_ns>  index= writes= keys= field=0|1 editor=0|1 ended= behavior=0|1 sort_ended= columns=0|1
                         columns_page=0|1
# prefs_control  <t_ns>  index= id= kind=popup|checkbox|slider found=0|1 keys= expect= ok=0|1 back=
# prefs_control  <t_ns>  index= id= kind= skipped=acts_beyond_config
# prefs_click    <t_ns>  index= control=group_pattern found=1 enabled=1 on=0|1 field_enabled=0|1 keys= in_overlay=0|1
                         flag=0|1|- pattern_set=0|1 field_same=0|1 kept=0|1 prefilled=0|1 completions= settle=ok|timeout
# prefs_click    <t_ns>  index= control=group_pattern found=0          (or found=1 enabled=0, with no click)
# prefs_search_rows <t_ns> index= found=0|1 order=0|1 shown=0|1 follows=0|1 back=0|1
# prefs_rule     <t_ns>  index= header_display= spacing=album|both|none
# prefs_drive    <t_ns>  index= rows= driven= skipped= ok=
# trial_end      <t_ns>  index= kind=prefs status=ok|no_page|error elapsed_ms= guard_stops=
```

`prefs_settle` is step 0's last look: `waited_ms` since the first draw's wait ended, `panels` how many it looked at, `work`
a panel's work out, `changes` a host note waiting and `quiet` the panel from the first draw settled; `status=ok` says none
was out and it was. `trial_begin` is where the count begins.
`prefs_layout` is `-layoutReport`: `overlaps` counts pairs of shown controls whose frames intersect and pairs of cards;
`outside` views past the page's edges and controls in no card (the title row aside); `cut` labels, checkboxes and buttons
that show less than their whole text: a line too narrow, wrapped lines too low, or more lines than a label limited to some
may show (a checkbox title too long for a card wraps onto a second line). Before P9-Q a label limited to its lines (the line
under a pattern field) wasn't asked, so the library sort note, cut at its second line in the Behavior card, passed with
`cut=0` (D306); now each pattern line reserves the lines its longest field note or fixed text needs, so those show whole.
`preview_cut` counts the pattern lines whose preview, the focused track's text, is longer than the line: cut at its end on
purpose, so it's shown and fails nothing. `help_texts` the (?) buttons whose popover holds a text. In
`prefs_open`, `writes` and `keys` are the open's config writes (`-` for none); `editor` says the field's editor took first
responder and `ended` counts its end-of-editing notices, so a zero can't come from an end of editing that never ran;
`sort_ended` counts the same for Behavior's library sort field.
`back` is what setting the control back wrote, for reading only. In `prefs_click`, `on` is the state the click set,
`field_enabled` whether the group pattern's field then takes input, `flag` the stored flag (`-` for none), `pattern_set` a
non-empty stored pattern, `field_same` the stored pattern equal to the field's text, `kept` the stored pattern equal to the
field's text before the click (and not empty), `prefilled` an empty field before and PR #26's pattern stored after, and
`completions` the `groups_complete` since the click. No pattern text reaches the events file.

In `prefs_shell`, `mode` is `ShellTrial.h`'s `shellTrialModeName`, `notice` and the button words `OpenPathProbeCore.h`'s
(`none`, `switched_restart_failed`, `restored_restart_failed`, `record_not_removed`; `switch`, `back`, `show_saved`,
`show_folder`, `restart`); `version` says the inputs carry the loaded shell's version; `card` that the card is on the page;
`gate` that the install gate shows and `want_gate` that the inputs ask for it; `lines` the row's labels and `texts` whether
each holds its row line's text, against `want_lines`, the row `Core/ShellTrialCard.h` gives the inputs; `buttons` the row's
buttons in order (`-` for none) against `want_buttons`; `card_h` the card's height. No text of the card, no path, no
date and no version reaches the events file. A case's `prefs_layout` line is the whole page's report after the card was
laid out in that case: the rest of the page doesn't move (the card is the page's last), so what it counts is the card's.

In `prefs_layout`, `columns` is the columns the page showed (2 for the other pages; a line without it is from a build
before P10-2), and since P10-2 `outside` counts, on SimPlaylist's page, every view of a card outside its own card, hidden
ones included, and any view of no card (the title row aside), so a view moved with the wrong card, left behind or added
after the build shows. In `prefs_columns`, `want` is the columns the step must show and `columns` those shown;
`window_w` the window's content width and `clip_w` the scroll view's visible width; `views` that the page holds the same
views in the same order as before 1c (moved, never rebuilt); `editor` that the field's editor is the same first
responder, an `NSText` inside the field with the field as its delegate; `ended` the field's end-of-editing notices so
far; `top`, for a page shorter than the window, that it shows from its top (`-` when it isn't shorter); `back`, at `2`
only, that every view is where it was before 1c (within 0.01 pt). The `end` line says the field was found, took first
responder and was enabled before (`enabled`, set back), and `ended` counts the notices once it was let go.

`probe_report.py --prefs-verdict <folder>` passes when: the trial ended `ok`; the launch settled before the count
(`prefs_settle` with `status=ok`; a launch with no such line, from a build before P9-PQ, fails); the open wrote nothing,
with `field=1 editor=1`, `ended` at least 1, `columns=1`, from K3 `columns_page=1` and from S47 `behavior=1` and
`sort_ended` at least 1; the census reads untouched; SimPlaylist's page is 660 wide with no overlap, nothing outside and
nothing cut, and a text in every (?); Behavior the same with two cards, Custom Columns with one and Columns with three;
the seven renders were written; the pages' layout lines carry `preview_cut` (a line without it comes from a build whose
`cut` was blind to a label cut at its last line); Try JL Shell opened on the page with its row's lines, texts and buttons
and the gate as its inputs give; the cases show every mode of `SHELL_TRIAL_MODES` and every note, and each case's layout
line passes the main page's check with the main page's cards, its card is on the page with its row and gate as its inputs
give, and both its renders were written; the card went back on its own inputs as it opened (mode, row, gate and height);
the main page and every case showed 2 columns where their line says (P10-2); 1c's four steps each showed the columns the
report holds for them (3, 4, 3 and 2, not the line's `want`), at their page width (`40 + 302n + 16(n-1)`: 978, 1296, 978,
660), with a layout line clean by the main page's check with the main page's cards at that width and those columns,
`views=1 editor=1 ended=0`, `top=1` at 3 and 4 columns, both renders written and `back=1` at 2, and the `end` line with
`field=1 took=1` and `ended` at least 1 (a launch with no `prefs_columns` line, from a build before P10-2, fails);
jl_dependency's keys and folder read the same after the open as before it, the keys by count and by `keys_h` (names with
values) and the folder by state and by `folder_h` (every entry's path, kind and size, `-` only with no folder), and both
could be read (a count-only line, from a build before P9-L, fails); every row was driven but `sort_library_selection`,
each found with `ok=1`, and the counts add up; the group pattern's box was clicked once each way, each click writing only
`group_presets` into the overlay with a pattern stored and shown in the field, the tick storing `flag=1` with the field
taking input and the panels detecting again (`completions` at least 1, `settle=ok`), the untick storing `flag=0` with the
pattern kept and the field taking none; Inline showed `album` and back, at another item than Inline, `group`; nothing
played. A plan whose trial doesn't drive fails it.

The unit side is `Tests/SimPlaylistPrefsPageTests.mm`: the same report on every page, offscreen with no window, for every
List header and at 2, 3 and 4 columns, the group pattern block in its place, and a report that fails on a
control moved onto another, off the page, between the columns, into another card, or narrowed past its title, a hidden
view out of its card and a view added after the build; in a borderless window as the host holds the scroll view, the
count changes at the thresholds and only there, a field being edited keeps its editor while it moves, the gate stays on
the page and a shorter page shows from its top (`Tests/SimPlaylistPrefsCardsTests.mm` holds the rule itself); every text
a pattern's line can show but a preview fits in each line, and the report counts a note longer than its line's lines, a
one-line heading too narrow and a hint too low, while a long preview counts apart (P9-Q). `Tests/PrefsRulesTests.cpp`
holds the block's rules and `Tests/GroupPresetTests.mm` the tick's fill-in round-tripped through what's stored. For Try JL
Shell,
`Tests/SimPlaylistPrefsPageTests.mm` lays the card out in every mode offscreen and `Tests/ShellTrialTests.cpp` holds each
row; `Tests/OpenPathProbeCoreTests.cpp` holds that the trial's cases together show every mode, every note, every button and
every kind of line, and that a case without `jl_shell` shows the gate.

The live install isn't tried: no JL Shell release exists, so the gate's Install has nothing to fetch; a `shell_install`
trial is a later step once one does. The prefs trial never presses a button of the card or the gate.

**In the host** (D301, 9d9ef06d's archive, `p9t-prefs`, before the card): the page passed. Opening both pages wrote nothing
(`writes=0`), and a borderless window that is never ordered in does give the field's editor first responder and its end of
editing (`editor=1 ended=1`); 7 cards and 4 (?) with no overlap and nothing outside; every driven control wrote exactly its key
(22 of 23 rows driven, `sort_library_selection` not); the group pattern's tick and untick stored as P9-6 says; the Inline rule
both ways; the census untouched. That run's "no text cut" was the check before P9-Q: the page's render showed a help text cut
with an ellipsis (D306), which P9-Q's check now counts. **Not verified in the host** until `--prefs` runs on an archive from
P9-10b (268bd0dd) on: P9-Q's cut check, and the Try JL Shell card, whether it draws in a render cut from the page's whole render
with the gate's layer-backed view in it, as the `prefs-shell-*` renders show; and from P9-L (0c63ba53) on, its two new cases and
`prefs_dep`'s hashes. **Not verified in the host** either until `--prefs` runs on an archive from P10-2 on: step 1c, the
columns in a real window and whether the field editor stays inside the field there. A divider drag or a window resize in the
app itself is a step no probe takes. Nor, until `--prefs` runs on an archive from S47's Behavior page on, that page's trial.

## Group pattern

P9-5 (`code-reviews/2026-11-05-v2/p9-design.md`, P9-D9, P9-D10, N5, N6, after PR #26 by Scannou): a preset's group pattern, while
it is in effect (ticked, not empty, the header not empty and different from it: `GroupPreset`'s `effectiveGroupingPattern`),
decides where groups break, and the header pattern only names each group from its first track. Every boundary comparison goes
by `TrackSource::key`, which is the header without a group pattern. The spec key gains `\0g\0<pattern>` only while one is in
effect, so with it off every layout file still hits.

`measure_open_path.sh --group-pattern --label <name>` checks it, with no playback: two launches on one run copy, the first
fresh, each with the 10k fixture active. First `Scripts/fixtures/make_group_fixture.py` (standard library only, run with
`python3 -I`) makes the fixture under the probe root, `<probe root>/fixtures/group/`, once: one 30 s silent 8 kHz mono WAV and
three cue sheets on it with no personal data, never written after it's made (a run that finds other bytes there refuses).

- `split.cue`: `REM DATE 2001`, `TITLE "Fixture Album One"`, no disc PERFORMER, 6 tracks with track PERFORMER Artist A, A, B,
  B, C, C;
- `next.cue`: `REM DATE 2002`, `TITLE "Fixture Album Two"`, disc PERFORMER Artist D, 3 tracks;
- `tagged.cue`: `REM DATE 2003`, `TITLE "Fixture Album Three"`, disc PERFORMER "Various Artists", split's 6 track performers.

Launch 1's plan is `{"kind": "group_pattern", "fixture": "<folder>", "f10k": {...}, "f50k": {...}}`. From the first draw the
trial (`group_pattern`):

1. Loads the cues in the order split, next, tagged through `process_locations_async` (`op_flag_no_filter | op_flag_delay_ui`)
   into a scratch playlist, `spl group fixture`, made active, and checks their tags: 15 items and three distinct `%artist%`
   on split's tracks, or the fixture is unsupported (N6) and the trial goes on to 3. Whether tagged's disc PERFORMER reads as
   `$meta(album artist)` is logged only.
2. Installs its own preset through the config overlay with `[GroupPreset savePresets:activeIndex:]`, whatever the clone's
   active one is: header `[%album artist% - ][%album%]`, no subgroups, and with the option on the group pattern
   `['['%date%']' ][%album%]`. Off, then on, each in List, Rows and Grid (`display_style` in the overlay), it posts
   `SimPlaylistSettingsChangedNotification`, waits for the panel to be quiet and reads its starts, group 0's header against
   track 0's formatted with the header (hashes), and the spec key's hash. Then back to the playlist active before, and the
   scratch playlist removed.
3. The invariant on the 10k and 50k fixtures, through detection itself: spec A is the default preset's header H
   (`kInvariantHeader`, subgroup `[Disc %discnumber%]`), spec B names its groups `H | %title%` and groups by H. A window
   (`detectWindowNow` at the middle) and the full layout (`BackgroundDetection`, off main in a place in the gate) must give B
   A's starts; up to 200 of B's groups, spread evenly, have their header held to their first track's formatted with B's
   header; B with its option off has at least A's groups.
4. Installs B through the overlay and opens the 10k, then the 50k fixture under it until the panel is quiet, so their layout
   files are written under B's key. The overlay stays on with B to the quit: putting A back would make the panel write A's
   file over B's.

Launch 2's plan has `"group_preset": "invariant"`: before any panel reads its settings, the probe pins B's presets as
`group_presets` for the whole launch (`ConfigOverlay::pinString`, so a read answers it whether the overlay is on or not, and
nothing is written to `config.sqlite`), and logs `# group_preset name=invariant status=pinned spec_hash=`. Then a cold open of
10k and a switch to 50k, which must hit the files launch 1 wrote; a switch back; the edits trial on 10k, which replaces the list
with 50k's tracks and puts it back; and the shadow check on 10k and 50k, whose `key=` counts the group pattern's text
mismatches between `queryMultiParallel` with `formatTitle_v2` and `format_title` (in `mismatches` too, and 0 for a spec without
one). Any other `group_preset` value logs `# group_preset status=unknown` and pins nothing.

```
# trial_begin     <t_ns>  index= kind=group_pattern fixture=given|none
# group_fixture   <t_ns>  index= items= split_artists= split_album_artists= tagged_album_artist=0|1 fixture=ok|unsupported reason=-|tags|missing|aborted|timeout|no_playlist
# group_pattern   <t_ns>  index= on=0|1 style=list|rows|grid settle=ok|timeout shown=0|1 starts= groups= header0_ok=0|1 spec_hash= gate=0|1
# group_invariant <t_ns>  index= target=10k|50k status=ok|not_found|failed items= window_a= window_b= window_same=0|1 full_a= full_b= full_same=0|1 sampled= headers_ok= off_groups= off_ge=0|1 spec_a= spec_b=
# group_b_open    <t_ns>  index= target=10k|50k settle=ok|timeout|not_found shown=0|1 groups= spec_hash=
# trial_end       <t_ns>  index= kind=group_pattern status=ok|error fixture=ok|unsupported elapsed_ms= guard_stops=
# group_preset    <t_ns>  name=invariant status=pinned|failed spec_hash=     (launch 2's plan; status=unknown for another value)
```

Counts and hashes only: no tag text or path reaches the events file. `starts` lists every start; N6's gate looks at split's and
next's tracks only, below 9: off `0,2,4,6`, on `0,6`. What tagged makes past them is in the report, logged only.

`probe_report.py --group-pattern-verdict <launch 1's folder> <launch 2's folder>` passes when: the trial ended `ok`; the
fixture's self-check ran; with the fixture supported, each of the six steps settled with the scratch playlist shown, group 0
named by track 0 and the gate held (read again from `starts`), and the spec key one hash off and another on; the invariant held
on both fixtures; B opened on both until quiet under one spec key; nothing played; launch 2 pinned that same spec, its cold
open of 10k and switch to 50k hit, its edits trial settled with no timeout, put the list back and has no flag in the report
(the classic edits verdict: no step skipped, no span that read the whole list, each flush drawn, D11's full replace and the
put back held, so span detection under B's longer key is held as under A's), and its shadow check on both compared tracks
with 0 mismatches and `key=0`; nothing played there either. With the fixture unsupported it says `pass: the
fixture is unsupported (<reason>), so the gate rests on the invariant alone and hands-on item 4 is required before 2.0`.

The census of launch 1 sees a scratch playlist made and removed, and the copy's metadb gains the fixture's entries; the verdict
doesn't hold launch 1's census to untouched, and `census_host_deltas.txt` has no `group_pattern` line: the first run read
untouched in both launches (below).

The unit side: `GroupPresetTests` (reading, writing, N5's clear and untick, the default presets byte for byte),
`GroupBuilderTests` (PR #26's group-key case on v2's signature, a key equal to the header), `DetectionCoreTests` and
`PlaylistDeltaTests` (full, window and span with keys, against a whole-list oracle), `GroupLayoutTests` (the key's golden
bytes), `LayoutFileTests`, `GroupCacheStoreTests`, `BackgroundBuildPolicyTests`, `SimPlaylistSettingsTests`, and
`OpenPathProbeCoreTests` (the gate, the hashes, the sampled groups, the string pin).

**In the host** (D301, 9d9ef06d's archive, `p9t-gp`): every check passed. foobar2000 on macOS expands the cue sheets
(`items=15`, `fixture=ok`), reads a track PERFORMER as `%artist%` (3 artists on `split.cue`, none with an album artist) and the
disc PERFORMER of `tagged.cue` as its album artist (logged only). Off, the starts were `0,2,4,6,9` and on `0,6,9` (9 is
`tagged.cue`, one group either way, as its album artist is the disc's) in List, Rows and Grid, group 0 named by track 0; the
invariant held on the 10k and 50k fixtures after the window and in full; launch 2 hit B's files, its edits settled with no flag
and the shadow checks read no key mismatch. Both launches' censuses read untouched: the scratch playlist made and removed and
the fixture's metadb entries leave nothing the census sees, so `census_host_deltas.txt` needs no `group_pattern` line.

## Header sort

P9-7 (`code-reviews/2026-11-05-v2/p9-design.md`, P9-D11 to P9-D14, N2, N3, N4, N13, N14): a click on a column header's cell
sorts the panel's playlist, the whole of it, by that column; a second click on the column the panel's mark is on, ascending,
reverses it; the header menu offers Sort Ascending, Sort Descending and, while the mark is live and its sort made an undo point,
Undo Sort; ⌘Z, the host's undo, undoes it. The order is worked out off main by `SdkPlaylistHost::startSortOrder`
(`sort_by_format_get_order_v2` with an `abort_callback_impl` of its own, in a place in the shutdown gate), and applied on main
with one undo point and one reorder, only if the playlist still holds exactly the tracks it was taken with.

`measure_open_path.sh --sort --label <name>` checks it, with no playback, in one launch on a fresh run copy with the 10k fixture
active. `--sort --bound` runs it on bound-pair's panels; `--sort --quit` is two launches on one copy, the first quitting with a
sort out (N3). The plan is `{"kind": "sort", "variant": "main"|"bound"|"quit"|"quit_check", "f10k": {...}, "f50k": {...}}`.
From the first draw the trial (`sort`):

- **The column** is the panel's built-in `title`, else `artist`, else the first shown column that can sort
  (`-probeSortColumnKind:pattern:`), logged by kind only (`title`, `artist`, another built-in key, `custom` or `provider`).
- **Each list** (main: the 10k fixture, the 50k one and a 200k scratch playlist, `spl sort 200k`, the 50k fixture's tracks four
  times over, made in the run copy and removed by the trial) is made active, scrolled to three quarters of its tracks, and then:
  a click on the column's cell, a real `mouseDown:` and `mouseUp:` on the header bar (`-probeClickHeaderColumn:clickCount:travel:`);
  a second click; ⌘Z through the view's `performKeyEquivalent:`, the view made first responder (the probe's undo path, as
  `undo_bound` and listops send it: the view takes ⌘Z there, not in `keyDown:`), twice; the header menu's Sort Descending through
  its item's action, its items read first (`A+_D+` style: `A`, `D`, `U`, `+` enabled, `*` checked); and the menu's Undo Sort the
  same way. 10k adds a click on a column that can't sort (Playing) and a double click (clickCount 1, then 2) with its ⌘Z. 200k
  has one click and its ⌘Z, then a probe lock with `filter_reorder` (`playlist_lock_install`, playlist.h:197) and a click under
  it, the lock removed, and a click with one track added at the end in the same turn, which the sort drops, and that track taken
  off again. A fixture not back in its starting order is put back by one `playlist_reorder_items` by handle (`restored`), so no
  clear of the active playlist reaches the Finder-open policy, or with other tracks in it by `playlist_clear` and
  `playlist_add_items` (`replaced`), as listops fills its own.
- **bound**: bound-pair's panel on the 50k fixture is opened and scrolled, clicked and its ⌘Z sent, while the 10k fixture stays
  active and untouched (`a_order` on every line).
- **quit**: the scratch playlist made, opened and scrolled; then, from P9-F2, every art load out comes back, overscan's too, and
  the rechecks stop, what's queued cancelled and the running one aborted, as a plan's end does (`sortQuitWaitForArt`, up to 60 s),
  so the quit's wait is the sort's alone; its order noted (`# sort_quit`, with `loads_out` and `rechecks_out` still out when that
  wait ended and `art_waited_ms`), a click, and the trial ends as soon as the sort's work is in the host (`sort_order_b`), so the
  plan's quit comes while it runs. Launch 2 runs smoke, then `quit_check`, which notes the scratch playlist's order and removes
  it.

**Each step settles** (`SortSettle`, OpenPathProbeCore.h): looks on the main queue until, three in a row, no sort of the panel's
is out, no note waits for its flush, nothing of the panel's is out and the panel is settled as a trial settles. A sort step is
then **checked on its own**, off main in a place in the shutdown gate: the host's v2 sort over the list as it now is, by the
column's sort pattern, in the step's direction, must give the identity (ties keep their order both ways). While the sort's order
is out a 1 ms timer on main gives the **longest gap** on main (`MainGapTicks`). At each draw after the step's reorder
(`sort_reorder_e`), up to 50 visible detected groups' headers are held to their first track formatted now with the panel's
header pattern: the draws that showed a **stale header**, and from the reorder to the first draw with none. From P9-8 an undo
step (⌘Z, Undo Sort) is watched the same way from the moment its key or item was sent, and `own_windows` counts the step's
opens that were the panel's own reorder opening a window (the session's `Counts::ownWindows`).

```
# trial_begin     <t_ns>  index= kind=sort variant=main|bound|quit|quit_check
# sort_target     <t_ns>  index= target=10k|50k|200k status=ok|no_column items= column= kind= menu=
# sort_step       <t_ns>  index= step= name= target= driven=0|1 why= snapshots= applies= result= order= count= undo=0|1 redo=0|1
                          active=10k|50k|200k|start|other|none mark_col=same|other|- mark_desc= mark_undo= ind_col=same|other|-
                          ind_desc= menu= groups_before= groups_after= top_before= top_after= main_gap_ms= first_grouped_ms=
                          stale_draws= stale_ms= stale_checked= own_windows= verified=1|0|- descending=0|1|- a_order=
                          settle=ok|timeout waited_ms= put_back=-|same|restored|replaced
# sort_quit       <t_ns>  index= count= order= order_begun=0|1 running=0|1 waited_ms= loads_out= rechecks_out= art_waited_ms=
# sort_quit_check <t_ns>  index= found=0|1 count= order= removed=0|1
# trial_end       <t_ns>  index= kind=sort variant= status=ok|error elapsed_ms= steps= driven= not_driven= guard_stops= finder_acts= left=
```

`snapshots` and `applies` count the step's `sort_snapshot_b` (a sort past the commands' gate and lock) and `sort_apply_e` (its
order back on main), `result` the last apply's `ColumnSortResult` (0 sorted, 1 in order already, 2 refused, 4 dropped; -1 none).
`order` is FNV over the list's tracks' location hashes, as listops' is. The mark and the chevron say only whether they're on the
trial's column. `why` for a step not driven: `no_playlist`, `not_shown`, `too_short`, `no_column`, `no_header`, `no_window`,
`not_first_responder`, `key_not_taken`, `no_item`, `item_disabled`, `action_not_sent`, `lock_refused`, `no_lock`,
`create_failed`, `remove_refused`. Hashes and counts only: no path, name, pattern or tag text reaches the events file.

**The product's spans** (OpenPathTimers.h): `sort_snapshot` (the tracks taken on main), `sort_order` (off main, on the sort's
serial queue: `a` tracks, `b` 1 done, 2 aborted, 3 failed, 4 skipped), `sort_apply` (on main: the tracks taken again and held to
the snapshot, the lock, the undo point and the reorder; `a` the result), `sort_reorder` (`playlist_reorder_items` alone, every
component's callbacks in it) and `sort_flush` (the panel's flush right after a sorted reorder, before its mark).

`probe_report.py --sort-verdict <folder>` passes when the trial ended `ok`; on each fixture the click sorted ascending and the
second click descending, each verified, with the mark and the chevron on the column that way (the mark's undo point with a
sort, none for one in order already); the first ⌘Z gave the first sort's order back and the second the starting order, each with
the mark gone; the menu showed `A+_D+` and Sort Descending sorted descending; Undo Sort showed with the mark live
(`A+_D+*_U+`) and gave the starting order back; the list ended in its starting order with nothing to put back; on 10k Playing
sorted nothing and the double click sorted once, its ⌘Z back to the start; on 200k the click verified and its ⌘Z back, the
lock's click sorted nothing with `A-_D-` and the undo history as it was, the change mid-sort dropped (`result=4`) with no undo
point, and the added track taken off; the scratch playlist removed with none left; every step driven; the census untouched but
the fixtures' content; the Finder-open policy never acted; nothing played. `--sort-bound-verdict` holds the bound steps the same
way, with 10k active and its order the same on every line. `--sort-quit-verdict <launch 1> <launch 2>` passes when launch 1's
sort was in the host at the quit, no art load or recheck was out at its click (`loads_out=0 rechecks_out=0`), its quit was
clean (`quit-check`), the sort's work ended at the quit's abort under half the gate's 1000 ms after `gate_closed`, or came back
first, either way before the wait ended (the first `sort_order_e` after the last `sort_order_b`), its wait for workers had none
left and took under half the gate's 1000 ms (N3: a sort's abort ends it within a track's format, not at the timeout), launch 2's
smoke read the playlists with nothing playing, and the scratch playlist was found in the order launch 1 noted, then removed; it
says whether the sort's work was aborted by the quit or came back first. The wait's evidence names who was in the host when it
ended: `art=` the `art_host` spans begun and not ended, by thread (art loads and rechecks), and `sort=` a `sort_order_b` with no
`sort_order_e`. A label from before P9-F2 has no `loads_out` and fails that check.

**What held the quit's wait in `p9u-sort-quit`** (D303's F2, d3f3505a's archive, measured): `still_in=4`, the wait 1002 ms. The
four were overscan art loads inside the host's album art manager on the music share (`art_host` and `art_mgr_over` begun, never
ended; three begun 592 ms before the gate closed, one 3.9 s before), not the sort: its `sort_order_e` came 32.7 ms after
`gate_closed`, aborted (the 200k order on its own takes about 1.3 s, `p9u-sort`). The click came about 400 ms after the scrolled
200k list's overscan loads went out, and settled doesn't wait for overscan. All 11 launches of batch B (`p9u-*`) and P8's
welcome runs (`p8c-w-*`) that left workers in at quit (welcome runs, a smoke, an A/B sort launch and this one) had exactly as
many `art_host` spans open as `still_in`, 1 to 5, begun 0.3 s to 45 s before the gate closed; batch A (`p9t-*`) left none in.
That is the art exposure at quit the gate's 1000 ms was sized for (D70: "only a call that ignores its abort on a slow mount
reaches it"), not a header sort's.

**The host's undo on the active playlist** (D303, measured on d3f3505a's archive in `p9u-sort`, and the same in listops'
undo and redo steps): Cmd+Z, Undo Sort and Redo on the active playlist reach the panels' own callback
(`playlist_callback_single`) as two `on_playlist_switch` calls (`cb_switch` twice) and no item event (no `h_removed`,
`h_added` or `delta_b` for the step), while the layout store's callback marks the playlist. The switch handler then opens the
list again for the change no flush brought (`openIfDifferent`, FX5: `rebuild_b` after the first `h_switch`, nothing after the
second), and from P9-F1 that open ends the mark, so `mark_col=-` after each undo. A bound panel's playlist that isn't active
hears its undo from the bound callback as a clear and an add (`b_edits` 2), a delta that moves tracks, which ends the mark at
the controller's flush right after the key; the bound variant passed on d3f3505a for that reason. From P9-8b (D305) the
panel's own armed ⌘Z or Undo Sort (own_window on, the mark live with its undo point) makes that open itself, right after the
undo and its empty flush, through `openIfDifferent` while still armed: `rebuild_b` comes inside the step's key or item, before
the two `h_switch`, and nothing opens after either. A Redo, a second ⌘Z, another panel's undo and the off arm still open on the
first `h_switch`.

The report's `## Header sort` lists each launch's checks, then for the sort steps (`10k_click`, `10k_click_again`, the menu's,
the 50k ones, `200k_click`, `bound_click`) and from P9-8 the first undo of each and Undo Sort (`10k_undo`, `10k_undo_sort`, the
50k ones, `200k_undo`, `bound_undo`) the main-thread spans, `sort_order` off main, the longest gap, the groups before and after
(N13: a sort by a track field splits the albums into one group a track, as foobar2000's grouped views do), the first grouped
paint after the reorder, the stale header draws and the own windows. They're reported, not gated. The 200k rows say "repeated
items": the list repeats the 50k one four times, so its cold reads undercount.

**P9-8's A/B** (N15, P9-D15): a header sort's reorder, and ⌘Z or Undo Sort while the mark is live and its sort made the undo
point (N4), are the panel's own reorder (`PlaylistViewportSession::expectOwnReorder`, armed right before the host call, cleared
once its flush has run). That flush, which would keep the old groups up until validation (about 130 ms at 50k, measured), opens
a window instead, landing on the row that was on top before the edit, so the first draw has the new groups: in the on arm a
sort step's `sort_flush` holds that window's read on main (its `sync` spans, as a count-changing replace's), and an undo's
flush runs inside its step's ⌘Z or Undo Sort rather than on the callbacks' hop. On the active playlist the host's undo brings
that flush no item event (above), so until P9-8b the list opened again unarmed on the switches' handler and the main variant's
undo steps read `own_windows` 0 in both arms (d3f3505a, 16410813; only `bound_undo` read 1). From P9-8b the controller opens it
again right after the undo, still armed, through `openIfDifferent`, so in the on arm the A/B's undo steps on the active
playlist (`10k_undo`, `10k_undo_sort`, the 50k ones, `200k_undo`) should read `own_windows` 1 too, and the off arm 0 as before
(confirmed in the host on fa071d33's A/B, D315: every step, the undo steps included, read `own_windows` 2 of 2 in the on arm
and 0 in the off arm, with no stale header draw in the on arm). Other panels on the
playlist, other components' sorts, Randomize, Reverse, the Sort submenu, a second ⌘Z and Redo keep today's path. Until its
correction lands, that window stands for the groups P9-7 kept: an undo then (armed or not, a second ⌘Z and Redo too), and any
replaceAll that keeps the count, lands on the row that was on top, as the kept groups showed it, not on the first track where
the undo's clear moved the held anchor (M4). The steps here settle before the next, so they never meet that; the unit tests'
`tableOwnReorder` does. The plan's
probe-only `"own_window": false` (`measure_open_path.sh --sort --own-window off`) leaves it all unarmed, as P9-7 built it;
`--own-window on`, or a plan without the field, is the shipped behaviour; `# own_window <t_ns> on|off` says the probe read it,
`# own_window_error` that it refused a value that isn't a bool. Run the arms ABBA at 10k and 50k (the main variant has both),
each under its own label, and hold them with `probe_report.py --sort-ab <launch folder>...`: for each sort and undo step and arm,
the median stale draws, stale ms, first right paint (the stale time when a draw was stale, else the first grouped paint), first
grouped paint, the row on top kept (`top_after` equal to `top_before`) and the own windows, then the stale header time over
those steps (each launch's sum, the median by arm), and `result: gain` when every launch's `--sort-verdict` passes, the on arm's
stale time is lower, the on arm keeps the row on top wherever the off arm did, and the flag took (own windows in every on launch,
none in an off launch); otherwise `result: no gain: <why>`. The first grouped paint is listed, not gated: the off arm's is the
old groups at once, the on arm's a window's, which D11 measured at 12.3-14.1 ms for count-changing replaces.

The census: the plan names the fixtures, so their playlist files aren't held (K11); a fixture's markers, which the sorts and
undos move, are allowed on a sort trial by `census_host_deltas.txt`'s `sort markers:fixture`, from the design. No sort launch
has needed it yet: the main, bound and A/B launches of batches B and C (`p9u-sort*`, `p9u-ab-*`, `p9v-sort*`, `p9v-ab-*`) read
untouched with only the three `*` allowances. The quit pair's census reads changed (the scratch playlist added by launch 1 and
removed by launch 2); its verdict doesn't hold it.

The unit side: `ColumnSortTests` (plain C++: what each column sorts by, the direction, the identity, the titles, the menu's
block, the mark's transitions in `SortMarkKeeper`), `PlaylistViewportSessionTests`' `tableSortMark` (the mark through the
session with the controller's wiring: a sort's own reorder, Cmd+Z and Redo on the active playlist as the host sends them, a
bound panel's undo and redo), `PlaylistCommandsTests` (the fake host's deferred sort: the lock, a change during the compute, one
undo point and one reorder, a bound ref, a second request, a pattern that compiles to nothing), `PlaylistDeltaTests` and
`PlaylistChangeFlushTests` (`movesTracks`, a replace), `SimPlaylistHeaderBarTests` (no pixel golden: the chevron only in its
cell, none drawn as before; the click table), core's `ColumnMenuTests` (the items) and `OpenPathProbeCoreTests`
(`SortSettle`, `MainGapTicks`, the menu text).

**In the host** (D306, 16410813's archive, `p9v-sort*`, `p9v-ab-*`): `--sort`, `--sort --bound` and `--sort --quit` passed. A
real click in a background launch reaches the header bar as it reaches the view (every click step `driven=1`); every undo and
Undo Sort read `mark_col=-` with the order back (P9-F1); the quit's sort aborted 38 ms after the gate closed, with the wait
37.9 ms and nothing left in (`art=0 sort=0`, P9-F2). P9-8's A/B said `result: gain` (the stale header time per launch, median,
off 300.1 ms against on 115.2 ms; the on arm's first grouped paint 5.2 ms), so P9-8 stays (N15). The timings are in
`docs/DEVLOG.md`, 2026-11-20. Batch A's three sort runs crashed in the probe's own blocks (D301), fixed by d3f3505a; batch B's
found P9-F1 and the art loads at quit (D303). **Not verified in the host** until `--sort` and the A/B run on an archive from
P9-8b (f997f4a3) on: the active undo steps reading `own_windows` 1 in the on arm.

## Shell trial

P9-9 (`code-reviews/2026-11-05-v2/p9-design.md`, P9-D17 to P9-D19, N7, N9, N14): the shell trial's switch and restore, proven
in the real host before the Try JL Shell card (P9-10) is built. A switch is a file plus a restart, as the SDK has no layout call:
`Core/ShellTrialFiles` saves `UI-Layout.txt` byte for byte in `<profile>/simplaylist_shell/UI-Layout.saved.txt`, writes
`state.txt` (the record), then writes the one-line layout `jl_shell` (D347); Back puts the saved bytes back
and removes `state.txt` last. Each write is durable before the next (N9). The mode is a function of the files alone
(`Core/ShellTrial.h`). `Integration/ShellTrialService` gives the profile, the elements, JL Shell's version and the restart,
which in a probe build is only counted: **the probe never calls `main_restart`** (N14), as the relaunch might not carry the
sandbox's profile and arguments.

```bash
M=./Scripts/measure_open_path.sh
$M --shell-trial main --label <name> --component <archive> --dry-run
$M --shell-trial main --label <name> --component <archive>
```

**The copy.** Each run resets a fresh run copy and gives it JL Shell with `prepare-run --add-component foo_jl_shell` (the daily
install's build, into the run copy only: "Shell run copy"). The copy keeps base's own classic layout. The copy is the label's:
no `--reuse-run` runs on it.

**The runs**, one shell_trial action per launch (`--shell-trial <run>`, each under its own label):

| Run | Launch 1 | Launch 2 | Launch 3 | What must hold |
|---|---|---|---|---|
| `main` | switch, then a normal quit | back | mode, then listops on the 10k fixture and smoke | R2 (below); the saved copy is the layout before the run; SimPlaylist hosted by the shell in launch 2 (`host=1 slot=page`, as since D156); the layout back byte for byte, mode ready, the panels as in launch 1, the census untouched |
| `edited` | switch | back, after `prepare-run --layout Scripts/layouts/shell-trial-edited.txt` wrote another JL Shell line over the switch's | mode, listops, smoke | `main`'s, with Back from `in_shell_edited` keeping the edit as `UI-Layout.shell-edited.txt` |
| `after_saved` | switch, stopped after the saved copy | mode | | mode ready, the layout as before |
| `after_state` | switch, stopped after `state.txt` | mode | | mode own_layout (N7's name for p9-design's NotTaken), the layout as before |
| `after_layout` | switch, stopped after the line | mode | | mode in_shell, with the shell showing |
| `corrupt_saved` | switch | back with one byte of the saved copy flipped | mode | Back refuses (backup_damaged) with nothing written; mode backup_damaged |
| `back_after_edited_copy` | switch | back, after `edited`'s edit, stopped once the edit's copy is written and before the layout is restored | back | launch 3 reads in_shell_edited (ShellTrialTests' row for this crash point) with the edit in place and its copy kept, then its Back runs to its end: ready, the layout before the run back, the edit's copy kept (N7) |
| `back_after_restore` | switch | back, stopped after the layout is restored | mode | mode own_layout, the layout as before (N7) |
| `skip_restore` | switch | back that writes nothing and says done | mode, listops, smoke | the negative control: its verdict must fail (the driver exits 2) |

A **step fault** (`after_saved`, `after_state`, `after_layout`, `back_after_edited_copy`, `back_after_restore`) stops at that
point through `ShellTrialFiles`' step hook: the probe writes its line, then `# fault_exit`, and exits there with 70 (`_exit`), as a
crash would: no `on_quit`, no host save, no `# plan_done`. `probe_sandbox.sh wait --fault-exit` takes that launch as ended; any
other launch that ends before its plan finished fails as a crash, and with `--fault-exit` a launch that finished its plan fails
(the fault never fired). In the fault runs so far (D301, D303) the next launch on the same copy ran its plan to its end with
nothing of the host's in its way, so whatever the host notes of the unclean exit, it doesn't stop a launch.

**Every launch's checks.** `prefs-diff --restore --allow-added-tabs --fail-removed`: the changed layout may add frame and
`foo_ui_std-tabs-*` keys, and any removed key, a frame's too, is a stop (N14). `manifest-diff`: the daily `UI-Layout.txt`,
`user-components` (JL Shell's own files among them) and, from P9-9, a `simplaylist_shell/` folder in the daily profile, should one
ever appear, must not change. The census (version 5, "Census") holds the copy's `UI-Layout.txt` and the trial's files by hash
and size; in a launch with a shell_trial trial those are the trial's own files, which its verdict judges, and in any other
launch a change there reads changed. Launch 3 of `main`, `edited` and `skip_restore` has `probe_sandbox.sh smoke-check` after it.

**The plan** is `{"kind": "shell_trial", "run": "<run>", "action": "switch|back|mode", "fault": "<fault>"}`; a fault that doesn't
go with the action, or a profile that isn't the one the interlock passed, is refused (`# trial_error reason=plan` or
`profile_not_the_run_copy`) before any file is read (`shellTrialPlanFits`, OpenPathProbeCore.h). From the first draw, up to 10 s
for a SimPlaylist panel in a window, then a panels census (`when=start`), the action, and the line. A switch that's done takes a
second panels census a second after the outside write (`when=after_write`, N14: whether the live window changed; expected
not) before its counted restart. Back's restart is counted when it's done. mode only reads.

```
# trial_begin        <t_ns>  index= kind=shell_trial run= action= fault=<fault>|- mode= layout_sha=<sha>|none|refused shell=0|1 shell_version=<v>|unknown elements=<names>|-
# shell_trial_panel  <t_ns>  index= when=start|after_write i= host= slot= chrome= bind= hidden=0|1
# shell_trial_panels <t_ns>  index= when= settle=ok|timeout waited_ms= panels= visible= hosted=
# shell_trial        <t_ns>  index= action= fault= step=end|<fault> result=done|refused|backup_damaged|failed|stopped|record_not_removed|read mode_before= mode=
                             layout_sha= saved_sha=<sha>|- saved_bytes=<n>|- written_sha=<sha>|- line_hash= layout_changed=0|1 kept_edited=0|1
                             restart=recorded|none restarts= layout_id_h=<sha>|none reason=<token>|-
# fault_exit         <t_ns>  index= point=<fault> code=70
# trial_end          <t_ns>  index= kind=shell_trial status=ok|error elapsed_ms= guard_stops=
```

`mode_before` is the mode at the trial's start (before `corrupt_saved`'s flip), `mode` the one after, each by `ShellTrial.h`'s
name: ready, already_shell, in_shell, in_shell_edited, layout_changed, own_layout, backup_damaged or error. layout_changed (N17,
D297) is a classic layout changed after a record was left behind; both Switch and Back start from it. `record_not_removed` is a
Back that restored the layout but couldn't remove `state.txt` (N17); its restart isn't counted, as only a done Back's is. No run
reaches either yet. `saved_sha`, `saved_bytes` and `written_sha` are the record's (`state.txt`): the one written, or for a Back
the one it restored from. `line_hash` is the SHA-256 of the line a switch writes now, `jl_shell` alone (D347; before it, the
line of the elements that resolve, P9-D18). `elements` names the shell's default panels that resolve.
`shell_version` is JL Shell's version through `componentversion` (N14; `unknown` when no file name matches, which answers what
the host reports on the Mac). `layout_id_h` is the SHA-256 of the host's `Mac.UI.layoutID`, read with
`configStore::getConfigString` and never written (p9-design section 10, item 2). Hashes and names of panels only: no layout
text, path or playlist reaches the events file.

**The verdict**, `probe_report.py --shell-trial-verdict <launch 1> <launch 2> [<launch 3>]`, from the trial's lines, its panels
census and the census, "byte for byte" by SHA-256 and size:

- `main`, `edited`, `skip_restore`: launch 1's switch ran from ready to in_shell; the saved copy (census after launch 1) is the
  layout before the run (census before launch 1) and the record says so; **R2**: after launch 1's normal quit `UI-Layout.txt`
  still holds the line the switch wrote (the host doesn't rewrite the file at quit after an outside write); launch 1's restart
  was recorded once; launch 2 shows SimPlaylist hosted by the shell; its Back ran from in_shell (in_shell_edited after the edit,
  which must have taken, and `UI-Layout.shell-edited.txt` must hold it) to ready with the saved bytes back, its restart
  recorded; after its quit the layout is as before the run, `state.txt` gone, the saved copy kept; launch 3 finds the layout as
  before the run, reads ready and writes nothing, its panels are launch 1's before the switch, listops and smoke ended ok, and its
  census is untouched.
- the step faults: the faulty launch's line and `# fault_exit` at that point, no `trial_end`, and the files the table says (the
  saved copy the layout before the run; `state.txt` there from `after_state` on; `UI-Layout.txt` the written line from
  `after_layout`, back as before at `back_after_restore`, the edit at `back_after_edited_copy`, whose edit must have taken and
  whose `UI-Layout.shell-edited.txt` must hold it); then the mode launch reads the table's mode with the table's layout and
  writes nothing, and after `after_layout` the shell hosts SimPlaylist. `back_after_edited_copy`'s launch 3 is a Back instead:
  it finds the edit in place, its copy kept and `state.txt` there, reads in_shell_edited, and runs to its end (ready, the
  layout before the run back, `state.txt` gone, the saved copy and the edit's copy kept, its restart recorded).
- `corrupt_saved`: launch 2 flipped the saved copy (its hash after differs), Back refused it as backup_damaged with no restart,
  `UI-Layout.txt` unchanged and `state.txt` kept; launch 3 reads backup_damaged.
- every run: each launch's line names a mode and a result the report knows (`SHELL_TRIAL_MODES`, `SHELL_TRIAL_RESULTS`, held
  to `ShellTrial.h` and the probe by `probe_report_check.py`), prefs clean or frames in every launch, the manifest clean, no guard
  stop.

**R2** is judged only where it was measured (`probe_report.py --shell-trial-r2`, the same launches): launch 1's switch is shown
to have written the line (its line, written at the switch's end, read the line back, and the census after launch 1 holds its
saved copy and `state.txt`), and the censuses after launch 1 and before launch 2 read the layout. Then R2 holds when the layout
after launch 1's quit is the line, and doesn't (`rewritten`) when it isn't and the layout launch 2 found isn't the line either
(in `edited` and `back_after_edited_copy` that is the driver's edit). Anything else is `not measured`, and the run fails on
"R2 was measured", never on R2 itself; a run whose launch 1 stops at its fault doesn't take R2 (`not taken`).

The driver prints the verdict and exits 2 if it fails. Only when R2 is `rewritten` does it say R2 doesn't hold (**the stop
condition**: P9-10 doesn't start, and the orchestrator reports to the user); when R2 wasn't measured it says so, with the reason,
and the run is a plain failure. The report's `## Shell trial` holds the checks, then notes that aren't gated:
launch 1's window after the outside write, `Mac.UI.layoutID`'s hash by launch, whether JL Shell resolved and its version, the
line's elements, and each launch's census. A failing run is flagged, the negative control's not.

**In the host** (D301 on 9d9ef06d's archive, `p9t-st-*`; D303 on d3f3505a's, `p9u-st-*`; D306 on 16410813's, `p9v-st-main`):
- `main` passed all its checks in each batch: **R2 holds** (the line launch 1 wrote was still `UI-Layout.txt` after its normal
  quit), and Back put the layout back byte for byte.
- The live window doesn't react to the outside write: launch 1's panels a second after it were the same.
- `Mac.UI.layoutID`'s hash was the same in every launch of every run, the shell's launch and Back's included: the switch
  doesn't move it, and nothing here writes it.
- Splitter frames: `prefs-diff` read clean, added 0, changed 0 and removed 0, in every launch of every shell run (30 in the
  three batches), so the shared `com.foobar2000.mac` defaults came through the switch, the shell's launch and Back unchanged;
  no frame or tab key was written at all.
- `componentversion` names JL Shell's file `foo_jl_shell`: the daily 0.1.3 build reported version 0.1.3.
- `edited`, `after_saved`, `after_state`, `after_layout`, `corrupt_saved`, `back_after_restore` (D301) and
  `back_after_edited_copy` (D303) passed, and `skip_restore` failed as the control must.

`main_restart()` itself is never called here: whether it returns true on the Mac, and whether its quit rewrites the file, stay
a hands-on check (N14).

## Status line

S6 (`code-reviews/2026-11-05-v2/p9s-design.md` section 6, with its corrections C4, C5 and C8): the status line host
(`Integration/StatusHost.mm`, S5) in the real host. With no provider installed nothing may change (D3, C7); with one, its
line shows in the pill on one panel (D6), changes are read at most once per 250 ms after the first (D4), the pill draws only
when its line changes (D5), and after the quit's stop no provider is called (C4).

**The provider.** `probe_sandbox.sh launch --status` sets `SPL_PROBE_STATUS=1`, and the probe's constructor then registers its
own `jl_status_provider`, `probe_status` in `OpenPathProbe.mm`, a local static as the decorator's is, so every other launch has
none. The trial drives it: whether it shows, its line, its items, and its callback, fired from a background queue (at a rate,
or the one it saved at register, after its unregister: C4's late fire). It counts every call, the calls made off main, those
made before the first draw, its unregisters, and the calls other than an unregister after the first unregister
(`calls_after_stop`). The host's side of the trial is probe-only too (D12): `Integration/StatusHost.mm`'s
`simplaylistProbeStatusCounts` (enumerated, providers, reads, item reads, the panel hops and first-draw hops it queued) and
`simplaylistProbeStatusStop`, the controller's `probeStatusSummary` and `probeStatusPill`, the pill's `probeStatusDraws`, and
the list view's `probeStatusWheelScrolls` (P9S-G), each under `#if SIMPLAYLIST_PROBE`. C5's release gate holds them to their
names: `nm <release binary> | grep -cE 'spl_probe|[Pp]robe_?[Ss]tatus|nocoalesce'` must be 0 (local symbols included: the
release binary keeps them), beside `nm -gU -C <release binary> | grep -cE 'jl_router|jl_pb|jl_dep::|jl_kinds'`.

**Points.** `status_enum` (a = the providers found, once, a hop after the first registered panel's first draw), `status_read`
(a read tick: a = a line shows, b = stale, c = the popover open) and `status_pill` (the pill shown, moved or hidden: a = shown,
b = the panel's draw order, c = asked to show the line again), in `SPL_PROBE_POINTS` (`Core/OpenPathTimers.h`).

`measure_open_path.sh --status --label <name>` runs it, with no playback: one launch on a fresh run copy with the 10k fixture
active, the provider registered, a quit-check after it, its plan `{"kind": "status", "provider": true, "f10k": {...},
"f50k": {...}}`. From the first draw the trial (`status`):

1. `query`: waits for the host's enumeration, then `# status_query`: `providers`, and `calls_before_first_draw`.
2. `settle`: waits for the launch to settle as the prefs trial does (D309: no panel's work out, no host note waiting, the
   panel quiet), `# status_settle`.
3. `show`: the line "Probe 3/10" (3 of 10, the half circle, running) shown and fired; once a pill shows and has drawn, where
   it is (`pill_w`, `pill_h`, its margins from the clip's right and bottom, `above` the scroll view in the root), on which
   panel, how many pill views the roots hold, and every panel's scroll view frame, clip bounds and document frame against
   the step's start (`scroll_same`, `clip_same`, `doc_same`).
4. `settle` again, so the storm starts on a quiet panel (C8).
5. `storm`: the callback fired at 50 Hz for 3 s (150 fires), each after the line's count goes up ("Probe 001/150", its bar
   with it), then 600 ms more for the last armed read: `reads` (the host's), `line_calls` (the provider's), `draws` (the
   pill's), `list_draws` (the list's draws whose dirty rect, in the root, meets the pill's frame: C8), `list_draws_all` (all
   of that panel's, reported only), `off_main` (provider calls off main) and `ms`, the fires' span.
6. `hit`: the window's content view hit-tested at the pill's centre and at a point 1 pt inside its frame's corner, outside
   the capsule (`inside`, `corner`: pill, list or other); a three-line wheel event sent to the pill: whether the list view's
   `-scrollWheel:` handed it to the scroll view as a scroll (`wheel_reached`, the view's probe-only
   `probeStatusWheelScrolls`), and whether the list scrolled (`scroll_moved`), then the list scrolled back; the pill's
   registered dragged types against the list view's (`drag_types_same`); and the display (below).
7. `popover`: three items, one running, one queued, one succeeded; the pill pressed with `accessibilityPerformPress`, then 5
   fires, each one more done on the first item: `open`, `rows`, the first row's `progress` (8/10 once the rows are read
   again), `items_calls`, `refreshed`; then `status-popover.png` (the popover's content by `cacheDisplayInRect:`, as there is
   no Screen Recording, D154); then the line hidden while it is open (`# status_popover_hide`: the line kept, `stale`), and
   the popover closed (`# status_popover_close`: the pill gone, as the read after the close finds nothing).
8. `hide`: the line shown again, then hidden: `shown_before`, `shown`.
9. `images`: the line shown, then `status-aqua.png` and `status-dark.png` (the pill's window set to light, then dark, as the
   shots trial sets its window's, then given its own look back) and `status-glass.png`
   (glass on through the config overlay, then off), each cut from the window's own image around the pill with the display
   on, or drawn again from the root by `cacheDisplayInRect:` with it off or when the capture fails (`# status_capture` says
   so; no blur behind glass then, and only what each view draws now, not what its layer holds). They show the list: they
   stay in the launch's folder.
10. `hooks`: the 50k fixture made active, then the 10k fixture: `panel_hops` (the hops to the host's recompute the switch
    queued), `first_draw_hops`, `reads`.
11. `quit` (C4), last: the line shown, then changed without a fire ("Probe late 9/10"), the host stopped through
    `simplaylistProbeStatusStop` as the quit stops it (`simplaylistStopStatusForQuit`) while the run loop still runs, the
    saved callback fired 20 times from a background queue at 100 Hz, and main run 500 ms: `unregistered`, `calls_after_stop`,
    `late_fires`, `pill_draws` and `reads` since the stop, and `stops` (the host's `simplaylistStopStatusForQuit` calls so
    far: 1, or 0 with noguard). Queued main blocks need not run after `on_quit`, which is why it isn't checked at the real
    quit; the real quit's own stop is held at exit instead: `# status_exit` (written after `on_quit`, by the probe's exit
    writer) gives the provider's counts then, and the host's `stops`. After the trial's guarded stop the real quit's has
    nothing left to unregister, so its `stops` one more than `status_quit`'s is what shows it ran.

**The display** (P9S-G). Sandbox runs wait for the user to be away, so the display may well be off. Then the window server
updates no window's capture (the images came back blank white) and runs no display-linked scroll animation (a wheel sent to
the pill scrolled nothing: `scroll_moved=0`). `trial_begin`, `status_hit` and each `status_png` say whether the panel
window's display was on (`CGDisplayIsAsleep` on its screen) and whether the screen was locked (the session dictionary's
`CGSSessionScreenIsLocked`, read with no permission; `-` with no dictionary); `status_hit`'s display is off if it was off at
the wheel or at the look at the scroll. The hit check judges `wheel_reached` always and `scroll_moved` only with the display
on; with it off its evidence says `display off: scroll not judged`. With the display
off the pill's images aren't taken from the window: each is drawn again from the root, after `# status_capture
status=failed reason=display_off file=<name>`, and its `status_png` says `capture=root`. Those can't show anything a layer
holds that its view wouldn't draw now, so a look for the pill's ghost (fixed in P9S-G: a wider line's right end left past
the pill's edge after it narrowed) needs a run with the display on.

With `--layout Scripts/layouts/status-panels.txt` (a `jl_chrome=none` panel, one bound to the 10k fixture, one to the 50k
fixture, side by side; `"rule": "panels"`) the trial first makes the 10k fixture active itself, before the settle: the host
goes back at launch to the playlist it remembers (D46), not to `prepare-run --active`'s seed, so without it the show finds
some other playlist active and the pill on whichever bound panel the fallback picks. The rule steps take steps 4 to 10's
place: a scratch playlist S (5 of the 10k
fixture's tracks, in the run copy only) made active, then the 50k fixture, then the 10k fixture, each waited for until
exactly one pill shows on a panel of an expected class (up to 3 s) and read again 350 ms later: S's pill on a bound panel (the
fallback: no candidate shows the active playlist, D6), each fixture's on its own panel, never on the chrome-none panel, with
every scroll frame unmoved; then the active playlist put back and S removed (`step=back`). With `--layout
Scripts/layouts/bound-mixed.txt` (`"rule": "mixed"`): the 10k fixture active, the plain panel keeps the pill (following beats
bound), then C3's step: the plain panel's popover opened and its root hidden, and one main hop later the popover closed and
the pill on the bound panel (`step=gone`); then the root shown again, and one hop later the pill back on the plain panel
(`step=unhidden`). Both runs then hide the line and end with the quit step.

With `--no-provider` (`"provider": false`, no `--status` to launch) each step writes its line with nothing to drive
(`skipped=no_provider`), and `hooks` and `quit` run as with one: nothing is read, no pill view is added, no panel hop is queued,
one first-draw hop (the enumeration's), no `status_read` or `status_pill` mark.

The negative controls, each a probe-only plan field, `status_fault`: `--status-fault nocoalesce` has the host read every change
at once (`Core/StatusLineModel.h`'s `Coalescer` at interval 0, set at enumeration), so the storm's reads break their bound;
`--status-fault noguard` has the quit step's stop unregister from the provider but set no quitting flag and keep the providers,
so the late callbacks reach it (a read, a call after the stop, a pill draw) and the real quit's stop unregisters a second time.
Each must fail exactly its own checks, kept in one place, `probe_report.py`'s `STATUS_FAULT_FAILS` (D324): nocoalesce only the
storm; noguard only the stop while the run loop runs (`STATUS_QUIT`) and the at-exit check (`STATUS_EXIT`), never the real
quit's own stop (`STATUS_REAL_QUIT`), whose one more unregister at exit is the only check that the real quit's stop
unregisters. Exactly that set is a pass of the control: the driver prints `Status line (fault nocoalesce): control ok, failed
as expected: The storm: ...` (or `(fault noguard): control ok, failed as expected: The stop while the run loop runs (C4):
...; At exit, after the real quit: ...`) and exits 0. Any other set, one expected check that passed or one more that failed,
is a control that failed for another reason: `fail: control wrong: also failed: <checks> | expected to fail but passed:
<checks>`, and exit 2. The probe logs `# status_fault nocoalesce|noguard`, and `# status_fault_error reason=unknown_fault` for
any other value, which runs no fault: the trial then begins with `fault=none`, which the plan-asked check fails, so such a
launch is a wrong control too.

```
# trial_begin    <t_ns>  index= kind=status provider=0|1 rule=none|panels|mixed fault=none|nocoalesce|noguard panels=
                         display=on|off locked=0|1|-
# status_query   <t_ns>  index= enumerated=0|1 providers= calls= calls_before_first_draw= registers= waited_ms=
# status_settle  <t_ns>  index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1   (or status=error)
# status_show    <t_ns>  index= shown=0|1 panel=<class>|- pill_views= pill_w= pill_h= right_margin= bottom_margin= above=0|1
                         scroll_same=0|1 clip_same=0|1 doc_same=0|1 reads= draws= waited_ms=
# status_storm   <t_ns>  index= fires= hz= ms= reads= line_calls= draws= list_draws= list_draws_all= off_main= shown=0|1
# status_hit     <t_ns>  index= inside=pill|list|other corner=pill|list|other scroll_moved=0|1 drag_types_same=0|1
                         wheel_reached=0|1 display=on|off locked=0|1|-
# status_popover <t_ns>  index= pressed=0|1 open=0|1 rows= progress=<n/m>|- refreshed=0|1 items_calls= fires=
# status_png     <t_ns>  status=ok file= w= h= display=on|off locked=0|1|- capture=window|root
                         (or status=failed reason= file=)
# status_capture <t_ns>  status=failed reason= [file=]  (no window capture: that image is drawn again from the root;
                         reason=display_off with the display off, when none is tried)
# status_popover_hide  <t_ns>  index= open=0|1 stale=0|1 shown=0|1
# status_popover_close <t_ns>  index= open=0|1 shown=0|1
# status_hide    <t_ns>  index= shown_before=0|1 shown=0|1
# status_hooks   <t_ns>  index= switched=0|1 panel_hops= first_draw_hops= reads= pill_views= providers=
# status_rule    <t_ns>  index= step=scratch|f50k|f10k|mixed_f10k|gone|unhidden [opened=0|1] active=<class> pill_on=<class>|-
                         pills= chrome_none_pill=0|1 popover=0|1 scroll_same=0|1 settle=ok|timeout|- waited_ms=
# status_rule    <t_ns>  index= step=back active=<class> scratch_gone=0|1
# status_quit    <t_ns>  index= stop=guarded|noguard provider=0|1 unregistered= calls_after_stop= late_fires= pill_draws=
                         reads= shown=0|1 stops=
# trial_end      <t_ns>  index= kind=status status=ok|no_panel|error elapsed_ms= guard_stops=
# status_exit    <t_ns>  provider=0|1 unregistered= calls= calls_after_stop= off_main= registers= stops=   (at exit)
```

A panel's class is `plain` (no `jl_bind`, its chrome shown), `chrome_none`, or what its `jl_bind` names (`f10k`, `f50k`,
`other`); a playlist's is the bound steps' (`f10k`, `f50k`, `scratch`, `other`). Nothing but the probe's own text reaches the
events file.

`probe_report.py --status-verdict <folder>` passes, and exits 0, when: the trial ended `ok`, with the provider, the rule and
the fault (`trial_begin`'s `fault=`) the plan asked for; one `status_enum` after the first `draw_r1`, finding 1 provider (0
with none), and no provider call before the first draw; every `status_settle` ok; and with a provider: the pill shown on the
panel the rule picks first (`plain`, or `f10k` on status-panels.txt), 20 pt high, at least 6 pt from the clip's right and
bottom, above the scroll view, the only pill view, with nothing moved; then without a rule: 150 fires, reads at least 1 and
at most ⌈ms/250⌉+1, draws at most reads+1,
`list_draws=0`, `off_main=0`; `inside=pill corner=list wheel_reached=1 drag_types_same=1`, and `scroll_moved=1` unless
`status_hit` says `display=off`; the popover pressed open with its 3
rows and `refreshed=1`, stale and shown on the hide, gone on the close; the hide; the four images; `panel_hops` at least 1
(C7's counter counts); with a rule: each step's pill on its expected panel, one pill, none on the chrome-none panel, nothing
moved, each settled (status-panels.txt also back on the 10k fixture with S gone; bound-mixed.txt's `gone` with the popover
opened and then closed); the quit's `unregistered=1 calls_after_stop=0 late_fires=20 pill_draws=0 reads=0`; or with no
provider, `shown=0` in every line, no pill view, `panel_hops=0`, `first_draw_hops=1`, no read and no `status_read` or
`status_pill` mark. Always: `status_exit` with one unregister (none with no provider), no call after it and none off main;
its `stops` one more than `status_quit`'s (the real quit's own stop), and after a noguard stop its `unregistered` one more
too; the launch's quit clean (`quit=clean`, quit-check: no crash report); nothing played. A fail prints `fail:` and the
checks, and exits 2. A negative control's launch (the plan's `status_fault`, or the probe's `# status_fault` line with none
there) is judged against its set instead: `control ok, failed as expected: <checks>` and exit 0, or `fail: control wrong: ...`
and exit 2, as above. The report's "Status line" section holds the checks for each launch of a label, a control's expected
checks marked `FAIL, expected` (or `pass, expected to FAIL`); it flags a failing launch, and a control only when its set is
wrong.

The unit side: `Tests/StatusLineModelTests.cpp` holds the model's rules (the coalescer at 250 ms and at 0, the panel rule,
the reducer), `Tests/SimPlaylistStatusPillTests.mm` and `Tests/SimPlaylistStatusPopoverTests.mm` the views window-less (the
pill's composited check aside: in a window never ordered in, `CARenderer` draws the layers as they are, and nothing may show
outside the pill's frame after its line narrows, P9S-G), and
`Tests/probe_report_check.py` the verdict on four fixtures (`statusok`, `statusrule`, `statusmixed`, `statusnone`), each check
broken one at a time, both controls' sets included: each control's exact set passes, and a noguard control that also fails
the real quit's stop, one that doesn't fail its stop, a nocoalesce control with a check more or with its storm in bounds, and
a fault the probe didn't run each fail.

**Measured in the host** (2026-11-24): on b0d98a48 the popover opened by `accessibilityPerformPress` stayed open for the
popover step and the CGEvent-made wheel sent to the pill scrolled the list. On P9S-G's archive (5326b8ff), with the display
on: `wheel_reached=1 scroll_moved=1 display=on`, the three images `capture=window`, and nothing right of the pill in them
(the ghost gone). Every status run passed there, the rule runs and both controls included. Those three images were all dark:
the step took the first in the app's own look, dark as the system is, and set only dark through `NSApp.appearance` for the
second. It now sets the pill's window to light, then dark, and `status-aqua.png` in the light look is **not verified in the
host** until a run on an archive with that change. The display-off path (images drawn from the root, scroll not judged) has
run only in the self-test's fake app.

## Decorated rows

S7 and S8 (`code-reviews/2026-11-05-v2/p9s-design.md` section 7, G1 and G2) with C9's decorated launch: with a decorator
provider, Rows draws each track row's icon in a 16 pt slot taken from the right end of its text band, just left of the
length's gap, as List draws it in its gutter column (G1); and List's header style 3, which has no header rows, asks for the
group decorations of the detected groups its prepared rows meet, so a group's badge shows under its cover (G2). Unit tests
(`Tests/SimPlaylistViewRowsTests.mm`, `Tests/SimPlaylistViewDrawTests.mm`) hold the pixels and the asks window-less; this is
the same in the real host, with a provider. With no provider nothing changes, which the classic, styles and roles shot sets
compared against their references show (C6), not this.

`measure_open_path.sh --decorated --label <name>` runs it, with no playback: one launch on a fresh run copy with the 10k
fixture active, `probe_sandbox.sh launch --decorator` (the estimated trial's provider, `probe_decorator`, which tints and
marks every track with `jl_icon_circle_open` and badges every group it's asked about), a quit-check after it, its plan
`{"kind": "decorated", "steps": [{"name": "list", "settings": {"display_style": 0}}, {"name": "rows", "settings":
{"display_style": 1, "rows_group_headers": 1}}, {"name": "list3", "settings": {"display_style": 0, "header_display_style":
3}, "groups": 1}]}`. No owner: the steps' settings stay in the config overlay, as the estimated trial's do. The trial
(`decorated`), from the first draw:

1. Waits for the launch to settle as the prefs trial does (D309), `# decorated_settle`, then `# trial_begin` with
   `provider` (1 when `SPL_PROBE_DECORATOR=1` registered the provider), the plan's `steps` and the panel's `gutter`.
2. Each step writes its settings through the config overlay, as a styles step does, posts
   `SimPlaylistSettingsChangedNotification` and marks the panel for display (a step that changes nothing still needs its
   draw). It waits for the settings applied, the style asked for taken, no panel work out, every decoration in view
   answered (`estimatedDecorationsPending`, the estimated trial's: each track row's, each header row's group's, and in List's
   header style 3 each detected group's the rows in view meet, while a group column shows it) and a draw that has stood for
   `kSettledQuietNs`, up to 15 s. List is the control: its gutter column has drawn the icon since 1.x. Rows is G1. list3,
   List with the header under the cover, is G2.
3. The look: a render of what's in view through `cacheDisplayInRect:`, as the estimated trial's look takes it, and for each
   track row wholly in view (top to bottom) the place its style draws the icon, `-spl_probeIconSlotForRow:`: List's gutter
   column, or Rows' slot from the row's cached text and the same helpers the draw uses (`rowsTrailing`, `rowsIconSlot`),
   empty with no gutter, in Grid, or in Rows with no text cached or no room. That place, less 3 pt all round (the focus
   ring's 2 pt stroke at the row's edges and on List's gutter's left), is read for one colour. While the render draws,
   `noteGroupPrepared` records the groups that draw of the trial's view asks to be prepared (S8). Then `# decorated_step`:
   `step asked style header column gutter decorations rows slots decorated inked stray groups reach group_asks asks_outside
   asks_missing badged settle waited_ms draws`, where `header` is the view's header style, `column` its group column's
   width, `rows` the track rows wholly in view, `slots` those whose place is in view, `decorated` those with an icon
   `IconGlyphs.h` knows, `inked` those whose place isn't one colour, and `stray` places not one colour with no icon;
   `groups` the detected groups the rows in view meet, `reach` the detected groups those rows and 32 more each way meet
   (List's draw's overscan, `kDecoratedOverscanRows`), `group_asks` the groups the render's draw asked for, `asks_outside`
   those out of reach, `asks_missing` those in reach it didn't ask for, and `badged` the groups in view whose badge the cache
   has. In styles 0 to 2 the header rows ask instead, through the row range, which the row provider skips when it's the range
   it last prepared, so their group counts are for the record only. The render goes next to the plan as
   `decorated-<step>.png` (`# decorated_png`): it shows the library, so look, don't publish.
4. `# trial_end` with `status` (ok, no_panel or error), the steps done and `decorate_calls`. The overlay stays on to the end
   of the process.

**The verdict**, `probe_report.py --decorated-verdict <launch folder>`, which the driver prints, and exits 2 on a fail:

| Check | Goes by |
|---|---|
| The trial ran to its end | `trial_end status=ok` |
| The probe's decorator was registered and the panel took its 16 pt gutter | `trial_begin provider=1`, each step's `gutter=16 decorations=1` |
| The launch settled before the first step | `decorated_settle status=ok` |
| Every step of the plan ran, drew in its style and settled with its decorations in view answered | a line per planned step, in order, `style` the step's `display_style`, `header` its `header_display_style` where it gives one, `settle=ok` |
| List, the control: every track row in view has its icon in the gutter column | the list step's `rows` > 0, and `slots`, `decorated` and `inked` all `rows`, `stray=0` |
| Rows: every track row in view draws the decorator's icon in its slot left of the length (G1) | the same for the rows step |
| List, header style 3: every track row in view has its icon in the gutter column | the same for the list3 step |
| List, header style 3: groups asked for only where visible, every one in reach, each badge in view answered (G2) | for a step the plan marks `groups`: `groups` > 0, `reach` > 0 and `group_asks` = `reach`, `asks_outside=0`, `asks_missing=0`, `badged` = `groups` |
| The launch quit clean | `quit=clean` (quit-check: no crash report) |
| Nothing played | no `# guard` line |

On a build from before S7 the Rows step reads `inked=0` and the List step passes, which tells a Rows draw without its icon
from a provider that answered nothing. A view that asks for no group in header style 3, as before S8, reads `group_asks=0`
and `asks_missing` = `reach` in the list3 step, which fails the group check; an archive older than this trial's S8 step
writes no group counts at all, which fails it too. The report's "Decorated rows" section holds the checks for each launch of
a label and flags a failing one. `Tests/probe_report_check.py` holds the verdict on a fixture (`decoratedok`),
each check broken one at a time; `probe_sandbox_selftest.sh` the driver's refusals, the plan and the provider asked for, a Rows
step with blank slots failing it, and a list3 step asking for no group failing it.

**C5.** The view's two readers are named for the release gate (`spl_probeIconSlotForRow:` and
`rows_spl_probeIconSlotForRow:`, each under `#if SIMPLAYLIST_PROBE`), so `nm <release binary> | grep -cE
'spl_probe|[Pp]robe_?[Ss]tatus|nocoalesce'` would count them if one leaked.

**Not verified in the host** until `--decorated` runs on S8's archive: the whole trial, the list3 step and its group checks
with it.

## Fields refresh

P9S-F, for D331: Intake ships title-formatting fields (`%intake_status%`, `%intake_target%`, `%intake_collection%`) through
`metadb_display_field_provider`, and when a value changes it calls `metadb_io::dispatch_refresh` with the tracks whose value
changed, at most once a second, those tracks alone. SimPlaylist takes each `on_changed_sorted` by moving its metadb epoch
(S21, `Integration/LayoutCache.h`) and, for the list on screen, finding the changed tracks off main and reading a span around
them again (S20: within `kInlineSpanTracks`, 256, on main; longer off main; a window read again). Other lists' cached layouts
stop being clean, so their next switch back validates off main. This trial copies Intake's pattern with a field of the
probe's own and reports what it costs and whether the headers follow, and holds C10 (`p9s-design.md`): a field changed on a
list that isn't on screen shows in its header when that list comes back.

**The provider.** `probe_sandbox.sh launch --fields` sets `SPL_PROBE_FIELDS=1`, and the probe's constructor then registers
its own `metadb_display_field_provider_v2`, `probe_fields` in `OpenPathProbe.mm`, a local static as the status provider's is,
so every other launch has none (the host enumerates field providers once, so it has to be there at load). It answers one
field, `%spl_probe_field%`, from a store of values by track, read under a shared lock from whichever thread formats a title
(detection's parallel reads several at once) and written under an exclusive one on main. With the trial's store off, or for a
track with no value, it answers false, so nothing else changes. As Intake does, a round sets the values first, then calls
`dispatch_refresh` with only those tracks, on main.

**The timers it reads** (`Core/OpenPathTimers.h`), three of them new with it, each in a normal build nothing:

- `metadb_cb`: SimPlaylist's own `on_changed_sorted` (`Integration/PlaylistCallbacks.mm`): the epoch moved, the art cache's
  look at the tracks unless from a display hook, the note for the next flush. `a` tracks, `b` 1 from a display hook, `c` 1 if
  a panel was there.
- `cb_flush`: a flush of what the callbacks noted (`SimPlaylistCallbackManager::flushPendingNow`), whichever hop takes it, only
  one with something to take. The `h_*` marks and every panel's refresh are inside.
- `job_land`: a detection job's answer on main (`GroupDetectionService::detectAsync`'s hop), from the hop's start: the flush it
  takes first and the commit. `cont_hop`, `val_main` and `span_hop` begin off main as the answer is queued, so they hold the
  wait for main too; this doesn't. `a` 1 a continuation's, 2 a validation's, 3 a span's.
- And from before: `find_bg` and `find_hop` (the lookup off main and its answer on main), `span_sync` (an inline span, inside
  the answer), `span_bg` (a span off main, queued to read), `sync` (a window read on main), `rebuild` (an open), `val_bg` (a
  validation off main), `query_called` (`c` the tracks a read asks for), `cache_e` (`b` the entry's freshness) and
  `groups_complete`.

The report's sums of every measured span on main (the timing tables' first paint, the gap's "ours", Unaccounted) leave the
three new ones out, as they do the gap's spans (`probe_report.py`'s `FIELDS_SPANS`), so those rows still compare with labels
from before them.

`measure_open_path.sh --fields --label <name>` runs it, with no playback: one launch on a fresh run copy with the 10k fixture
active, `--fields` to the launch, a quit-check after it, the copy owned by the label (it keeps the fixtures' layout files
under the trial's header, so no `--reuse-run` runs on it). Its plan:

```json
{"kind": "fields", "f10k": {"name": "probe 10k"}, "f50k": {"name": "probe 50k"}, "gap_ms": 1000,
 "rounds": [{"k": 1, "layout": "contiguous"}, {"k": 50, "layout": "contiguous"}, {"k": 50, "layout": "scattered"},
            {"k": 256, "layout": "contiguous"}, {"k": 256, "layout": "scattered"}, {"k": 257, "layout": "contiguous"},
            {"k": 257, "layout": "scattered"}, {"k": 2000, "layout": "contiguous"}, {"k": 2000, "layout": "scattered"},
            {"layout": "all"}],
 "storm": {"rounds": 10, "k": 100, "gap_ms": 1000}}
```

The trial (`fields`), from the first draw:

1. **Ready.** The 10k fixture made active (the host goes back at launch to the playlist it remembers, D46, not to
   `prepare-run --active`'s seed). Then, through the config overlay as Preferences saves a preset, the group header
   `[%album artist% - ][%album%][ %spl_probe_field%]` (`OpenPathProbeCore.h`'s `kFieldsHeader`), no group pattern, no
   subgroups. With no group pattern a group starts where its header text changes, so the header pattern is the setting that
   makes a value change both the groups and the header text: a track whose value differs from its neighbours' starts a group
   of its own, and the header of every changed track's group ends in `" "` and its value. Then the settings taken
   (`settings_applied`) and the launch settled as the prefs trial waits (`# fields_settle`), and `# fields_ready`: the
   playlist on screen, what's up (`full`, `window`, `flat`), its tracks and groups. The overlay stays on to the end of the
   process.
2. **Rounds**, in the plan's order, each at least `gap_ms` after the one before and after that one went quiet. K rows:
   `contiguous` from the top row in view (the last K if the top is too near the end), `scattered` evenly over the list,
   moved on by the round's number times 7 modulo the gap so rounds change other rows, `all` every row. They get the round's
   value, `fr<nn>`, then `dispatch_refresh`. Up to 16 of the rows (the first, the last and spread between: `fieldsWatchedRows`)
   are watched: their group's header, read from the view's model (`groupStarts`, `groupHeaders`, `isGroupDetected:`), not
   from pixels, every 2 ms until each ends in the value (`updated=1`) or 3 s have gone (`updated=0`). Then the panels quiet:
   no note waiting for its flush, no panel work out, three looks 5 ms apart, once SimPlaylist's callback has come, up to 5 s.
   While the round is open the probe's watch takes from the marks the main thread's pieces, the lookup and the re-reads (any
   main piece marked off main counts in `off_main`), and `# fields_round` writes them.
3. **Storm.** `storm.rounds` rounds of `storm.k` scattered rows, each with its own value (`fs<nn>`) and rows, one each
   `storm.gap_ms`, with the same line. Rounds don't overlap: each starts at least a gap after the one before and not before
   that one is quiet, and `gap_ms` says when it came.
4. **C10.** 16 rows of the 10k fixture from its top row in view, as a contiguous round's. Then the 50k fixture made active
   and settled (`# fields_away`, the 50k list read under the new header, off main), `# fields_c10 step=away`, with `shared`
   the rows whose tracks the 50k fixture holds too. It is built from the same source playlists and, in base's fixtures
   (p2 and the start of p4 in the 10k one, all of p2 and p4 in the 50k one), holds every track of the 10k fixture, so all 16:
   C10 asks only that the 10k fixture is off screen when the refresh comes. Those tracks get `fc01` and a refresh
   (`step=refresh`: the 50k panel's lookup finds the ones it holds, `found`, and reads them again as for any refresh of the
   list on screen). Then the 10k fixture made active again, and its C10 rows' headers watched as a round's are, up to 5 s (a
   validation of the whole list off main): `step=back` says whether the open was a cache hit
   (`hit`), how the entry stood (`freshness`: `clean`, `file`, `marked`, `epoch` for one put at another metadb epoch, `none`),
   what completed it (`completion`: `clean`, `validate`, `window`), whether a validation ran and changed the groups, and
   whether and when the headers showed the value. The refresh moved the epoch, so the entry should read `epoch`, a validation
   run and the headers follow. A clean entry with the headers unchanged is S21's gap that C10 is about.
5. **Put back.** The playlist active as the trial began made active again, the provider's store off and emptied, and every
   track it ever gave a value refreshed, so every list and the host drop them (`# fields_put_back`). Then `trial_end`. The
   provider lets go of its handles there, on main (`takeHeld`; on a cut-short trial in `trial_end`, and in the probe's
   `on_quit` for one the quit cuts short): it is a local static, destroyed in exit's `__cxa_finalize`, and a handle released
   there is the quit crash of DEVLOG's 2026-11-06 entry.

```
# trial_begin     <t_ns>  index= kind=fields provider=0|1 setting=header panels= rounds= storm= display=on|off locked=0|1|-
# fields_settle   <t_ns>  index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1
# fields_ready    <t_ns>  index= shown=<class> up=full|window|flat|none count= groups= applied=0|1 spec_hash=
# fields_round    <t_ns>  index= round= phase=round|storm k= layout=contiguous|scattered|all up= watched= in_view= gap_ms=
                          refresh_ms= cb_ms= cb_tracks= hook=0|1|- flush_ms= find_hop_ms= inline_ms= land_ms= rebuild_ms=
                          main_ms= lookups= lookup_ms= found= reread=<inline+bg+window+validation+open>|none main_tracks=
                          bg_tracks= reread_ms= field_calls= latency_ms=<ms>|- updated=0|1 quiet=ok|timeout off_main=
# fields_away     <t_ns>  index= status=ok|timeout waited_ms= panels= work=0|1 changes=0|1 quiet=0|1
# fields_c10      <t_ns>  index= step=away shown=<class> rows= shared=     (or skipped=no_fixture|no_rows)
# fields_c10      <t_ns>  index= step=refresh rows= refresh_ms= cb_ms= lookups= found= main_ms= quiet=ok|timeout off_main=
# fields_c10      <t_ns>  index= step=back shown=<class> hit=0|1|- freshness=clean|file|marked|epoch|none|-
                          completion=clean|validate|window|sync_full|...|- validated=0|1 val_changed=0|1|- watched= in_view=
                          main_ms= reread= bg_tracks= reread_ms= latency_ms=<ms>|- updated=0|1 quiet=ok|timeout off_main=
# fields_put_back <t_ns>  index= handles= active_back=0|1 provider_off=0|1 quiet=ok|timeout
# fields_error    <t_ns>  index= reason=bad_round round= | reason=bad_storm | reason=fixture_not_shown round=
# trial_end       <t_ns>  index= kind=fields status=ok|no_panel|no_provider|no_fixture|lost_fixture|error elapsed_ms= rounds=
                          storm= guard_stops=
```

**How to read a round.** `main_ms` is SimPlaylist's work on main from the callback to the commit: how long `metadb_cb`,
`cb_flush`, `find_hop`, `job_land`, `rebuild` and `span_sync` cover together, each instant once (an inline span is inside the
lookup's answer, a flush inside a landing). Each piece is beside it: `cb_ms` the callback, `flush_ms` the flush,
`find_hop_ms` the lookup's answer with an inline span (`inline_ms`) and its commit inside, `land_ms` a span's or validation's
landing, `rebuild_ms` an open. Not in it: the draws, and the host's own work. `refresh_ms` is the `dispatch_refresh` call,
every component's callbacks in it if the host makes them there. `lookup_ms` is `find_bg`, off main, with `found` the tracks
it found in the list. `reread` says what was read again: `inline` (a span on main), `bg` (a span off main), `window`,
`validation`, `open` (an open with no window), several with `+`, or `none`; `main_tracks` and `bg_tracks` the tracks those
reads asked for, on main and off it; `reread_ms` the span off main and the validation, queued to read. `latency_ms` is from the
refresh to the watched headers in the model all showing the value: what a user sees within the next draw. `field_calls` is how
often the host asked the provider during the round. S20's span runs from the first found track to the last, so scattered rows
read most of the list again off main however few they are; contiguous ones read a span around them, inline while it stays
within 256 tracks.

**The verdict**, `probe_report.py --fields-verdict <launch folder>`, which the driver prints, and exits 2 on a fail. It judges
correctness only; no number ever fails it:

| Check | Goes by |
|---|---|
| The trial ran to its end | `trial_end status=ok` |
| The probe's field provider was registered (SPL_PROBE_FIELDS=1) | `trial_begin provider=1` |
| Every round and storm round of the plan ran | as many `phase=round` lines as the plan's `rounds`, `phase=storm` as its `storm.rounds`, no `fields_error` |
| Every round's headers showed its new value within the cap | `updated=1` in every round |
| Every storm round's headers showed its new value within the cap | `updated=1` in every storm round |
| C10: refreshed while another list was on screen, the switch back's headers showed the new value | `fields_c10 step=back updated=1` |
| Nothing of SimPlaylist's main-thread work was marked off main | `off_main=0` in every round and in C10's refresh and switch back |
| The launch quit clean | `quit=clean` (quit-check: no crash report) |
| Nothing played | no `# guard` line |

The report's "Fields refresh" section holds the checks, a table of the rounds and one of the storm (K, layout, what was up,
main ms and its pieces, lookup ms and what it found, the re-read and its tracks and time, the refresh call, the latency,
updated), the storm's p50 and max of main ms, lookup ms, re-read ms and latency, C10's line and the put back. It flags a
failing launch. `Tests/probe_report_check.py` holds the verdict on a fixture (`fieldsok`, synthetic): a round, a storm round
or C10's switch back that didn't update fails; a main piece marked off main fails; numbers alone, however large, and a clean
hit whose headers still showed the value never fail. `probe_sandbox_selftest.sh` holds the driver's refusals, the plan, the
provider asked for, the owned copy, and a stale round and a stale switch back failing it. `Tests/OpenPathProbeCoreTests.cpp`
holds the rows a round changes, the watched rows, the header test and how the pieces add up.

**The display.** Nothing in the trial waits for a draw, a window capture or a display-linked animation: the headers are read
from the model and the waits are on notes and work, so a run with the display off (P9S-G) judges the same. `trial_begin` says
how the display was.

**Measured in the host** (2026-11-25, `p9sf-fields` on 142d024d, 10k fixture, display off or on doesn't matter): pass. The
host's title formatting called the provider (`field_calls`), and SimPlaylist's `on_changed_sorted` came with `fromhook` set.
SimPlaylist's main-thread time per refresh was 1.0 to 3.2 ms from 1 row to all 10,000, and the storm's p50 2.0 ms, max 2.3.
Headers showed the new value 9 to 22 ms after `dispatch_refresh`. Contiguous changes re-read only around them (10 tracks inline
for 1 row, 64 for 50, 258 off main for 256, 2,001 for 2,000). Scattered ones re-read from the first changed row to the last,
nearly the whole list, off main: 9,806 to 10,000 tracks in 7 to 10 ms (`groupsChangedAt` merges the lookup's positions into
one range). C10 passed: the switch back found its entry marked, validated the 10k list off main, and showed the new value
after 22 ms. Not measured: lists far larger than 10k, where a scattered refresh's off-main re-read grows with the list.

## Search trial

U1-0 of `docs/design/2026-11-17-unified-search.md` (sections 5.2, 5.5, 6 and 7): before any search UI, the census of what the
Mac core gives for search, and what a keystroke costs on each corpus the design weighs. It answers master section 13's Q1
(does the Mac core have the index?) and picks the local corpus's shape. Probe only, as every trial here: none of it is in a
normal build.

`measure_open_path.sh --search --label <name>` runs it: four launches on one run copy with the 10k fixture active, the
first three as a cold-hit sample's. A quiet first launch on a fresh copy (`{"kind": "quiet"}`: the host's first-launch work
lands there), a fresh clone of that copy (`reclone`, so every file is new to the OS cache), the OS-cold search launch on the
clone, then the app-cold one on the same clone, then the off-main launch on it (below). Each search launch has a quit-check.
The copy is barred (`<label>.search.spent`) before the OS-cold launch starts, as that launch may hint its location however it
ends, and becomes the label's (`<label>.search`) once it is done; no `--reuse-run` runs on it either way, and an OS-cold
launch that didn't finish has its retry start from a fresh copy. A label, `--component`, `--dry-run` and `--no-daily-ok`,
nothing else. The search plan, and the off-main one:

```json
{"kind": "search", "cold": "os", "f10k": {"name": "probe 10k"}, "f50k": {"name": "probe 50k"}}
{"kind": "search_offmain"}
```

**Every custom index is made and let go on main.** On the Mac core 2.26 `search_index_manager::create_index` is main-thread
only, whatever `search_tools.h` says ("OK to call from any thread"): aba7a9b2's run crashed in every search launch at its
first `create_index` on the trial's queue, a deliberate bugcheck, `FB2K_BUGCHECK__ENSURE_MAIN_THREAD` (DEVLOG 2026-12-14;
`knowledge_base/03_SDK_SERVICE_PATTERNS.md`, section 13). The index's release unregisters through the same check, so the
trial lets every index go on main too: a worker searches an index by reference only, and hands the run back to main
(`searchHopToMain`) without keeping a reference of its own, so the run's last reference, and an index it may still hold, is
never dropped on the worker. Searching stays off main, as `search_tools.h` allows, and as the playlist indexes did in that
run.

The fixtures are found by name, as every trial's are (`target_fields`, from base's `index.txt`); the design's U1-0 says so
too.

**Read-only on the profile, but for one metadb row.** Custom indexes only; no playlist, playlist property or config key is
written, so the census before and after is untouched as for any launch. The tag-edit check needs a track whose title changes:
it gives one location nowhere (`<profile>/simplaylist-search-probe-tagedit.flac`, never opened, in no playlist, as the shadow
check's no-info tracks) two forced metadb hints, so the run copy's metadb holds a row for it afterwards. The quoting check
needs none: its tracks' info goes straight to the filter. **Privacy:** only counts, times, a query's length in characters and
its pick's number reach the events file. No field text, title, path or playlist name, and no hash of a text: a hash of each
growing prefix gives the text back a character at a time (the review of 7e36862e showed it for a salted FNV-1a), so
keystrokes are matched by pick and length.

The trial (`search`), from the first draw and a settled launch (`# search_settle`):

1. **Census** (5.2), on main: which services resolve (`tryGet` only: `get()` crashes an extension when one is missing), the
   library's state, and the library index's first `get_library_index()` and its time. Then Shape U's snapshot, timed whole as
   5.5 budgets it: the library's items (`get_all_items`, once the library has loaded), the union of every playlist's tracks,
   pointer-deduplicated, and the two merged (`snap_ms`, with its parts `lib_items_ms`, `pl_union_ms` and `merge_ms`). Browsing
   is off in every probe launch, so there's no role playlist to leave out. With no `search_filter_manager_v2` the trial ends
   there, `status=no_filter`.
2. **Picks.** 12 tracks of the 10k fixture (the snapshot's if it's missing) by a fixed seed (`kSearchSeed`, xorshift32), each
   one field's text with `formatTitle_v2_`, `[%artist%]`, `[%album%]` and `[%title%]` in turn. A track whose field has nothing
   to type, or whose first word is a query keyword (`All`, `Not` and the like, case aside: `searchIsQueryKeyword`), is passed
   over (`keyword_skips`). Typing a pick is its prefixes of 1 to 12 characters, whole UTF-8 characters, surrounding blanks
   trimmed.
3. **Shape U in one go**, on main, its whole build a main-thread stall: `create_index` over the snapshot, cold (the plan's
   `os` or `app`), the launch's first search on it off main (the first pick's first character, `# search_first`), and a
   second build, warm, let go at once. The active 10k fixture is warm before even the cold build: the panel showed it at the
   launch.
4. **Shape U in slices** (`union_sliced`), on main, the design's way out of a build too long for one turn: `create_index`
   over no tracks, then `add_tracks` over 4096 of the snapshot's tracks a run-loop turn (`list_partial_ref_t`, a
   `dispatch_async` to main between slices), each slice timed. Its line has the longest slice (`chunk_max_ms`), the slices'
   p95 (`chunk_p95_ms`, nearest rank as the report's), the empty create (`create_ms`), their sum (`total_ms`, also
   `build_ms`) and the wall time from the create to the last slice, the turns between included (`wall_ms`). Then a first
   search on it (`# search_first corpus=union_sliced`). It runs after the one-shot builds, so its tracks are warm
   (`cold=after_union`).
5. **Shape U's kind at 10k and 50k**, on main: `create_index` over each fixture's tracks (`u10k`, `u50k`). These and Shape U
   are the fit's points.
6. **The other corpora**, on main where the SDK says so: `create_playlist_index` for each fixture (`f10k`, `f50k`, the
   design's (a), kept out of the fit); the library index from the census; Shape P, every playlist's `create_playlist_index`,
   searched in turn with the hits merged and deduplicated; plan B, `test_multi_ex` over the snapshot 4096 tracks a chunk, the
   abort looked at between chunks (the design's `test_multi_here`, without its copy). Every build from step 4 on comes after
   the union has touched its tracks, so its line says `cold=after_union`; a build that defers its work shows about 0 ms, and
   Shape P has no cold figure.
   Then the **own engine** (`own`, U1-3, design S30): SimPlaylist's `TextIndex` over the snapshot, built on the trial's
   worker as Local builds it, each track's eight fields read through `get_info_ref`, joined and folded (`ownSearchText`,
   `LocalSearch.h`). Its line says `where=worker`, `ok` and the store's `bytes`. It is no custom index, so nothing about it
   waits for main. Then **the snapshot as Local takes it**, on main: the library's `get_all_items` in one call
   (`lib_items_ms`), then the playlists, at most 8,192 tracks a run-loop turn (`kLocalSliceTracks`, a long playlist in
   ranges), each turn timed (`snap_slice_ms`, the longest, target 16 ms, and `slice_p95_ms`). Its tracks are let go at once.
7. **flag_sort**, at 10k and 50k hits, on `u10k` and `u50k` (the custom indexes the provider would sort on, every track):
   one untimed warm-up search, then `ALL` plain and `ALL SORT BY` the library selection pattern with `flag_sort`, 3 times
   each, alternating which goes first, their medians logged (and each run); then once each, `ALL` with `flag_sort` and no SORT
   BY, and the plain hits sorted by the pattern (`sort_by_format_v2`). `same_order` holds flag_sort's order against the
   pattern sort's track for track, `same_keys` by the pattern's text (ties aside), and `implicit` says what order flag_sort
   gives a query with no SORT BY: the input's, the pattern's, the path's or another.
8. **Typing.** Each corpus in turn, in the order they were made: Shape U, its sliced build, `u10k`, `u50k`, `f10k`, `f50k`,
   the library, Shape P, plan B, the own engine. On the own engine a keystroke's parse is its words as Local takes them
   (`LocalQuery::parse`), folded, and its narrowing pass narrows when `LocalQuery::narrows` says so. Each pick is typed a character every 80 ms. Each keystroke aborts the one before, then on the serial worker
   `create_ex` with `KFlagSuppressNotify` (and `KFlagAllowSort`) and the search, each timed; a keystroke whose abort came
   before the worker took it up ends at once with `started=0`. Two passes: `full` searches the whole corpus at every
   keystroke; `narrow` searches only the last completed keystroke's hits while the text only grows (`searchNarrows`). The
   OS-cold launch types the full pass first and the app-cold one the narrowing pass first (`order=` on `trial_begin`), so a
   gain that is only the second pass's warmth shows as the launches disagreeing. Shape P has only the full pass. A pause of
   200 ms after each pick's last keystroke is done.
9. **Fixed queries** on every corpus but the own engine (syntax always runs on the core, S30), with no user text:
   `%codec% IS FLAC` and `%length_seconds% GREATER 300`.
10. **Bare words** (the design's open question 2): each pick's first word alone, against `"%artist% %album% %title%" HAS` it,
    on Shape U (plan B with no index manager), by the tracks each finds. Single words only: what a bare text of two words does
    isn't tested.
11. **Quoting** through an album query, the form U1-2's `LocalQuery::albumQuery` will build (`%album artist% IS "a" AND
    %album% IS "b"`): an album artist and an album each holding an AND and a double quote, quoted three ways (the quote
    doubled, a backslash before it, left as it is). Three tracks at locations nowhere, their info the probe's own, handed to
    `search_filter_v4::test_v4` as a metadb callback's data: the album's, a decoy holding what a query cut at a quote or an
    AND would match, and a plain album of one word. A rule passes when its query parses and matches the album's track alone.
    The control, the plain album's query unquoted (`IS zqsplprobeplain`), must match the plain album's alone, or the check
    says nothing; `quoted_plain`, the same in quotes, says whether the core takes a quoted value at all. `artistQuery` takes
    the rule `albumQuery` does, and isn't tested apart.
12. **Tag edit**: the location nowhere hinted with one title, a custom index over it and 100 real tracks, the title hinted
    again; then whether that same index finds the new title (`seen`) or still the old (`stale`), against a fresh index
    (`fresh`) and the metadb itself (`live`). Both indexes are made and let go on main, and searched on the worker.
13. **Aborts**: on Shape U and plan B, 10 searches each of one character, aborted 1 to 5 ms after they were queued, by a timer
    on main; the latency runs from the abort to the search's end on the worker. The line says where the abort landed:
    `offset_us` from the queueing, `abort_at_us` from the worker's start (below 0 when the worker took the search up after
    it), and `started`.

Then `trial_end`; the SDK objects, every index among them, are let go on main once the worker is idle. Every worker block
owns what it uses through a `GateHeld` (`ShutdownGate.h`), so the gate's wait at quit covers it, and no hop to main captures
one: the block lets its work go inside the gate and moves the run and the next step to main (`searchHopToMain`), which lets
them go there. A quit mid-trial aborts the running search and the run's longer work.

**The off-main launch** (`search_offmain`), the run's last, on the same clone, once: whether a custom index made on main takes
its tracks on a worker. From the first draw and a settled launch it takes the census (for the snapshot) and the picks (for one
text), then: `create_index` over no tracks on main; `add_tracks` off main, 4096 of the snapshot's tracks a step on the
trial's queue; one search off main (the first pick's first character); the release on main. Each step's begin line is written
(and so flushed) before the step runs, and its end line after, so a launch that crashes says which step it was in. A crash
is the answer this launch is for, not a failure: its `wait` takes `--crash-ok`, which passes a launch that ended before its
`plan_done` and writes `crashed.txt` (`pid=`, and `report=` the crash report by pid, or `none`); `run_launch` then skips the
quit-check and writes `crashed=1` and `quit=crashed` into `measure.done`. The driver never retries it and never fails the run
for it (a crash, a hang or another failure alike): it names the step the launch ended in and the crash report, and writes the
search report from the two search launches all the same. A rerun has nothing to do once it has a `measure.done`, crashed or
not. If the run copy is no longer the label's, it isn't run, and says so. A throw in it (`phase=threw`) is part of its answer
too, so it writes no `trial_error`.

```
# search_settle  <t_ns>  index= status=ok|timeout|error waited_ms= panels= work= changes= quiet=
# trial_begin    <t_ns>  index= kind=search cold=os|app|- order=full_first|narrow_first playlists= f10k=0|1 f50k=0|1
# search_census  <t_ns>  index= sim= sfm2= sfm3= lm4= lib_enabled= lib_init= lib_count= apm2= mdb2= libidx= libidx_ms=
                         pl_union= pl_union_ms= lib_items_ms= merge_ms= snap= snap_ms= lib_added= playlists=
                         (lib_* and libidx* - when what they need is missing)
# search_picks   <t_ns>  index= picks= keys= keyword_skips=
# search_build   <t_ns>  index= corpus=union n= build_ms= cold=os|app|warm where=main ok=0|1
# search_build   <t_ns>  index= corpus=union_sliced n= build_ms= cold=after_union where=main ok=1 chunk=4096 chunks=
                         chunk_max_ms= chunk_p95_ms= create_ms= total_ms= wall_ms=
                         (or ok=0 failed=create create_ms=, or ok=0 failed=add_tracks chunk= chunks=)
# search_build   <t_ns>  index= corpus=u10k|u50k n= build_ms= cold=after_union where=main ok=0|1
# search_build   <t_ns>  index= corpus=f10k|f50k|library|perpl|planb n= build_ms= cold=after_union where=main|-
                         [playlists= indexes=]          (or corpus= skipped=no_sim|no_fixture)
# search_build   <t_ns>  index= corpus=own n= build_ms= cold=after_union where=worker ok=0|1 bytes=
# search_snapslice <t_ns> index= n= turns= slice=8192 snap_slice_ms= slice_p95_ms= lib_items_ms= lib_n= wall_ms=
# search_first   <t_ns>  index= corpus=union|union_sliced app_cold=0|1 os_cold=0|1 ms= parse_us= search_us= hits= qlen=
                         aborted= err=                  (app_cold=1 on union, the launch's first; 0 on union_sliced)
# search_sort    <t_ns>  index= corpus=u10k|u50k n= plain_ms= flagsort_ms= reps= plain_runs= flagsort_runs= implicit_ms=
                         pattern_ms= same_order= same_keys= explicit= implicit=input|pattern|path|other query=all|tf cold=
                         err=-|threw
# search_key     <t_ns>  index= corpus= n= pass=full|narrow kind=typed|syntax pick= qlen= hits=<n>|- parse_us= search_us=
                         total_us= sorted=0 subset=0|1 aborted=0|1 err=0|1 started=0|1
# search_bare    <t_ns>  index= corpus= pick= qlen= word_hits= fields_hits= same=0|1|-
# search_quote   <t_ns>  index= rule=control|quoted_plain|doubled|backslash|bare ok= parsed= tested= album= decoy= plain=
                         via=test_v4
# search_tagedit <t_ns>  index= status=ok|threw|no_sim|no_hint_list before= seen= stale= fresh= live=
# search_abort   <t_ns>  index= corpus=union|planb n= delay_ms= offset_us= abort_at_us= started=0|1 latency_us=<us>|-
                         ended=aborted|done|error run_us=
# trial_end      <t_ns>  index= kind=search status=ok|no_filter|error elapsed_ms= keys= key_aborted= key_errors= corpora=
                         picks= guard_stops=
```

The off-main launch's, after its `search_settle`, `search_census` and its own `trial_begin`:

```
# trial_begin    <t_ns>  index= kind=search_offmain playlists= chunk=4096
# search_offmain <t_ns>  index= step=create phase=begin|end|threw [ms=]
# search_offmain <t_ns>  index= step=add_tracks phase=begin|end|threw chunk= chunks= n= [ms=]
# search_offmain <t_ns>  index= step=search phase=begin|end [ms= hits= qlen= aborted= err=]
# search_offmain <t_ns>  index= step=all phase=done n= chunk= chunks= chunk_max_ms= chunk_p95_ms= create_ms= total_ms=
                         wall_ms= search_ms= search_ok=0|1
# search_offmain <t_ns>  index= step=release phase=begin|end [ms=]
# search_offmain <t_ns>  index= step=- phase=threw     (a throw outside a step)
# trial_end      <t_ns>  index= kind=search_offmain status=ok|threw|error|no_sim|no_filter elapsed_ms= ...
```

Its `wall_ms` runs from the create to the last chunk's end line on main, the hops included; `search_ms` is the search's parse
and search.

`total_us` runs from the keystroke's queueing on main to its end on the worker, so it holds the wait behind the one before.
`sorted` is 0: the typing passes no `flag_sort` (the sort lines measure it apart). `hits` is `-` for a search aborted or in
error. A query that doesn't parse is `err=1`. `started=1` once the worker is past its pre-check and the parse began.

**The report**, `probe_report.py --search-report <OS-cold folder> <app-cold folder> [--search-offmain <off-main folder>]`,
which the driver writes to `<label>.search.md` and whose exit table it prints; it exits 2 if a search launch didn't settle
(`search_settle` not `ok`: the launch's own work may be in the times) or its trial didn't end `ok`, and the driver fails the
run then. What the off-main launch came to is an answer either way and never changes the exit code. It holds the census
and the snapshot with its ms per 10k tracks (the sandbox library is 15 tracks and can't speak for scale, S28: the per-10k
figures project to the daily library's count), every build, the first search on each of Shape U's builds, the off-main
launch's steps and outcome, p50 / p95 / max of parse and search by corpus
and query length (the full pass, both launches pooled), aborted (started and not) and errors by corpus, the narrowing pass
against the full one in each order, the 100k figure, flag_sort, the bare words, quoting, the tag edit and the aborts, then the
exit's verdicts by the design's rules. **An aborted keystroke counts as infinite** in every percentile: its user waited past
it, so a p95 is `inf` once more than 5% of its keystrokes were aborted, and each cell says how many were.

| Exit item | Goes by |
|---|---|
| Settled before the trial | `search_settle status=ok` in every launch |
| Q1 | `sim=1 sfm2=1 libidx=1` in every launch |
| Shape U's one-shot build on main | the longest cold `build_ms` of `corpus=union`, 16 ms or less (one frame), with its ms per 10k tracks and the warm builds beside it |
| Shape U's sliced build on main | its longest slice, the longer of `chunk_max_ms` and the empty create's `create_ms`, 16 ms or less in every launch; with the chunk p95, the wall time and its first search |
| add_tracks off main | the off-main launch: `ok` (every step ended and its search found, `search_ok=1`) with its chunk max and p95, the search and the wall time; `crashed` with the step it was in and the crash report; else how it ended and where (`unfinished`, `threw`, `search failed`), or `not run` |
| Corpus shape | Shape U needs a main-safe build path: the one-shot build within 16 ms, or the sliced build's longest slice within 16 ms, or add_tracks off main ok. With none, `Shape U not main-safe` (Shape P's p95 beside it, the call the user's). With one or more, the fastest path's wall time plus the first search after it (the longer of the two launches': the one-shot `build_ms` plus `search_first corpus=union`, the sliced `wall_ms` plus `search_first corpus=union_sliced`, the off-main `wall_ms` plus `search_ms`) must be 1 s or less, and Shape U's p95, the larger of the measured one at N (on `union`, or `union_sliced` with no keystrokes on `union`) and the fit's at 100k, under 30 ms, for Shape U; else Shape P if it meets the same two targets, its `perpl` builds (warm: they ran after the union's, so no cold figure) within 1 s and its p95 at its N under 30 ms (S30: the rule used to end "else P" without checking P); else undecided. Plan B only with `sim=0`; undecided with no keystrokes on Shape U, too few points to fit, or a main-safe path with no first search after it |
| Shape U's snapshot on main | the longest `snap_ms` over the launches, 16 ms or less; over that, slice the snapshot or keep the index (5.5) |
| flag_sort's cost | its median over the plain search's, fitted to 100k over `u10k` and `u50k`, under 5 ms |
| flag_sort's order | the pattern's (`same_keys=1`) in every record |
| flag_sort | on only if both hold |
| Narrowing | on only if the picked shape's full search is over 30 ms p95 (judged as the shape's for Shape U) and both typing orders show a lower narrowed p95 with no count differing |
| Debounce | 0, or 100-150 ms if the picked shape's p95 is over 30 ms; `-` while the shape is undecided or Shape U isn't main-safe |
| Local's snapshot in slices | the longest `snap_slice_ms` over the launches, 16 ms or less, with the library's `lib_items_ms` in its own turn beside it (S30) |
| Engine own | the own corpus's full-pass p95 at N, and scaled to 100k in proportion to N (a scan's cost is), both under 30 ms (S30) |
| Engine core | each pick's last key in the full pass on Shape U (`union`, else `union_sliced`), p95 at N, plus Local's 150 ms debounce, within 600 ms (S30) |
| Default engine (search_engine) | the engine that meets its target; the user decides when both do; `core` when neither does or `own` wasn't measured |
| Bare words, quoting, tag edit | what the lines show; quoting unanswered if the unquoted control missed, none if only the quoted plain album missed |
| Abort latency | p95 under 10 ms (section 7) |
| Census | `census=untouched` in each launch's `measure.done` |

The 100k figure is a linear least-squares fit, p95 = a + b n, over the custom indexes only (`u10k`, `u50k` and Shape U at N),
stated as a fit; there's no synthetic metadb top-up, and no fit when a point's p95 is `inf`. If it is over 25 ms a top-up trial
is designed then. Shape U's cold one-shot build with its first search is also shown scaled to 100k in proportion, for scale
only. The label's own report only says how each search launch ended, and flags one that didn't settle or didn't end ok; the
off-main launch gets a line of its own (its outcome and its last step), never a flag.

`Tests/probe_report_check.py` holds the report on a fixture (`searchok`, synthetic: both search launches and the off-main
one): each verdict, the fit, the percentiles with aborted keystrokes, and a slow Shape U, the only main-safe path's wall time
over 1 s and with its first search over, a one-shot build within a frame, a slice over a frame and an empty create over one
(no main-safe path), a main-safe path with no first search, the off-main launch ok, crashed in its first add_tracks and in its
create, unfinished, threw and with its search failed, a p95 over the gate at N with the fit under, a failed one-shot build, no
keystrokes on Shape U, keystrokes on the sliced build only, a censored custom index, no index manager (and plan B's narrowing
in both orders, one order, and orders that disagree), a slow snapshot, a cheap flag_sort, another order, a missed control, a
missed quoted plain album, a stale index, a changed census, a launch that didn't settle and a trial that didn't end ok.
`probe_sandbox_selftest.sh` holds the driver's refusals, the dry run, the four plans, the copy barred before the OS-cold
launch, the quit-checks, the owned copy, a core with no filter manager failing the run, and an off-main launch that crashes
in its first add_tracks: the run goes on, never retries it, names the step and the crash report, and writes the report.
`Tests/OpenPathProbeCoreTests.cpp` holds the picks, the prefixes, the keyword check, the pass order, the median, the narrowing
rule, the quoting, the slice count and the nearest rank.

**Before it runs** (S24): the classic reference is recorded from the 8ebce19d probe archive on the current base. Not measured
yet: aba7a9b2's run crashed in every search launch (above). The DEVLOG entry with numbers comes with the first run that ends.

## Search host trial

U1-4 of `docs/design/2026-11-17-unified-search.md` (sections 5.5 and 6): the real source host (`SourceHost.mm`), driven by the
probe as a jl_search element would drive it, against Local and three fake sources, before any search UI exists. It answers
U1's exit rows the host owns: a cancel storm leaves no late page and one `on_done` per task, a hung source reads "isn't
answering" at its deadline without blocking main, a throwing source is isolated and logged once, a flood stops at the limit,
and Local through the host meets its engine's target (S30): under the own engine 30 ms at p95 over every key, under the
core engine 600 ms at p95 over each pick's last key, its 150 ms debounce included (U3-1 P0). Probe only: none of it is in a
normal build (the `nm` rows above).

**The fake sources.** `probe_sandbox.sh launch --fake-source <spec>` sets `SPL_PROBE_FAKE_SOURCE=<spec>`, and the probe's
arming then registers three `jl_source_provider`s, Fake A, Fake B and Fake C (`SearchProbeFake.mm`, a GUID each), as local
statics, as the status and field providers are: the core takes a component's services as it loads it, and the host lists
providers once, at the first session, so they are there or not for the whole launch, and every other launch has none. The
spec says who the three are, for the whole launch, as the contract wants a provider's kinds and context constant (U3-2 P2);
any other text registers none:

| Spec | Fake A | Fake B | Fake C |
|---|---|---|---|
| `1`, this trial | tracks, list, no resolve, debounce 0 | the same | the same |
| `stream`, the search flow trial's stream launch | tracks and albums, list, resolves | tracks, Enter-only, resolves | tracks, Single, resolves, debounce 400 ms |

Each answers whatever script the trial sets for it: pages (how many, track and album rows each, the tracks' total, the first
page's delay, the gap), those pages and then an error (`ErrorAfter`), a hang (never answers), an error, signed out, a racy
provider (`Late`: a page still goes out after a cancel), or a throw from `search()`, C++ (`std::runtime_error`) or Objective-C
(`NSException`). Every answer comes on main and a hop later, as the contract asks; `on_done` goes once per task. They ignore the
text they are given: their rows are "Fake row <n>" with ids `fake-<slot>-<n>` and "Fake album <n>" with ids
`fake-<slot>-album-<n>`. A trial may put real tracks behind them (`setTracks`, `setAlbumTracks`): track row n then has the
location of track n, counted round, but never its handle, as a remote source's rows have none, so every verb on it asks
`resolve()`. That answers a hop later: track rows with their tracks in order, an album row with the tracks set for it, a
query with every track the source holds.

**The host's record.** In a probe build `SourceHost.mm` records each task (the session source it searched for, its start,
cancel, first track page and `on_done`, its pages, those after the cancel, those that changed the session, its rows and last
total, whether its `on_done` was taken) and every call in `shared/jl_source_contract.h`'s form, so `violations()` checks
each provider's calls with its declared kinds and the host's limit (`kRowsPerKind`, 10). `hostProbeRecord(true)` starts it
afresh at each step. The record is the probe's only: the session behaves the same with it on.

`measure_open_path.sh --search-host [--engine own|core] [--split-local] --label <name>` runs it: one launch on a fresh run
copy owned by the label, the 10k fixture active (its picks are the search trial's, seed and prefixes), the engine pinned
(`{"search_engine": 1}`, own, unless `--engine core` pins `{"search_engine": 0}`) and named in the trial's plan,
`--fake-source 1` to the launch, a quit-check after it. A label, `--engine`, `--split-local`, `--component`, `--dry-run` and
`--no-daily-ok`, nothing else; `--engine` or `--split-local` with any other mode is refused. About 1 min (U3-1's runs: 51-58 s; the hang
step alone is 15 s). The plan (`"engine": 0` under core):

```json
{"kind": "search_host", "engine": 1, "f10k": {"name": "probe 10k"}}
{"kind": "search_host", "engine": 1, "split_local": 1, "f10k": {"name": "probe 10k"}}
```

**Local split (U3-1 P6, H7).** `--split-local` also pins `search_split_local` 1 (`{"search_engine": 1,
"search_split_local": 1}`) and names it in the plan (`"split_local": 1`, the second line). The host then lists Local as two
sources, Library (the session's source 0) and Elsewhere (1), before the fakes. `trial_begin` adds `split=` (the setting as
the host reads it) and `split_pinned=` (the plan's `split_local`, `-` with none); `search_host_enum` adds `locals=` (Local's
sources, 1 or 2). The local step writes each key's line once for each Local source, told apart by `source=`; each pick's
last key waits for both. The storm, flood, hang and throw steps take Library's source as Local's. A path alias (a link, or
a `/Volumes/...` path against `mac-volume://`) counts as Elsewhere (D27). The sandbox's library is 15 files, so most of a
pick's hits are Elsewhere's and Library's keys often have none.

The trial (`search_host`), from the first draw and a settled launch (`# search_settle`), one host session, each step with
the record afresh, the fakes' scripts set for it and the longest main-thread pass (two run-loop observers, wake to sleep,
installed for the trial only):

| Step | What it does | Line |
|---|---|---|
| enum | opens the session; the sources in order, Local first, the three fakes found | `search_host_enum providers= sources= order= local_first= fakes=` |
| warm | one text, so Local builds its corpus (snapshot slices on main, the engine off it); under core once the debounce is out | `search_host_warm ms= timed_out= tracks= engine= snap_ms= slice_max_ms= lib_items_ms= own_build_ms= core_build_ms=` |
| local | the picks typed a character every 80 ms, 200 ms between picks; per key, setText to Local's first track page (`track_ms`) and to its `on_done` (`ms`), which since U3-1 P2 comes after the albums and artists; `group_us` Local's grouping of them on its search queue (U3-1 P2; `-1` none ended for the key); `hits` the track kind's last total (U3-1 P1; `-` unknown or no track page) | `search_host_key pick= qlen= engine= source= ms= track_ms= group_us= hits= status= aborted= started= same=` |
| storm | 300 keys 2 ms apart, every source searching each; Fake A in pages (3 of 3 rows, within the limit of 10), Fake B racy, Fake C at once | `search_host_storm source= tasks= cancelled= done_once= done_missing= done_extra= pages= late_offered= late_taken= violations=`, one per source, and `search_host_abort keys= gap_ms= timed_out= n= p50_ms= p95_ms= max_ms=` (Local's cancel to its `on_done`) |
| flood | Fake C sends 500 pages of 20 rows, no total | `search_host_flood pages= rows= changed= limit= line_ok= timed_out= violations=` |
| hang | Fake A never answers; its line watched for "isn't answering" | `search_host_hang deadline_ms= answering_ms= cancel_ms= tasks= dones= done_taken= violations=` |
| throw | Fake B throws C++, Fake C Objective-C, at one text; a second text 300 ms later; a second session opened | `search_host_throw source= kind= hidden= searches= logs= line_visible=`, one per thrower, and `search_host_isolated local= fake_a= fake_a_line_ok= second_sources= second_fakes=` |

`trial_begin` carries `engine=` (the setting as Local reads it) and `engine_pinned=` (the plan's `engine`, `-` when it names
none). Each step ends with `search_host_busy step= busy_max_ms= passes=`; since U3-1 P2 also `busy_at_ms=` (when the
longest pass began, from the step's start), `busy_pick= busy_key=` (where the local step's typing was then) and
`local_deliver_max_us= local_deliver_at_ms= local_deliver_hop=` (Local's longest delivery on main, its sink calls and
the host's work in them, when it began, and which hop: 1 the track page, 2 the albums, artists and completion): a delivery inside the longest pass is part of it. Since U3-2 P1 also `busy_cpu_ms=` and the
sections line's attribution, judged, draw, load and sampler fields (search flow trial, below), all reported: the Hang
step keeps its wall-time rule (design S41, D561), and under `--engine core` its known failure (D551) stands until its
excess is explained. A key's search is the first the host started for
Local's session source (`source=`, the session's index) at or after the key. A key is aborted when its search has no
`on_done` by the next key, ended other than ok, or was cancelled. A key that leaves the normalized query as it was, a space
after a word, starts no search: `same=1`, and the verdict leaves it out (u14host2 counted 12 such keys as aborted, so its
p95 read inf). A key whose search hadn't started when the next key came, Local's 150 ms debounce under the core engine,
is `started=0` (U3-1 P0; before it, such a key read `aborted=1`): no time, and neither a key nor aborted. Each pick's last
key, the warm text, the storm's last key that changed the query and the throw step's second text wait for Local's own
search to start and end (up to 5 s; the warm 60 s), as every recorded search being done says nothing while a debounce
runs. A source's name in a line has its spaces as `_`. The trial ends `trial_end kind=search_host status=` `ok`,
`no_fake` (the launch had no `--fake-source`), `no_sources` (Local or a fake missing from the session) or `error`, with
`keys= key_aborted= keys_same= keys_unstarted=`. **Privacy:** as the search trial: counts, times, a text's length and its
pick's number, never a typed text.

`probe_report.py --search-host-verdict <folder>` prints pass, or fail and which checks; `--search-host-report <folder>` the
checks with their evidence, Local's corpus, the abort latency, Local's album and artist grouping (U3-1 P2: `group_us`
p50, p95 and max, and `on_done`'s p95 against the track page's, reported, not judged), each step's longest main pass and
the storm by source, as markdown (the driver writes it to `<label>.search_host.md`), with the engine pinned; since U3-2
P1 also a table of each step's longest pass's CPU, blocked time, lock calls and waits, host and Local CPU, page-ins, most
CPU and waits in a pass, longest draw and sampler. Both exit 2 on a fail. The checks:

| Check | Pass |
|---|---|
| The trial ran | `status=ok`, `fake=1` and `engine=` the pinned engine at `trial_begin` (`engine_pinned`, 0 or 1; own when absent or `-`, a probe from before U3-1 P0); `local_first=1` and `fakes=1` |
| Cancel storm | every source `late_taken=0`, `done_missing=0`, `done_extra=0`; no violation but Fake B's `page_after_cancel` (its script); Fake B `late_offered` over 0, else the drop went untested; all four sources reported, Local with at least one task (under core the debounce leaves it one, the storm's last key's) |
| Hang | `answering_ms` from the deadline to 500 ms past it (the probe's mark comes before the host's start, so an earlier answer is the host's: it expires a search past its deadline on its whole-millisecond clock since U3-1 P2, when u31p2 read 14999.77 ms); the hang step's longest main pass under 16 ms; the hung task's `on_done` came once and wasn't taken; no violation |
| Throw | each thrower hidden, asked once, logged once, its line gone; Local and Fake A answered the second text, Fake A's line reads "Fake A — 3 tracks"; a second session lists one fake |
| Flood | one page changed the line (the rest past the limit cost no redraw), the line reads "Fake C — 10+ tracks", the contract's `rows over the limit` caught it, the flood ended |
| Local through the host (own) | p95 over every key (aborted ones infinite) under 30 ms at N, and scaled to 100k in proportion to N, under 30 ms too (S30) |
| Local through the host (core) | p95 over each pick's last key under 600 ms at N, the 150 ms debounce included (S30); every key's p95 and the debounced count reported, not judged |
| Local split (U3-1 P6) | with the plan's `split_local` 1 (in `plan.json`, or the probe's `split_pinned=1`): the trial ran with `split=1` and `locals=2` and the pin not refused (a launch not split must read `split=0` and one Local source, a line from before P6 neither); the Local check above once for each source, its own keys alone, named ", Library (source 0)" and ", Elsewhere (source 1)". A probe from before P6 refuses the pin and echoes nothing: the plan's word fails it (U3-1 P6 review) |

A key's time is its `track_ms` (the first track page, what the strip first shows) when the line has one and it is 0 or
more, else its `ms` (lines from before U3-1 P0 have only `ms`). A `started=0` key has no time, except a pick's last key:
nothing came after it to swallow its search, so it is infinite. The evidence gives the debounced keys' count under both
engines. The abort latency is reported against the design's 10 ms (section 7), not judged; so are the other steps' main
passes; under core the storm usually leaves no cancelled Local search to time. The label's own report has a "Search host"
section with each launch's verdict, and in every label it flags a launch with no `search_host` trial whose `# search_idle`
at quit says the host listed providers (`enumerated=1`) or Local built a corpus (`builds` over 0): U1's exit row, classic
unchanged without jl_search. A launch with no such line, from an older probe or with no quit, says nothing.

`Tests/probe_report_check.py` holds the verdict on two fixtures (synthetic). `hostok`, an own launch in the lines from
before U3-1 P0 (no `engine_pinned`, `started` or `track_ms`), so read as before: each check's evidence, and each broken in
turn (an error end, no fakes, the core engine with nothing pinned, Local not first, a late page taken, a task with no
`on_done` and one with two, a racy page from Local, Fake B sending none, a source missing, an answer late, early and never,
a long pass in the hang and one elsewhere that isn't judged, U3-2 P1's fields passing and not changing the hang's wall
rule, their report table, the hung task's `on_done` taken, a throw logged twice, a
thrower asked again or still shown, Local silent after the throws, a second session listing a thrower, a flood that redrew
per page, wasn't capped or wasn't caught, an aborted key, a slow key, the fit at 100k, two failures in order, abort latency
over 10 ms), a debounced key neither a key nor aborted, a pick's last key never started infinite, and a key timed at its
track page or, with none, its `on_done`. U3-1 P6's split, derived from `hostok` (each key's line for source 0 and 1,
`split=1 split_pinned=1`, `locals=2`): it passes with a Local check for each source, a slow Elsewhere fails that one alone,
no Elsewhere lines fail it, the split read as 0 or one Local source fail the run, a launch not split that read 1 fails,
and a split plan on a probe that refused the pin fails.
`hostcore`, a core launch (`engine_pinned=0`): it passes, at 590 and 599.9 ms, and
fails at 610; its time is the track page's, not the `on_done`'s, which it falls back to with none; a last key never started
or aborted fails; a slow key before the last isn't judged; a setting other than the pinned engine, or a pinned engine
neither own nor core, fails the trial's check; Local's one storm task passes and none fails; the report names the engine.
Then the command line, and the `# search_idle` flag (no line, a quiet one, providers listed, a corpus built, the search host
launch exempt). `probe_sandbox_selftest.sh` holds the driver's refusals (`--engine` without `--search-host`, a value
neither own nor core, none), the dry run, the plan, `--fake-source 1` on that launch alone, the quit-check, the owned copy,
the report's section, a late page taken failing the run, and a core launch: its dry run, its plan (`"engine": 0` and
`{"search_engine": 0}`), its pass by the core's row, `engine_pinned=0` in its events; and a split launch: `--split-local`
refused without `--search-host`, its dry run, its plan (`"split_local": 1` and `{"search_engine": 1, "search_split_local":
1}`), a Local row for each source, `split=1 split_pinned=1` in its events. `Tests/SearchSessionTests.cpp`
holds the session's side of the flood: rows past the limit are dropped and a page that changes nothing says so.

**Before it runs:** it needs a probe build with the fake sources (`./Scripts/build_probe.sh`). Its runs' numbers are in
the DEVLOG (U1-4 on; U3-1's under 2026-12-19).

## Search flow trial

U2-1 of `docs/design/2026-11-17-unified-search.md` (U2 and its exit): the jl_search element (`JLSearchController`) driven
through its own field, as a user's keys reach it. Typing goes through the field editor's `insertText:`, Return through
`doCommandBySelector:` with `insertNewline:`, as a key press arrives there. It answers the U2 exit's rows the element owns.

**The layouts.** `Scripts/layouts/search-browser.txt` is a `jl_search` alone, its embedded Browser below the field.
`Scripts/layouts/search-split.txt` is `jl_search jl_browser=none` beside a `simplaylist jl_bind=role:browser` panel.
`Scripts/layouts/search-shell.txt` (U3-1 P3) is `jl_shell mode=tabs pages=jl_search`: the element as a JL Shell page
(`shell-tabs.txt` has none), and since S43's K6 `pages=jl_search,simplaylist`, whose second page is the shell's Playlist page.
`Scripts/layouts/search-plain.txt` (K6) is a `jl_search` with its Browser beside a plain `simplaylist`.

**The reference index.** Before typing, the trial builds its own index over Local's corpus, with the plan's engine. The
corpus is the library and every playlist, deduplicated, as Local and the search trial's census take it. The own engine's
`TextIndex` is built on the trial's worker; a core custom index on main (the Mac core's `create_index` is main only). A
text's hits there are what the strip should show: the core gets `LocalQuery::build`'s query, the own engine `parse()`'s
words, folded, as Local sends them. A text Local would send to the core while the own engine is pinned isn't compared.

`measure_open_path.sh --search-flow --label <name>` runs seven launches. Each is on a fresh run copy owned by the label,
with the 10k fixture active (its picks are the search trial's), the own engine pinned and a quit-check after it. `--rows`
names the launches to run when not all are wanted, by the table's rows:

| Launch | Row | Layout | Browsing |
|---|---|---|---|
| 1 | `search_flow` | search-browser.txt | on (`jl.browsing.enabled` 1) |
| 2 | `search_flow_off` | search-browser.txt | off: the switch absent and unpinned, the old key seeded at 1 (`--seed-legacy-browsing 1`, U2-2) |
| 3 | `search_flow_split` | search-split.txt | on |
| 4 | `search_flow_splitlocal` | search-browser.txt, `search_split_local` pinned 1 | on |
| 5 | `search_flow_instant` | search-browser.txt, `search_mode` pinned 1 | on |
| 6 | `search_flow_plain` | search-plain.txt | on |
| 7 | `search_flow_shell` | search-shell.txt, with `prepare-run --add-component foo_jl_shell` (the daily install's JL Shell) `--seed-browsing 1` (the shell reads Browsing from the store, not the probe's pin) | on |

Launch 7 (U3-1 P3, plan `"shell": 1`) types no window pick and one pick, writes its sections line and `search-shell.png`,
then its `shell_link` step (K6), and ends there. Launch 6 (S43, K6, plan `"plain": 1`) types nothing: its one step is
`plain_link`. Both are below ("Links"). The host makes its own saved playlist active again just after a launch, so launch 6
makes the 10k fixture active before its step and waits for the plain panel to show it. In launch 7, with Browsing on, the shell follows that switch to
its Playlist page, which hides the element: the trial finds it hidden, asks for its page as Cmd+Shift+F does (`JLSearchPageRequest`,
`shared/jl_search_page.h`) and waits up to 10 s before it begins (`page_asked=1`), and looks again before the typing. At the
end of both the playlist active before the step is active again. Launch 4 (U3-1 P6, H7, plan `"split_local": 1`) runs with Local split into Library and Elsewhere; its steps
are below ("Local split"). Launch 5 (S43, plan `"instant": 1`) runs in Instant; its steps are below ("Instant"), and it
types no pick. Every other launch has `search_mode` 0, Preview. Launch 2 is U2's first use (D497): with the switch unpinned, the prompt's [Turn On Browsing] writes the run copy's store.
The base has no role playlists; the trial's `turn_on` step checks that (no Browser, no Now Playing, no switch before the
click) instead of a clean-up option.

A label, `--component`, `--dry-run` and `--no-daily-ok`, nothing else. About 3.5 min (U3-1 P6's runs: 3 min 19 s to 3 min 49 s) before launches 5 and 6, whose time isn't measured yet. The plan:

```json
{"kind": "search_flow", "f10k": {"name": "probe 10k"}}
{"kind": "search_flow", "f10k": {"name": "probe 10k"}, "split_local": 1}
{"kind": "search_flow", "f10k": {"name": "probe 10k"}, "instant": 1}
{"kind": "search_flow", "f10k": {"name": "probe 10k"}, "plain": 1}
{"kind": "search_flow", "f10k": {"name": "probe 10k"}, "shell": 1}
```

The trial (`search_flow`) starts from the first draw and a settled launch. It finds the layout's element: a view in a
visible window whose next responder is a `JLSearchController`, not hidden (launch 7 asks for its page first). The host's record (`hostProbeRecord`) is on for the trial,
so the trial can tell when Local's last search for a text has ended. With Browsing on, the trial waits for the Browser the
role panel's open makes. Each step writes `search_flow_step step= ok= playing= guard_stops=` and its fields:

| Step | What it does | Fields |
|---|---|---|
| ref | builds the reference index over Local's corpus, a file whose path comes in two Unicode forms once (Local's rule) | `search_flow_ref engine= n= second_forms= ok= ms=` |
| key | per pick (8): the field cleared, the text typed a character every 80 ms; once Local's search after the last key has ended and the strip has redrawn, its count read off "Local — N tracks". Since U3-1 P2 also the line's album and artist counts and their "+" ("12 albums, 7+ artists"), and the reference's albums and artists: its hits, every one, formatted with Local's script and grouped by Local's keys (`Core/LocalGroups.h`). First, before pick 0, the window pick (`pick=-1 window=1`): the one letter "e", a text past Local's 2,000-hit grouping window, for the album and artist check alone; the typing's counts leave it out | `search_flow_key pick= qlen= keys= settled= strip= ref= match= settle_ms= window= albums= artists= albums_plus= artists_plus= ref_albums= ref_artists=` (`match=-1`: not comparable; `-` unread) |
| sections | U3-1 P3, every launch, with each settled key line: the result sections as the element shows them. `shown`: the cover rule holds and the results view is up; `covers`: the embedded Browser's root at alpha 0 (`browser_alpha`, -1 with none) and the results a later sibling with its frame. The filled rows by section, the stale ones, the placeholders (rows and Show all) and Show all; `rows_ok` 1 when Tracks is min(4, the reference's hits) and, at 2,000 hits or fewer, Albums and Artists min(3, the reference's), -1 when the reference can't say. `busy_max_ms`: the pick's longest main-thread pass from its first key to the read, by the run-loop busy watch the host trial uses (`MainBusyWatch`); `pill_same`: the Browser panel's status facts (`statusFactsWithActive:`, visible, chrome none, follows active, and whether any visible Browser panel exists) as before the typing. Since the U3-1 P6 review, what ran in that longest pass: when it began from the pick's first key (`busy_at_ms`) and after how many of its keys (`busy_key`), the main thread's CPU time in it (`busy_cpu_ms`, `CLOCK_THREAD_CPUTIME_ID`; the rest of its wall time the thread was off the CPU), the jl_search elements' refreshes in it (`busy_refreshes`, `busy_refresh_ms`), Local's deliveries (`busy_deliver_ms`) and the trial's keys typed (`busy_keys`, `busy_type_ms`: insertText, the element's textChanged and its refresh inside it, so that refresh counts in both); and the most CPU time any one pass of the pick took (`cpu_max_ms`). The watch's observer runs before AppKit's display and Core Animation's commit at each pass's end, so their time is in no pass. `busy_refresh_ms`, `busy_deliver_ms` and `busy_type_ms` are wall time, so what they leave of the CPU is a lower bound. Since U3-2 P1 (design S41), the rest of the longest pass, CPU unless said: the probe's own work (`busy_probe_ms`: the trial's guard bodies and its workers' hops, less the product calls they make, the field's typing, clearing and Return); the main thread's blocked time, sampled (`busy_blocked_ms` the product's, `busy_probe_blocked_ms` the probe's, `busy_samples`: a probe thread reads the main thread's run state about every millisecond during a pass, and waiting or uninterruptible counts as blocked; runnable but not running counts as running); the calls that can take a lock a worker takes (`busy_lock_calls`: a `LocalTask`'s abort made, cancelled and destroyed on main, timed inside the task, so a release in a hop block's disposal counts; `busy_gate_waits`: main finding the shutdown gate's mutex held; `busy_lock_ms` wall in them, `busy_lock_wait_ms` off the CPU in them); SourceHost's own blocks (`busy_host_ms`), Local's submit and snapshot steps (`busy_local_ms`) and the element's cover hop (`busy_cover_ms`); the process's page-ins (`busy_pageins`); whether a trial worker ran in it (`busy_ref`). Then the pass with the most judged time, its CPU less the probe's own plus its waits (the larger of its blocked time and its timed waits): `judged_max_ms`, its `judged_wall_ms`, `judged_at_ms`, `judged_cpu_ms`, `judged_probe_ms`, `judged_wait_ms`; since U3-2 P1b its blocked time, lock calls, gate waits and page-ins (`judged_blocked_ms`, `judged_lock_calls`, `judged_gate_waits`, `judged_pageins`), and the pick's most judged time in a pass with a page-in stall's blocked time left out (`unpaged_max_ms`: a pass that paged in with no lock call and no gate wait counts its CPU less the probe's own and its lock waits; any other pass as `judged_max_ms` counts it; the page-ins are the whole process's, TASK_EVENTS_INFO, so the probe can't tell which thread paged in). Then the pick's longest display and commit after a pass (`draw_max_ms`, wall, from an observer after Core Animation's commit, reported), the load (`load1`) and `sampler=1` when the sampler read every sample of the pick, and since P1b read at least one | `search_flow_sections pick= window= settled= ref= shown= covers= browser_alpha= tracks_rows= albums_rows= artists_rows= stale= placeholders= show_all= rows_ok= busy_max_ms= passes= pill_same= busy_at_ms= busy_key= busy_keys= busy_cpu_ms= busy_refreshes= busy_refresh_ms= busy_deliver_ms= busy_type_ms= cpu_max_ms=`, since U3-2 P1 `busy_probe_ms= busy_blocked_ms= busy_probe_blocked_ms= busy_samples= busy_lock_calls= busy_lock_ms= busy_lock_wait_ms= busy_gate_waits= busy_host_ms= busy_local_ms= busy_cover_ms= busy_pageins= busy_ref= judged_max_ms= judged_wall_ms= judged_at_ms= judged_cpu_ms= judged_probe_ms= judged_wait_ms= draw_max_ms= load1= sampler=`, since P1b `judged_blocked_ms= judged_lock_calls= judged_gate_waits= judged_pageins= unpaged_max_ms=` before `draw_max_ms=`, and since K6 `state_saves= state_save_max_ms=` after it: macOS saving its windows' state for "reopen windows" (`NSPersistentUIManager`), on a timer of its own in whatever pass comes, 4 to 26 ms of waiting for the window server with under 2 ms of CPU. Its time is left out of every pass's times, and the Instant check's evidence names it |
| typing | what the typing left: the playlist count, the Browser's list, its undo and redo, the active playlist | `keys_checked= keys_matched= playlists_same= browser_same= undo_same= active_same=` |
| PNGs | U3-1 P3, Browsing on, after the typing: the element as drawn with the last pick's sections, Glass off (`glass_background` 0 through the config overlay, the settings applied: the sandbox's profile has it 1, so before the run17 fix every shot was Glass) and its window's appearance Aqua, then DarkAqua, then still DarkAqua with Glass on (1 through the overlay, as the panels trial's glass1), then the overlay removed. Each line says Glass as the element has it at the capture: the setting as read (`glass=`), the results view's `fill=` and own glass (`own_blur=`, Core/PanelHostParams.h's panelBackground), Reduce Transparency (`reduce=`) and the window's appearance. Each line also says whether the field and the strip show (U3-1 P4, run18: with Glass off the results' fill, unclipped since macOS 14, painted over both): each view not hidden, alpha 1, the root's own and inside it (`bar_view= strip_view=`), the strip's line count, the field's text the one the typing left (`field_text_ok=`), the largest spread of a colour channel over each one's pixels in the image, 12 pt in from the sides and 4 pt from the top and bottom (`bar_spread= strip_spread=`, run18's painted-over shots 0 to 2, drawn ones 183 to 222), drawn at 32 or more (`bar_drawn= strip_drawn=`), and whether the results view clips (`results_clips=`). Cut from the window's own image (`capture=window`), else the element's root drawn again (`capture=root`, no blur behind Glass). The shell launch: one, Aqua | `search_flow_png status= file= w= h= display= locked= shown= glass= fill= own_blur= reduce= appearance= bar_view= strip_view= strip_lines= field_text_ok= bar_spread= strip_spread= bar_drawn= strip_drawn= results_clips= capture=` (`search-sections-light.png`, `-dark.png`, `-glass.png`; `search-shell.png`) |
| focus | U3-1 P3, Browsing on: on the last pick's text, the field focused, Down through the field editor (`moveDown:`): the rows first responder at the first usable item, the strip's mark on Local, the cover kept a hop later; Up (`keyDown:` on the rows): the field, the text kept; Tab (`insertTab:`, from S49), then Esc: the field again; covered after the keys. The Browser panel made first responder (a click's stand-in): nothing covers (`resultsCover` 0, results hidden, the Browser at alpha 1). The field focused again: covered again. The field emptied, then Down: the embedded Browser's view first responder (`empty_down=-1` with `jl_browser=none`) | `covered= first= down_row= mark_local= cover_kept= up_field= esc_field= cover_after_keys= uncovered= recovered= empty_down=` |
| verb_off | U3-1 P4, Browsing off, after the typing: Local's first track row selected and Return sent to the rows view's `keyDown:`; the strip's last line Browsing's prompt within 10 s, its two buttons, nothing resolving, written, played, queued or shown (the router probe's counts) and no Now Playing; then [Not Now] clicked and the prompt gone a hop later, so the prompt step starts from none | `item= pressed= notice= buttons= showing= nothing= no_np= dismissed=` and the writes |
| prompt | Browsing off: Return on the last pick's text, the strip's last line read, its two buttons looked up | `returned= notice= buttons= showing=` and the writes |
| turn_on | Browsing off: [Turn On Browsing] clicked (`performClick:`); the config writes recorded from the click until the Browser holds a search and the Show has ended (30 s at most), counted as the switch, the router's owner keys for the Browser it makes (`jl.browsing.owner.browser`, `.copies`: its record, D211, expected), a panel's view state for the playlist it shows (`scroll_anchor.*`, no setting) and any other key, whose names `other_keys` gives with every id masked as `#` | `shown= only_switch= writes= switch_writes= owner_writes= view_writes= other_writes= other_keys= stored_before= stored= legacy_before= legacy= browser_before= browser_made= count= np_before= np_now= playlists_before= playlists=` |
| show | Browsing on: the candidates (each pick's first 1-3 characters, distinct, counted on the reference), then 14 Shows: the two nearest 10k alternating 12 times (the first 2 warm-up), the nearest 50k, the largest. Each: the text put in, Local settled, Return, the element's resolve ended and the Browser's origin a new gen, 400 ms, then the reads | `search_flow_candidates candidates= a_hits= b_hits= large_hits= largest_hits=`; per Show `search_flow_return show= hits= pair= warm= resolve_ms=`, stamped at the Return, and `search_flow_show show= ok= hits= count= count_ok= kind_ok= label_ok= gen_ok= holds= strip_ok= embedded= responder= focus= same_browser= settled= came= qlen= uncovered=` (U3-1 P3: nothing covers after the Show, its own check); the step `shows= shows_ok=` |
| nomatch | U3-1 P3, Browsing on, after the Shows: a ten-letter text with no hits, Local settled, Return; the strip's last line "No matches…" within 10 s, and nothing covers a hop later. It writes nothing, so the undo step after still sees the Shows | `returned= settled= notice= covered_before= uncovered= qlen=` |
| undo | Cmd+Z, then Cmd+Shift+Z, through the Browser panel's `performKeyEquivalent:` | `key_undo= back_one_show= key_redo= redo_last=` |
| verbs | U3-1 P4, Browsing on, after the undo step: eight verbs, each on one of Local's result items (Local's header, or with one source the first source), selected and its key sent to the rows view's `keyDown:`; before each the last Show's text typed again (the field cleared first, so Return's dismissal no longer holds) and Local settled, the item waited for (10 s). A `search_flow_verb verb= ok= item= settled= playing= guard_stops=` line each, `pressed= came= resolve_ms=` (the key to the outcome: a Play's or Queue's count moved, or a new Browser origin with no resolve running; 30 s at most), then a quiet 400 ms. `return_track` and `shift_return_track` (the second track row): Now Playing holds the held track rows (`probeHeldRowsAt:`) as a search with the typed text's label and Local's GUID, via empty, the recorder's start at its row 1 and that track the row's (`start= start_ok= starts_delta= plays_delta= lock_reached= result= fork_us= count= want= count_ok= kind_ok= label_ok= entity_ok= via_ok= item_ok= cover_kept=`, nothing playing, the results still covering). `option_return_track` (the first track row): the Browser the held track rows, its first the row's. `return_album`, `option_return_album` and `return_artist` (the first album or artist row): the Browser the reference's own count of the corpus's tracks with the row's key (`LocalGroups::kScript` over `unionList` on the trial's worker), labelled with the row's title, entity `<Local's GUID>/album/<id>` (or `/artist/`), one completed container resolve of Local's (`container_resolves=`, its pass `container_ms=`). `show_all`: the Browser every hit of the text, as Return's Show. Each Show also: kind search, a new generation, the list held, the panel showing the Browser shows it (`panel_ok`), the results uncovered, with the embedded Browser it first responder at item 0, and one undo point (Cmd+Z the list before, Cmd+Shift+Z the Show: `undo= redo=`). `q_track` (the first track row): the queue, flushed first, holds that track alone by handle (`queued= queues_delta= item_ok= cover_kept=`), then is flushed. Show all goes last, so the Browser then holds the last Show's hits, as the find step wants them; the step line is `verbs= verbs_ok=` | `search_flow_verb` per verb (above); `verbs= verbs_ok=` |
| row_drag | U3-1 P5 (D26), Browsing on, after the verbs: the last Show's text typed again and Local settled, as before a verb, Local's first track row and first album row waited for (10 s). The track row's dragging item (`-[JLSearchResultsView draggingItemAtIndex:]`, what a drag of the row starts with: the element's writer, SimPlaylistDragItem.h's `trackDragItem`) written to a pasteboard of its own and read back: `jl_pb::readEntities` gives one location (`read=`), the row's (`loc_same=`, against `probeRowLocationAt:subsong:`) with its subsong (`sub_same=`); the entity's `src` is Local's GUID (`src_local=`); `public.file-url` is there (`file_url=`) and names the track's file, the host's native path for the location (`file_same=`; a promise is read as a drop reads it); the plain text, when there is any, is the location (`text=location`; NSURL writes none for a file URL, so `text=-`; `other` fails); the drag's mask Copy in both contexts (`mask_copy=`). `kind=` is `item_url`, `item_promise` (every mac-volume track) or `pasteboard_item`. The first album row has no dragging item (`album_drag=0`). K4: a second dragging item of the track row on a pasteboard of its own, read as a drop that takes file URLs alone reads it (Playlist Organizer's): `public.file-url` among the board's types before any read (`types_file_url=`), then `readObjectsForClasses:` with `FileURLsOnly`, how many entries name a file (`urls_only=`, 1) and whether the first is the host's native path (`url_same=`). Reported, not judged: whether the drag carries the host's stats of the file (`stats_known=`, which decide only when the host has no path) and whether the native path goes through a symlink (`via_link=`, the share's link in the base's library) | `item= kind= read= src_local= loc_same= sub_same= file_url= file_same= text= mask_copy= album_item= album_drag= types_file_url= urls_only= url_same= stats_known= via_link=` |
| browser_back | S43 (K1), Browsing on, after the row drag: nine cases, each a `search_flow_back case= ok= playing= guard_stops= shown=` line. Each makes its own Show, the last Show's text typed again and Return (`row` and `edited`: Option+Return on Local's first track row), then sends Backspace to the `keyDown:` of the panel showing the Browser, its view first responder, a key repeat and the key's release as a running app gives them (through `[NSApp sendEvent:]`, where the element's key monitor is, then, unless it swallowed the event, to the window, as the sandbox's app is never active and has no key window to give a key to), and reads. `field`, `row`: Back to the field, to the row by its id. `command`: Forward Delete first, which does nothing, then Cmd+Backspace through `performKeyEquivalent:`, and the Browser's track menu built and not shown. `sorted`: the Browser sorted in between by a click on a header (`by=header`; `by=commands`, the panel's sort command, where no header shows). `put_back`: its first track removed by a host call, Backspace (nothing), the track put back, Backspace. `edited`: another text typed after the row's Show. `typed_again`: after Back the caret at the text's end, and a fresh Backspace sent the repeats' way, which must not be swallowed and must delete one character (the control), then the same text typed again and Return. `rebuilt`: Local's corpus rebuilt after the Show with no new search, then Back and Return. `other_show`: the fixture's first 3 tracks shown as a playlist panel's Show in Browser shows them (`showTracksAt`), then Backspace. Last, the last Show again for the steps after | per press `uncovered_before= taken= cover= focus=field\|row\|browser\|other text_whole= swallowed= removed= kept= hashes=` (`swallowed`: the repeat, by the monitor; `kept`: the Browser's tracks in order and its generation as before the key; `hashes`: how often its set was read whole for the key). For the same Return or verb after it `again= again_shows= again_kept= again_uncovered= again_responder=` (`again_shows`: `RouterProbeCounts.shows`, 0 when nothing was written). By case `row_ok=`, `forward_kept= menu= remove_item=`, `sorted= by=`, `gone= gone_cover=`, `typed= count= want= count_ok=`, `control= caret_end= fewer= way=app\|editor keyed= new_shown= new_shows= count_ok= uncovered=` (`way`: how the fresh key got in, `editor` where the app and the window gave the field nothing; `keyed`: the window was the app's key window), `rebuilt=` with the same `new_` fields, `replaced= count=`. The step `cases= cases_ok= last_show=` |
| browser_link | S43 (K6), Browsing on, after browser_back: the artist and album links in the panel showing the Browser, thirteen cases ("Links" below), then the last Show once more for the steps after | `cases= cases_ok= dbl_interval=` |
| empty | Return on an empty field | `returned= gen_same= no_notice= showing=` and the writes |
| fork | Return through the Browser panel's `keyDown:` on row 3, clicked first, the queue empty; with Browsing off, after the turn-on, and the trial ends there | `focus=` and the router trial's key fields (`start= starts_delta= direct= lock_reached= result= fork_us=`), `np_count= np_same= np_made=` (Now Playing made by this Play) |
| drag | rows 0-4 of the Browser panel dragged (`probeBeginDrag:`), the one item's entity list read back through `jl_pb::readEntities` | `rows= captured= read= same= first= local=` |
| find | Browsing on (H4, design S37): Cmd+F through the Browser panel's `performKeyEquivalent:`, the view first responder; the last Show's text typed into the find bar's field editor; once the bar's index is in (10 s at most), its matches read: comparable when Local's rule is the find's (the own engine, a text `LocalQuery::parse` calls plain words), then every Browser track matches, otherwise at least one must. Return in the field, then Cmd+Shift+G through the bar's `performKeyEquivalent:`, then Esc (`cancelOperation:`); 400 ms later the host's focus and selection read, and Cmd+Shift+F's steps run in the window (`runSearchPageShortcut`) | `took= typed= ready= comparable= count= browser_count= count_ok= first_ok= marks= status_ok= next_ok= g_took= previous_ok= closed= selected= focused= responder= host_focus= host_selected= shortcut= field_focused= qlen=`, or `why=` (`no_panel`, `no_browser`, `no_show`, `empty`) |

**Local split (launch 4, U3-1 P6).** `trial_begin` adds `split_plan=` (1 with the plan's `"split_local": 1`) and
`split_local=` (the setting as read) in every launch. The reference step also splits the corpus as Local does: the library's
items first, its end marked where the deduplication reached it (`search_flow_split_ref library_items= library_kept= kept=`),
so a hit kept before that end is Library's and the rest Elsewhere's. A path alias counts as Elsewhere (D27). The launch
types no window pick, then the 8 picks; each pick's lines once both Local sources' searches ended (the typing step counts
them as the key lines), then four steps, and the trial ends:

| Step | What it does | Fields |
|---|---|---|
| split lines | per pick: the strip's "Library — N tracks" and "Elsewhere — N tracks", the Return mark on each, whether a "Local —" line shows; the result headers in order, whether every item sits under its own source's header, each one's Show all; the reference's hits and its Library part, counted on the worker. `match`: both counts the reference's parts (-1 not comparable); `sum_ok`: the two summing to the hits | `search_flow_split_lines pick= qlen= settled= lib= else= ref= ref_lib= ref_else= sum_ok= match= marked_lib= marked_else= local_line= headers= headers_ok= lib_show_all= else_show_all=` |
| split_show | the pick with the most Library hits typed again for Library, then Elsewhere, both sources settled, and that source's Show all pressed (Return on it in the rows): the Browser holds the count its line says, as a search from Local, a new generation. A source whose line counts no hits has no Show all, which is ok when nothing was pressed | `search_flow_split_show source= settled= item= want= pressed= came= count= count_ok= entity_ok= gen_ok= ok=`; the step `shows= shows_ok= best_pick= best_lib=` |
| split_keys | S46, on split_show's pick, or "a" where no pick hits the library: Right at the text's end, Return, Left and Right in the Browser, a click on Library's line, each one's Browser count and the focus there, then the text typed anew with the mark on Library | `tested=` (0: no hits in one source) `lib= else= right= return= browser_left= browser_right= click= fresh=` |
| split_menu | the strip's menu where a right-click on its first line opens it (`menuAtPoint:`): six entries (S43, S46: Preferences last), "Preview while typing", checked, and "Fill the Browser as you type" (`modes_ok`), a separator and "Split Local Results (Test)", checked, its tooltip `LocalScope.h`'s; the same menu at the strip's far corner, off the lines (`off_lines`), and none just outside the strip (`outside_none`) | `menu= items= title_ok= on= tooltip_ok= modes_ok= off_lines= outside_none=` |
| split_link | K6: an album, or an artist, with tracks in both Library and Elsewhere, gone to ("Links" below) | `cases= cases_ok= dbl_interval=` |

**Links (S43's K6).** The artist and album links in a playlist panel, and the track menu's Go to Album and Go to Artist. A
`search_flow_link step= case= ok= playing= guard_stops=` line a case, then the step. For the cases the config overlay holds
three columns (Title, Artist, Album), group headers by album above the tracks, and List or Rows (the case's first word), and
is taken back after them. The track is the second of the list's first group of two or more tracks of one album, with both
names; where its links are is asked of the view's own hit test. The mouse events go straight to the view (`mouseMoved:`,
`mouseDown:`, `mouseUp:`), and the wait for the double-click interval is told of a press as its monitor tells it; a key goes
through `[NSApp sendEvent:]`, where that monitor is, and to the window itself only when it hasn't arrived, so it arrives once. A case that must bring a Show waits for it (30 s at most), one that must
not waits the interval and 1.2 s more. `dbl_interval` is the Mac's double-click interval in ms, 0 where nothing waits for it.

A Show's fields: `came= up_shows= shows= waited_ms= dbl_interval= count= want= count_ok= origin_ok= query_ok= focus_ok=
text_same= responder=`. `up_shows`: the Shows by the mouse-up, 0; `shows`: in all, 1; `waited_ms`: from the mouse-up to the
Show, not under the interval; `want`: the reference's own count of that album's or artist's tracks (as the row verbs'); the
origin a `search` of Local's `album` or `artist` entity with the name as its label (`origin_ok`) and the field's text as its
query (`query_ok`); the Browser's focus and only selection on the track clicked (`focus_ok`); the field's text whole; the
first responder the Browser's panel. A case with no Show has `shows=0 kept=1`, `kept` the Browser's list and gen as before.
A case that couldn't start has `why=`, the first thing missing: `no_playlist_page` or `no_show`, `no_panel` (none shows the
playlist), `no_track`, `not_ready` (the panel didn't settle), `no_artist_link`, `no_album_link`, `no_header_link`; split_link's is `no_album`.

| Step, case | What it does | Fields |
|---|---|---|
| browser_link list_hover | in a fresh Show, the mouse over the Artist text, beside it in the same row, and over its group's heading, then gone | `hover=artist hand=1 index_ok=1 beside=none beside_hand=0 header=album header_hand=1 gone=1` |
| list_covered | a text typed, the results over the embedded Browser: no hover and no hand at the same point. With `jl_browser=none` nothing covers the panel, and the hover stays | `typed= embedded= covers= hover= hand=` |
| list_album, rows_artist | a click on the Album text in List, on the artist line in Rows | the Show's |
| list_held | another track's Album text in that list: no Show, the focus on that track | `shows= kept= focus_ok= responder=` |
| list_back | Backspace after it, as browser_back sends it: the field's results again | the Back's |
| list_double | a double-click on the Album text: the wait dropped at the second press, the Browser's fork at that track recorded as the fork step's, Now Playing its list, no Show | `pending= cancelled=`, the router trial's key fields, `np_same= shows= kept=` |
| list_key, list_edit | a click, then Down, or a track added to the Browser, in the wait: the wait dropped, no Show; Down moved the focus one on | `pending= cancelled= added= shows= kept= from= to= moved=` (`from=`, `to=`: the focused track before the key and at the end; `kept=0` after the edit, its own change) |
| list_command, list_drag | a Cmd-click; a press, a drag begun and ended (`probeBeginDrag:`, `probeEndDrag`), the mouse-up: nothing waits | `none_pending= pressed= began= shows= kept=` |
| list_header | a click on the heading, the mouse then over the new list's heading | the Show's, `header=album`, and reported: `link_pass_max_ms`, the longest main-thread pass from the click to 400 ms after the Show |
| list_menu | the track's menu, built and not shown: Go to Album and Go to Artist first, then a separator; the album item's action sent | `menu= items=2 sent=` and the Show's, with no wait |
| plain_link list_artist, rows_artist | in the plain panel on the 10k fixture, a click on the artist: the Show, the fixture, its selection and the active playlist as the click left them, the embedded Browser focused. In Rows the track's album is shown first, as a link to what the Browser holds only moves its focus | the Show's, `list_same= active_same= selected_ok=` |
| rows_album | the same for a click on Rows' Album column (K3), right after rows_artist: the album's Show. The cases' look has Album as Rows' only column | the same |
| list_header, rows_header | a heading there has no link; a click on it selects its group | `header=none header_row= group_selected= shows= kept=` |
| list_drag, rows_drag | as list_drag above | the same |
| list_double, rows_double | a double-click beside the artist's text, then one on it: one Play each, recorded (`default_action`), of the same track | `other_plays= link_plays= same_item= shows= kept=` |
| list_key | a key sent to the field as the navigation's resolve has begun (the element's `probeNavigationRuns`): the resolve dropped, the focus kept in the field, the panel's own focus where it was (`from=`, `to=`) | `shows= kept= ran= dropped= focus= from= to=` |
| list_added | a track new to everything (a location nowhere, its tags hinted: the scene's artist and album) put in the fixture and its artist link clicked at once: the Show holds it too (`want`, one more than the reference's) with the focus on it; then taken out. The launch's last case, as Local's corpus keeps the track until its next rebuild. `stale=1`: Local's corpus didn't have it yet at the click | `hinted= tagged= stale= link= taken_out=` and the Show's |
| shell_link page | another playlist made active, then the fixture: the shell's follow rule shows its Playlist page (`why=no_playlist_page` when it doesn't: a JL Shell from before it), no Browser panel on screen (`reach=page`); a link live there, the menu with both items | `reach= hover= hand= menu= items=` |
| cold | Local's corpus let go (`releaseLocalCorpus`), then a click on the artist there: the Show and the Browser page with it | the Show's, `page= active_same=`, and reported: `nav_cold_ms`, the Show from the wait's end, and `link_pass_max_ms` |
| held | the Playlist page again, the same link: no Show, the Browser page up, the focus on the track | `shows= kept= page= focus_ok= responder=` |
| unknown | the Playlist page again, the element told to go to a key no track has: the page stays, nothing written | `began= shows= kept= page_stays=` |
| split_link container | the element told to go to the corpus's first album with tracks in both the library and outside it, with none to the first artist with both (`kind=album` or `artist`, `spans=1`): the Show has them all. With neither, to the first album with a name (`spans=0`), which doesn't test the split | `kind= spans=` and the Show's, with no wait |

**Instant (launch 5, S43's K2).** `trial_begin` adds `instant_plan=` (1 with the plan's `"instant": 1`) and `search_mode=` (the
setting as read) in every launch. The texts are counted on the reference first (`search_flow_instant_texts candidates=
ceiling= fill_hits= other_hits= near_hits= over_hits=`): the picks' first characters and a few letter groups; `near` the one
with the most hits up to the ceiling (15,000), `over` the one with the fewest above it, `fill` and `other` the two nearest
10,000 of the rest (`flowInstantPicks`). A text is put in at once, so no shorter text is settled or covers on the way, except
in instant_keys. Each step ends 400 ms after what it waits for:

| Step | What it does | Fields |
|---|---|---|
| instant_fill | `fill` put in the focused field: one Show, 300 to 600 ms after the edit, the Browser holding the index's count in Local's own order (its `localResolve` of the text), as a search with the text's label; the results never came to show (`covers`), the field kept the focus | `came= shows= count_ok= origin_ok= order_ok= wait_ms= waited= covers= uncovered= field=` |
| instant_again | nothing typed: no second Show | `shows= kept=` |
| instant_edit_back | a letter added and taken away within the 300 ms: one Show of the same tracks | the fill's, `back= same_tracks=` |
| instant_return | Return on the filled text: no Show, the Browser's list as it was, focused at its first row | `returned= shows= kept= first_row=` |
| instant_back | Backspace in the Browser (as `browser_back` sends it): the field focused, nothing written, nothing covering | `focused= shows= kept= field= covers=` |
| instant_keys | `other` typed a character every 80 ms: one Show, 300 ms after the last key. The short texts on the way may be over the ceiling; the results never come to show, as they wait for a pause | the fill's, without uncovered |
| instant_down | `fill` again and ↓ before its settle: the Show comes at once, its settle run before the 300 ms were up, then the Browser focused at its first row | `pending= down= at_once= shows= count_ok= first_row=` |
| instant_left | `other` and ↓ the same, and the focus taken from the field at once: the Show comes, the focus stays away from the Browser | `down= left= shows= count_ok= away=` |
| instant_esc | `other` put in and Esc before its settle: nothing written, the field empty | `pending= shows= kept= empty=` |
| instant_over | `over`: Local settled and a second later nothing written, the results covering, the line ending in "to show"; then Return shows them | `hits= settled= shows= kept= covers= to_show= return_shown= return_shows= count_ok= uncovered= first_row=`, or `why=no_text` |
| instant_near | `near` three times, `fill` between them: five Shows | `turns= turns_ok= hits=` |
| instant_ime | `other` put in, and with its settle pending `fill` as marked text over it (`setMarkedText:`): the settle gone, and 1.2 s later nothing written; committed (`insertText:`), one Show. AppKit tells the field no text change for marked text, so nothing is searched until the commit, in both modes | `pending= marked= marked_shows= none_pending= still_marked= committed=` and the fill's |
| instant_mouse | `other`, and a mouse-down in the Browser once its settle runs: the settle ran and the press was counted, nothing written | `settled= ran= counted= shows= kept= focus=` |
| instant_focus | `fill`, and the Browser made first responder once its settle runs, as Tab does: nothing written | `settled= ran= shows= kept= focused=` |

Each Show a settle made writes a line stamped at the router's Show call: `search_flow_settle case= ok= hits= count= shows=
order_ok= origin_ok= wait_ms= resolve_ms= hash_us= hash_tracks= show_ms= busy_max_ms= passes=` and the sections line's pass
fields. `case` is `fill`, `edit_back`, `keys`, `down`, `near`, `near_between` or `ime`; `wait_ms` runs from the last edit to the
settle, `resolve_ms` from there to its result, `hash_us` is the set hash of K1's key, `show_ms` the router's call. The trial can
also end `not_instant` (the setting read 0) or `no_candidates`.

After each, and after each sections line, the stacks of the passes that waited: `main_blocked pass_at_ms= blocked_ms= frames=` and after a tab the main
thread's stack, innermost first, taken at 6 ms of blocked time in a pass and every 4 ms more, 5 at most a pass and 96 a
launch (`pass_at_ms` from the same reset as `busy_at_ms`). Nothing is judged by them. A private function of the system shows
as the exported one before it in its library. Empty on Intel.

A Show is ok when the Browser holds every hit, its origin is a `search` with the text's label and a new gen, and the origin
holds the list. The strip's last line must be Local's (`strip_ok`). Until W18b met item 3 (D455, label w18b1) the Browser
held min(hits, 50,000) and a capped Show's strip read "Showing the first 50,000 of N": a label from then has `capped=` and
`cap_ok=` in place of `strip_ok=`, and its largest Show reads `count_ok=0` against today's rule. With the
embedded Browser, it must also be first responder with the Browser's focus at item 0. The Browser panel is the element's
embedded one, or the layout's role:browser panel with `jl_browser=none`. The trial ends `trial_end kind=search_flow status=`
`ok`, `no_element`, `no_picks`, `no_browser` (Browsing on and no Browser after 10 s), `no_reference`, `no_field` or
`error`. **Privacy:** as the search trial: counts, times, a text's length and its pick's number, never a typed text.

`probe_report.py --search-flow-verdict <folder>` prints pass (with "not tested" and the check, for a point the launch had
nothing to test with), or fail and which checks. `--search-flow-report <folder>`
prints the checks with their evidence, the reference index, each pick's sections, the PNGs, each row verb (count, want,
time to its outcome, Local's container pass, undo and redo), each Show's hits and times, the split launch's lines, the links'
cases and the Instant launch's settles, as markdown; the driver appends the seven launches' to `<label>.search_flow.md`. Both exit 2 on a fail.
`probe_report.py --search-flow-recur <run 1's launch folder> <run 2's launch folder>` (U3-2 P1), over two runs' launches of
the same row: fail when the same pick (its number, or the window pick) was forgiven in both, its longest pass 16 ms or more
by the clock and its judged time under 16 ms, or since P1b its page-in stall forgiven. Load moves between runs; a stall that comes back at the same text is the
product's or the probe's. A launch with no judged sections line fails it, as not comparable. Exits 2 on a fail; P1's gate
runs it over each judged launch (`search_flow`, `search_flow_split`, `search_flow_shell`) of two interleaved runs. The checks
(Browsing off: the first three, "Row verb with Browsing off", "Return with Browsing off", "Turn On Browsing" and "The first Play"; the shell launch:
"The trial ran", "Typed keys", "Sections while typing", "Field and strip drawn" and its links; the split launch: "The trial ran", "Typed
keys", the three split checks and its link; the plain launch: "The trial ran" and its links; the Instant launch: "The trial ran" and the six Instant checks):

| Check | Pass |
|---|---|
| The trial ran | `status=ok`, `element=1`, `browser_panel=1`; `split_local=1` when the plan pins the split, else 0 (a line from before U3-1 P6 has neither). The plan's word is its trial's `"split_local": 1` in `plan.json` or the probe's `split_plan=1`: a probe from before P6 refuses the pin (`pin_error reason=unknown_key`) and echoes nothing, and its launch fails here and in the three split checks, which the plan selects (U3-1 P6 review). S43: `search_mode=1` when the plan's trial says `"instant": 1`, else 0, the same way |
| Typed keys | the typing step ok: every comparable pick's strip count the reference's, nothing written |
| Album and artist counts | U3-1 P2 (M8): at every settled, comparable key, the reference's hits (`ref`) 2,000 or fewer: the strip's album and artist counts the reference's, no "+"; more: "+" on each non-zero album and artist count (Local groups its first 2,000 hits only). Fails "no key over the window" when no such key has more than 2,000 hits, and when no key counts an album and an artist: Local and the reference format the same script, so one that reads nothing on this core (the plan's risk 3) would agree at zero. A line from before P2, with no `albums=`, fails |
| Sections while typing | U3-1 P3: at every settled pick with hits, `shown=1`; with the embedded Browser `covers=1` and `browser_alpha=0.00`, with `jl_browser=none` `covers=0`; no `rows_ok=0` and at least one `rows_ok=1`; `placeholders=0`; `pill_same=1`; and the passes within the rule. No sections line (a probe from before P3) fails. **The rule since U3-2 P1 (design S41, D561):** each pick's `judged_max_ms` (a pass's CPU less the probe's own, plus its waits) under 16 ms, and its `busy_max_ms` (wall) under 33 ms, two frames at 60 Hz; a launch with 5 judged picks or more fails when the median of their longest passes' time off the CPU (`busy_max_ms` − `busy_cpu_ms`) is 4 ms or more (run21-run22's launches read 1.28-1.87 ms). Time waiting to be scheduled is forgiven, blocked time isn't: a pass of 16 ms or more by the clock that the rule forgave is named in the evidence with its blocked time, lock waits and page-ins. **The window pick's page-in stall (U3-2 P1b, run23):** on the window pick only (`window=1`, the first key after the launch), when its judged pass is 16 ms or more, paged in (`judged_pageins` > 0) with no lock call (`judged_lock_calls=0`) and no gate wait (`judged_gate_waits=0`), its blocked time is forgiven as preemption is: the pick is held to `unpaged_max_ms` under 16 ms and `busy_max_ms` under 33, and the stall is said on its own in the evidence ("page-in stall forgiven") and on its own line under the report's P1 table. run23's window pick read 20.19 ms by the clock, 3.81 ms of CPU and 16.61 ms blocked with 4 page-ins, and across its 10 launches the window pick's blocked time followed its page-ins. Every other pick, and a line from P1's build (no `unpaged_max_ms`), is judged as before. A pick with `sampler=0`, and every line from before P1, is judged by the old rule: the longest `busy_max_ms` under 16 ms (design 3.1, S33's hang rule), wall time. That rule failed on load alone (run20's 21.36 ms and its rerun's 20.98 and 16.25 ms on P6, run21's 18.28 ms on P5, run22's 16.12 and 17.07 ms), as a typical pick reads about 13.5 ms. The evidence gives the longest pass's attribution (U3-1 P6 review) and the judged pass's parts, and the report a table of each pick's longest pass and what ran in it, and since P1 one of the judged fields. Across runs, `--search-flow-recur` (below) |
| Glass shot | U3-1 P3 review: the light and dark PNG lines `glass=0 own_blur=0`, the Glass one `glass=1 own_blur=1`, none `reduce=1`, and `search-sections-glass.png` not `search-sections-dark.png` byte for byte (both dark). Lines with no `glass=` (before the fix) fail; so does a PNG that can't be read |
| Field and strip drawn | U3-1 P4 (run18), the Browsing-on launches and the shell launch: in every PNG `bar_view`, `strip_view`, `field_text_ok`, `bar_drawn` and `strip_drawn` all 1. A line without them (before the check) fails, as does a launch with no PNG |
| Cover follows focus | U3-1 P3: the focus step ok |
| Return uncovers | U3-1 P3 (D6): every Show `uncovered=1` and the nomatch step ok. Shows with no `uncovered=` (before P3) fail |
| Return with Browsing off | the prompt step ok: Browsing's prompt (design 3.2) shown with [Turn On Browsing] and [Not Now], no resolve, nothing written |
| Turn On Browsing | the turn_on step ok: the switch the click's one setting written, once (`switch_writes=1 other_writes=0`; the router's owner keys for the Browser it makes, `owner_writes`, are reported, not held), absent before and 1 after in the store, the old key as it was; no Browser before the click and one after, holding the Return's search; no Now Playing yet; one playlist more; nothing playing |
| The first Play | the fork step ok with `np_made=1`: Now Playing made by that Return in the Browser, recorded, nothing playing |
| Return shows the hits | the show step ok: every Show ok |
| Cmd+Z | the undo step ok: one Cmd+Z gives the Show before the last (one undo point per Show), Cmd+Shift+Z the last |
| Row verbs | U3-1 P4 (design 3.3): a line for each of the eight verbs, each ok, and the verbs step. A failing verb is named with its flags at 0, a count and its want, a delta that isn't 1, the router's result, Local's container resolves and a wrong start. No verb lines (a probe from before P4) fails |
| Row verb with Browsing off | U3-1 P4: the verb_off step ok. Launches from before P4 have none and fail |
| A result-row drag | U3-1 P5 (D26): the row_drag step ok, its failed flags named (an entity count that isn't 1, plain text that isn't the location, an album row that drags or none found, and K4's: no `public.file-url` among the types, a FileURLsOnly read with no file or another). Launches from before P5 have no row_drag step and fail; launches from before K4 are judged without its fields |
| Back to the results | S43 (K1): a line for each of the nine cases, each ok, and the browser_back step with `last_show=1`. After Back: `cover=1`, the focus in the field (`row`: on the row the Show came from), the text whole after a repeat the monitor swallowed (`swallowed=1`), `removed=0 kept=1`; the same Return then `again_shows=0` with the Browser focused when embedded; `hashes=0` after a sort and 1 after a track was put back; the same text typed again, and the same Return once Local's index was rebuilt, `new_shows=1`; nothing with a track out or after another Show. A failing case is named with what was off. Launches from before K1 have no browser_back step and fail |
| Album and artist links in the Browser | S43 (K6): a line for each of browser_link's cases, each ok, and the step. A failing case is named with its flags at 0, a hover or a heading that isn't the one expected, the Shows it brought, a Show within the double-click interval and a count that isn't the index's. The passes are reported, not judged. Launches from before K6 have no browser_link step and fail |
| Links in a plain panel, from the shell's Playlist page, with Local split | S43 (K6): the same for plain_link in launch 6, shell_link in launch 7 and split_link in launch 4. `spans=0` (no album and no artist in both sources) is "not tested", not a pass: the check's evidence and the verdict say so, and the launch doesn't fail for it |
| Empty Return | the empty step ok: the Browser's list and origin unchanged, no notice, no resolve |
| Return in the Browser | the fork step ok: the recorder's start at Now Playing's row 3, Now Playing the Browser's list, nothing playing |
| A drag | the drag step ok: 5 captured, 5 read back, 5 the same in order |
| Cmd+F finds in the Browser panel | the find step ok: Cmd+F taken, the text in the field, the index in, the count right (all the Browser's when comparable, at least one otherwise), the first match current with "1 of" said and marked; Return the second match (the first with one), Cmd+Shift+G the first again; Esc closed the bar, the marks gone, that track alone selected and focused in the view and the host, the view first responder; Cmd+Shift+F focused the element's field |
| Split lines | U3-1 P6: at least one line, and in every one `settled=1`, `marked_lib=1 marked_else=0`, `local_line=0`, `headers_ok=1`; when comparable, `match=1` and `sum_ok=1` (none comparable fails). How many picks hit the library is reported, not judged: the sandbox library is 15 files |
| Show all under Library and Elsewhere | U3-1 P6: the split_show step ok, a line for each source, each ok |
| Right in the field, Left and Right in the Browser and a click… | S46: the split_keys step ok; with `tested=0` it passes as NOT TESTED |
| The strip's menu | U3-1 P6: the split_menu step ok |
| Instant: a text fills the Browser | S43: instant_fill, instant_again, instant_edit_back, instant_keys and instant_near ok |
| Instant: Return, Backspace, Down, Esc | S43: instant_return, instant_back, instant_down, instant_left and instant_esc ok |
| Instant: over 15,000 hits | S43: instant_over ok. A run whose texts have none over the ceiling fails |
| Instant: composing, and a click or the focus in the Browser | S43: instant_ime, instant_mouse and instant_focus ok |
| Instant: the passes near the ceiling | S43: the sections check's rule (S41) over the `near` and `near_between` settle lines: CPU and waits under 16 ms, wall under 33 ms. The median guard takes the time off the CPU that isn't blocked: each full draw of the Browser waits about 4.5 ms for the window server at its commit, which the waits already count. The others' longest passes are said, not judged, as Return's aren't: the first fill of the launch waits for the window server (20 to 35 ms), and `keys`, `down` and `ime` draw the Browser twice, in the commit that ends a removal and again as the focus moves or the headers land (12 to 30 ms, at any count) |
| Instant: at 15,000 hits | S43: for each `near` settle, `show_ms` and the panel's refresh after it (its first `cb_flush` on main, up to its last `delta_e`), in proportion to the hits up to 15,000; the median under 8 ms. The rest of the flush is the commit of a removal's transaction, which draws the panel: the same at any count, said beside it and held by the passes' check. At 8 ms or more the ceiling (`kInstantMaxHits`) must come down before K2 ships; the evidence says what fits. A `near` text under 7,500 hits fails: it says too little |
| Return to the first grouped draw | p95 under 100 ms over the 10k pair's warm Shows: from each `search_flow_return` to the first visible draw after the Show's flush (`h_added` and the other flush marks) whose rows in view are grouped and not estimated, by the timing tables' rule. A Show with no such draw before the next Return counts as infinite |

The 50k and largest Shows are reported, not judged. The label's own report has a "Search flow" section with each launch's
verdict, and the `# search_idle` flag exempts a launch with a `search_flow` trial, as it does a `search_host` one.

`Tests/probe_report_check.py` holds the verdict on two fixtures (`flowok`, Browsing on, and `flowoff`, synthetic). It
checks each check's evidence, an old list's grouped draw before the flush not counted, and each check broken in turn: an
error end, no element, no Browser panel, a strip count off, a write, album and artist counts off, a "+" missing past
the window, no key past it, zero counts everywhere, a line from before U3-1 P2, a wrong label, focus not judged without the embedded
Browser, the undo, the empty Return, the fork, the drag, a missing step, the find (a count off, a missing step, a why), no
flush, slow draws and the prompt. U3-1 P3's: a pick not shown, not covering, a cover with `jl_browser=none`, rows off,
placeholders left, the pill changed, a 16 ms pass, nothing comparable, an unsettled pick and one with no hits not judged,
no sections lines; the focus step failed and missing, `empty_down=-1`; a Show left covered, the no-match Return failed and
missing, Shows from before P3; the Glass shot (`flowok` has the dark and Glass PNGs as files): the Glass PNG the dark
one's bytes, Glass off at the Glass shot, on at the light one, Reduce Transparency, a missing file, a failed capture and
lines from before the fix; the longest pass's attribution in the evidence, failing and passing, its table, and none for
lines from before; U3-2 P1's rule: its evidence, run22's two failures as P1 lines (pick 3's 16.12 ms with no waits
passes, the window pick's 17.07 ms passes preempted and fails with 13 ms blocked), judged 16.20, lock waits and the
probe's own CPU, the 33 ms ceiling, a median of 4.10 and 3.90 ms off the CPU, the shell's one pick, a pick with no sampler
judged by the clock, its table, and `--search-flow-recur` (the same pick in both runs, different picks, one run's alone,
lines from before, the command line); P1b's window-pick page-in stall (run23's passes and is named on its own, not as
waiting to be scheduled; on another pick, with a lock call, a gate wait, no page-ins, another pass of 16.40 ms without it,
over the ceiling, a line from P1's build and a pick with no sampler it doesn't; 15.90 ms without it passes; the recur
rule with the stall in both runs, with preemption in the other, and in one run alone; the report's table columns and the
stall's own line); the field and strip: their evidence, both painted over, another text in the field, a hidden
strip, lines from before the check and no PNG; U3-1 P4's verbs: the evidence, a container's count off, a Play from another row, one that
plays, one the router refused, a Show left covered, a container Local didn't resolve, no undo point, a queue of two, a
Play that uncovered, no row found, a missing verb line, no verbs step and no verb lines; the verb with Browsing off: its
evidence, one that played, no row pressed, and none; U3-1 P5's row drag: the evidence, another file and a move, an album row
that drags, no entity read with other text, a promise, K4's file-URL read (no type, no file, another file, unknown stats
and no link passing, a launch from before it), and no row_drag step; S43's Back: the evidence, each case failing in its own
way (a track removed, a repeat that deleted or wasn't swallowed, a second Return that wrote, one refused after a rebuild, the wrong row or focus, Cmd+Backspace not taken,
Remove in the menu, a hash after a sort and none after a track was put back, a Back with a track out or over another Show, the
control), a missing case, the last Show not put back and no browser_back step; S43's links: the evidence of each launch's step,
the plain, shell and split ones derived from `flowok`, the cases failing in their own ways (a Show after a double-click or too
soon, a hover beside the text or under the results, another count, a held album shown again, a wait not dropped, a key that came twice, a split link with nothing in both sources, a heading with a link in a plain panel, the
Browser page left behind), a missing case, no step, and the report's table; the shell launch's five checks, derived
from `flowok`; and U3-1 P6's split launch, derived from `flowok` (each key line a split line, Library holding 12 of pick 3's
hits): its six checks and their evidence, a part off the index's, parts not summing, the mark on Elsewhere, a Local line,
one header, a pick not comparable counted and not failed, no lines, a Show all short, a Library with no hits and no Show
all passing, one Show all missing, no split_show step, the menu unchecked, the split read as 0, a launch not split that
read 1, the report's table, and a split plan on a probe that refused the pin or didn't split, failing from the plan; and S43's Instant launch, derived from `flowok`: its checks and their evidence, each step failing in its
own way, a step missing, a pass of 17 ms, no settle lines, the ceiling's cost over 8 ms and from too few hits, the mode read
wrong in either kind of launch, a plan on a probe from before it, and the report's table. It also covers
the command line and the `# search_idle` exemption. `Tests/OpenPathProbeCoreTests.cpp` holds the strip line's count, its
counts by kind (`flowStripCounts`) and the candidates' choice. `probe_sandbox_selftest.sh` holds the driver's refusals, the dry run, the seven plans and layouts (the shell launch's
`--add-component foo_jl_shell`, `--seed-browsing 1` and `"shell": 1`, the plain launch's `"plain": 1`, the split launch's
`"split_local": 1` and the Instant launch's `"instant": 1`, the last two with their pins), the quit-check, the owned copy, the report's sections (the P3 rows in
the Browsing-on launches, the Glass and row verb rows in launches 1 and 3, whose fake writes its PNGs as files, the
field and strip row in launches 1, 3 and 7, the row drag, Back to the results and the links in launches 1 and 3, the other
launches' links, and the row verb with Browsing off in
launch 2, the split rows in launch 4, the Instant rows in launch 5), slow draws failing the Browsing-on launches, slow
Shows near the ceiling failing launch 5, and a double-click that navigates failing launches 1, 3 and 6.

**Not verified in the host**: a held Backspace as the window server repeats it (browser_back makes its own repeat). The links'
(K6): the cursor on screen and a press as the window server gives it, through the wait's monitor; every case, until
`--search-flow` runs on an archive from K6 on.

**Before it runs:** a probe build (`./Scripts/build_probe.sh`). Its runs' numbers are in the DEVLOG (U2-1 on; U3-1's
under 2026-12-19).

## Search stream trial

U3-2 of `docs/design/2026-11-17-unified-search.md` (S40, S41): the result sections while sources stream. The
`search_flow` trial with `"stream": 1` in its plan: the same element, field and typing, with Local and the three fake
sources of the `stream` spec ("Search host trial", the fake sources) sending pages, ending early, failing and being
cancelled under it. It answers "No reflow" (S40), each source's end and cancel as the element shows them, Enter-only, and what
redraws at those cadences cost main. The stream steps come in no other launch, and `--search-flow`'s launches have no fakes.

`measure_open_path.sh --search-stream --label <name>` runs it: one launch on a fresh run copy owned by the label
(`search-browser.txt`, the 10k fixture active, `{"search_engine": 1, "jl.browsing.enabled": 1, "search_mode": 0}` pinned),
`--fake-source stream` to the launch, a quit-check after it. A label, `--component`, `--dry-run` and `--no-daily-ok`,
nothing else. The plan:

```json
{"kind": "search_flow", "f10k": {"name": "probe 10k"}, "stream": 1}
```

**The rows on record.** `-[JLSearchController probeRows]` (a probe build only) gives the results as laid out: each line's
`LayoutItem`, its row's id (in memory only) and its frame in the window, so a strip that grows or a scroll moves it as the
user sees it. `probeRefresh`, nil in every other launch, is called at the end of each `refresh`; the trial reads the rows
there. That is the probe's own CPU (`ProbeOwn`), in no pass's judged time. `spl_probe::StreamFrames` (`OpenPathProbeCore.h`)
holds each redraw to the one before, while the normalized text stays the same:

- **judged**: a filled row keeps its row id and its frame from its first drawing, and is still drawn; a Show all with its
  count the same. `moved`, `id_changed` and `gone` count what broke it, `source_moved` what did as a source up to the row's
  own came, went, turned ready or grew;
- **judged by step**: `own_moved`, a filled row its own source's end moved up, its unfilled slots over it gone (an album
  row under empty track slots, S40's layout when no later source has rows). Wanted of Fake A's in `stream_collapse`, a
  fail anywhere else, so Fake A has four tracks in every other step that ends it early. `own_stood_ms` is how long such a row
  had stood where it was, at most: a redraw is no proof of a frame on the glass, and under a frame's time it was hardly seen;
- **reported**: a Show all moved up as its own source ended part-filled (S40's layout drops the unfilled slots over it when no
  later source has drawn rows); placeholders and stale rows that moved, with the cause (`collapse`: an earlier or the own
  source ended part-filled; `source`: one came, went, turned ready or grew; `other`) and whose collapse it was; and any line
  that moved between a Return and its outcome (an Enter-only source's sections come above a later source's rows then, D561).

**The steps.** First, not judged: the fakes given 12 tracks each from the fixture and Fake A 5 for each of 2 albums, every
one another file or subsong, so a row's track is found by its location alone; then the window pick's letter typed till
Local is warm, the sources read from the results' headers, and each fake's kinds, capabilities, natural context and debounce
as the host read them. Each step then empties the field and types the next pick's first keys (up to 6; a pick with query
syntax on the way is passed over, by the host's own test), a character every 80 ms, and waits till Local's, Fake A's and
Fake C's last searches have ended (5 s past the script at most). Keys at 80 ms cancel the fakes' earlier searches, so most
pages come after the last key: each step has two sections lines, `part=typing` up to a hop after the last key and
`part=after` from there.

| Step | What | Its fields |
|---|---|---|
| `stream_pages_50`, `_200`, `_1000` | Fake A 4 pages of 2 tracks and 1 album, Fake C 4 of 1 track, the first a gap after the search, then one every gap: all 4 track and 3 album slots, and Fake C's 4, filled | `gap_ms= a_filled= c_filled=` |
| `stream_cancel` | Fake A 5 pages at 200 ms, one more going out after each cancel (`Late`). After its second page one more key: the late page offered and not taken, its rows stale in their places until the new text's first page fills them | `gap_ms= second_page= late_after_key=` (late `on_page` calls from that key on, the typing's own cancels left out) `drawn= stale_refreshes= stale_kept= filled_in=` |
| `stream_error` | Fake A 1 track at 200 ms and another at 1100 ms, then failed, Fake C's rows there since 500 ms: its strip line "Fake A — Fake failed", its 2 rows kept, its empty slots blank | `gap_ms= line_ok= c_filled=` and the end's |
| `stream_keep` | Fake A 1 track and no album, ended at least 300 ms after Fake C's first page: its unfilled slots stay, blank | `order_ok= collapse_moved=` and the end's |
| `stream_collapse` | Fake A 1 track and 1 album, ended at least 300 ms before it: the unfilled slots go, and its album row and what Fake C has not drawn yet move up | the same |
| `stream_enter` | Fake B Enter-only: never searched by any step's typing, its line "Press Return to search Fake B". Then Return in the field, the mark on Local: Local's Show, and Fake B searched once | `line_ok= marked_local= shown= searches_after=`; the record below is from after the Return, `searches_b=` from before it |
| `stream_single` | Fake C 2 pages of 1 track: Return on its track row 1, Single's natural context: Now Playing holds that track alone, started there | `pressed= came= resolve_ms= resolves= track_refs= album_refs= refs_ok=` (what Fake C's one `resolve()` was asked for) `start= start_ok= starts_delta= plays_delta= lock_reached= result= np_count= want= list_ok= kind_ok= label_ok= entity_ok= item_ok= cover_kept=` |
| `stream_album` | Fake A 4 tracks and 2 albums: Return on its album row 0: the Browser holds the 5 tracks set for that album, in order, its origin's entity `{Fake A's GUID}/album/<id>`, its label the row's title, one undo point | the first seven, then `count= want= list_ok= kind_ok= label_ok= entity_ok= gen_ok= uncovered= undo= redo=` |
| `stream_list` | Fake A 4 pages of 2 tracks: Return on its track row 1: Now Playing holds all 8 held rows, started at row 1 | as `stream_single`'s |

The last three (P4) send Return to the rows view once their searches have ended, as the flow trial's verbs do, on rows with no
handle, so each goes through the fake's `resolve()`. The recorder takes the start: nothing plays. A step with no such row
says `why=no_row`.

**The source steps (S50, S51)** come last and type nothing. Fake A answers `related()` for its own tracks:

| Step | What | Its fields |
|---|---|---|
| `source_radio` | The element goes to the radio of Fake A's track 2: its 6 tracks, the entity `{Fake A's GUID}/radio/<location>` with no trace of the id `related()` gave, the seed focused, the panel and the strip's icon in the Radio style. Cmd+Z brings the list before and the search view's style, Cmd+Shift+Z the radio's | `came= undo= redo= kinds_ok=`, what was shown (`count= want= list_ok= entity_ok= label_ok= id_absent= focus_ok= resolves= related_refs=`), and `kind= style= lit= want_style=`, again with `undo_` and `redo_` |
| `source_menu` | The same radio from the Browser panel's track menu: "Fake A Track Radio", and each of Local's album and artist items with Fake A's under it (`pairs`). The source is asked and the Browser written again | `titled= enabled= pairs= sent= came= kinds_ok=`, then as above |
| `source_sorted` | That radio reversed, as by a sort: still the Radio kind, with no label; Cmd+Z: its own order, Radio. A track removed: the search view; Cmd+Z: Radio. A track added, and Cmd+Z: the same | `done= list_ok= kind= style= lit= want_style=`, each with `sort_`, `unsort_`, `less_`, `unless_`, `more_` and `unmore_` |
| `source_late` | A radio whose `resolve()` takes 1.5 s, another Show written in the Browser meanwhile: that one stays | `began= waiting= ended= newer= kept= related_refs=` |
| `source_failed` | "No radio for this track" in the strip, the Browser as it was | `began= ended= line_ok= kept= resolves=` |
| `source_album`, `source_artist` | A link's click in the Browser panel, as the view ends its wait: Fake A's | `came= kinds_ok= asks=`, then as above |
| `source_offline` | An artist link of Fake A's whose `resolve()` ends offline: Local's artist, with no word of Fake A's in the strip | `came= to_local= silent= related_refs=` |
| `source_save` | Save as Playlist on a radio of Fake A's, unmarked, and on one with TIDAL's GUID, reversed first, marked `radio:tidal` and of the Radio kind. The mark stays in the overlay; both playlists are removed | `unmarked= sorted= marked= kinds_ok= removed=` |
| `source_signed_out` | Fake A signed out: its radio item grey, no album or artist item of its, an artist link to Local | `grey= local_only= came= to_local= resolves=` |

Each has one line, `# search_stream_source`: `step= ok= playing= guard_stops=` and its fields. A row with no tag for a link says
`why=no_row`.

`stream_keep` and `stream_collapse` are typed once more when the first try settled, its slots by the rule, and only its two
events came in the other order or under 300 ms apart. Every line of a step names its try (`try=1`, `try=2`), a step line for
each: the last one's says how the step went, and the frames, the contract record and the passes of both are judged.

The end's fields: `later_first=` (Fake C's first page before Fake A's end, by the host's record), `apart_ms=`, `a_filled=
a_blank= a_waiting=` (Fake A's rows as last drawn) and `rule_ok=` (as S40 has them for that order).

| Line | Fields |
|---|---|
| `# trial_begin` | the flow trial's, with `stream_plan=1 fake=stream` (`plain` with spec 1, `none` without) |
| `# search_stream_sources` | `warm= order=Local,Fake_A,Fake_B,Fake_C tracks= warm_ms=`, then what the host read of each fake: `a_kinds=track,album a_enter= a_single= a_resolve= a_debounce=`, `b_...`, `c_...` (the kinds and capabilities from its list of the providers, the debounce from the warm-up's query, Single by the same call its verbs make) |
| `# search_stream_sections` | `step= part= try= lines=` (drawn at its end), then `# search_flow_sections`' pass fields from `busy_max_ms=` on, and the judged pass's own parts: `judged_refreshes= judged_refresh_ms= judged_deliver_ms= judged_keys= judged_type_ms= judged_host_ms= judged_local_ms= judged_cover_ms=` |
| `# search_stream_frames` | `step= try= refreshes= filled= show_alls= moved= id_changed= gone= source_moved= own_moved= own_by=<source>:<n>,... own_stood_ms= first_move=<source>/<section>/<slot>/<from y>/<to y>` (of `moved` and `source_moved`). `stream_enter` has a second one, `step=stream_enter_return`, after its Return, its counts going on from the first's |
| `# search_stream_soft` | `step= try= placeholders_moved= stale_moved= cause=<cause>:<n>,... collapsed_by=<source>:<n>,... show_all_moved= return_moved= return_most=`, with `stream_enter_return`'s as above |
| `# search_stream_step` | `step= try= ok= playing= guard_stops=`, the step's fields, then `settled= keys= tasks= done_once= pages_a= pages_c=` (sent in the step) `last_a= last_c=` (the last search's, from the host's record) `refreshes= late_offered= late_taken= violations=<source>.<rule>:<n>,... searches_b=` |
| `# search_stream_refresh` | at the end, a line a count of lines drawn: `lines= refreshes= mean_us= max_us=`, `refresh`'s own time without the probe's |

`trial_end` is the flow trial's, with `status=ok`, `no_stream_fakes` (the launch had no `--fake-source stream`), `not_preview`
(Browsing off or Instant), `no_tracks` (fewer distinct tracks in the fixture than the fakes need), `not_warm` or `no_sources`.
**Privacy:** counts, places, times and the fakes' own names; never an id, a title or a typed text.

`probe_report.py --search-stream-verdict <folder>` prints pass, with "noted" and the check for a pass over the CPU rule, or
fail and which checks (exit 2). `--search-stream-report <folder>` writes the checks with their evidence, each step's record and
moves, each part's longest and most judged pass by what ran in it (the refresh, Local's deliveries, the typing, the host,
Local, the cover, the probe's own) and the refresh's cost by lines drawn (the driver writes it to
`<label>.search_stream.md`). The checks:

| Check | Pass |
|---|---|
| The stream trial ran | `status=ok`, `stream_plan=1`, `fake=stream`, an element and a Browser panel, Browsing on, the own engine, Preview, no split; the four sources in their order, each fake read by the host as the spec has it, Local warm; every step there |
| Pages at 50, 200 and 1000 ms | `a_filled=7 c_filled=4` at each |
| No filled row moves | every try's `moved`, `id_changed`, `gone` and `source_moved` 0, and `own_moved` but for Fake A's in `stream_collapse`, over at least two redraws and a filled row. The soft lines are in its evidence, never a fail: whether a dimmed row that jumps a line matters is the user's to judge |
| A cancelled stream delivers nothing more | `late_after_key` over 0, `late_taken=0`, the contract's record has the late page, stale rows seen, kept and filled in |
| Each search ends once | in every try `settled=1 done_once=1 late_taken=0`, and no contract violation but `Fake_A.page_after_cancel` in `stream_cancel`, its script's |
| An error stays on its source | `stream_error`'s fields, `later_first=1 rule_ok=1` |
| An ended source keeps or collapses its slots as S40 says | `stream_keep` with no line moved by Fake A's end; `stream_collapse` with some, some of Fake A's own among the filled ones, and no blank left. A try before the last only for its order: `settled=1 order_ok=0 rule_ok=1` |
| Enter-only waits for Return | `searches_b=0` in every step, `searches_after=1` after the Return, whose Show was Local's |
| A Single source plays one track | `stream_single`: one resolve of 1 track, `np_count=1`, that row's track, the recorder's one start at `nowplaying:0` |
| A fake's album shows its tracks | `stream_album`: one resolve of 1 album, the list, entity, label and undo point |
| A fake's track row plays its section | `stream_list`: one resolve of 8 tracks, `np_count=8` in order, the start at `nowplaying:1` |
| Sections while streaming | S41's rule over both parts of every try ("Search flow trial", Sections while typing). Over it on CPU, waits or the median: **noted**, not failed (D561), with the probe's own share printed, as it is the product's cost with three more sources. A pass of 33 ms or more by the clock fails, as does a part with no line or no sampled line at all |

`Tests/probe_report_check.py` holds the verdict on `streamok` (synthetic) with each check broken in turn, the noted pass and
its exit code, the report's tables and the label report's line. `Tests/OpenPathProbeCoreTests.cpp` holds what counts as a move
(`StreamFrames`), the stale rows (`StreamStaleWatch`) and the steps' texts (`streamTexts`). `probe_sandbox_selftest.sh` holds the
driver's refusals, the dry run, the plan and its pins, `--fake-source stream` on that launch alone, the quit-check, the owned
copy, the report, a moved row failing the run, a fake the host read as another, numbers that can't be written and a long pass
noted.

The first run (u32stream1) typed at the wrong fakes: the stream spec's identities, set at dlopen, were built over when
`SearchProbeFake.mm`'s own initializer ran after `OpenPathProbe.mm`'s, so the host read three plain track sources. What the
probe's constructor sets must be constant-initialized or made at its first use; `# search_stream_sources` now says what the
host read.

**Runs on record:** u32bstream1 and u32bstream2 on 2935007d pass, with "Sections while streaming" noted; a launch takes about
50 s. Design S42 and `docs/DEVLOG.md` (2026-12-20) have the numbers. A real provider's threads, network and row contents it
can't show: the fakes deliver from main.

## Kinds trial

A2a and A2b of `docs/design/2026-12-18-display-profiles-and-file-info.md` (A.2-A.5, A.9): the display style by the kind of the
playlist a panel shows. A playlist `jl.playlist.kinds` marks `linked:*` is Linked, in `linked_display_style` (default 1,
Rows); the Browser while Browsing is on (its GUID the owner key `jl.browsing.owner.browser`), and any `role:browser`
panel, is the search view, in `search_display_style` (default -1, Main's); every other playlist is Main, in
`display_style`. `jl_style` goes first.

**Pins (I4).** Every run pins `linked_display_style` 1 and `search_display_style` -1 with D183's table (a plan's
`pin_settings` may pin either), and `startPlan` pins `jl.playlist.kinds` to "" with `configOverlay().pinString`, so the
daily profile's marks and kind styles never reach a trial. A kinds trial pins its own marks in their place and calls the
reader's `playlistKindsChanged()`, as plorg's write would set off the key's notify (A0). A plan with a `kinds` trial that
gives `browser_owner` (a GUID) has the owner key pinned to it in `startPlan`, before the router's start hop: the kind goes by
that key, the router finds no role property on the playlist and resolves no Browser, and no role panel makes one (an owner
is recorded, D211). A `role:browser` panel's playlist is the router's find (`RoleTarget`, K15: the resolved owner, never
the bare key), so the embedded Browser shows no playlist and is judged by its role. Nothing the trial does reaches the
store: every step records the component's config writes by name or family (`keys_written`), K5's menu choices write to
the overlay, and the trial makes the playlist active at its start active again at its end.

`measure_open_path.sh --kinds --label <name>` runs two launches, each on a fresh run copy owned by the label, with a
quit-check:

| Launch | Row | Layout | Pinned |
|---|---|---|---|
| 1 | `kinds` | `Scripts/layouts/kinds-pair.txt`: a panel that follows the active playlist (follow) beside one bound to the fixture (bound) | Browsing off, as every run |
| 2 | `kinds_search` | `Scripts/layouts/kinds-search.txt`: `jl_search` (its embedded Browser, browser), a classic panel (follow) and a `jl_style=list` one (styled) | `jl.browsing.enabled` 1, `search_display_style` 1, the playlist active at launch the Browser (`browser_owner`) |

The search launch's Browser is the playlist the host goes back to at launch (D46): base's `core.activePlaylistIndex`, its
GUID from that line of base's index.txt, seeded with `prepare-run --active` at the same index so nothing switches. The 10k
fixture seeded with `--active` isn't active by the first draw (a2akinds1: the host had gone back to base's playlist, so K11
drew another playlist and K9's way back went to the fixture). The main launch's steps make each playlist active
themselves.

A label, `--component`, `--dry-run` and `--no-daily-ok`, nothing else. About 4 min, not measured yet. The plans:

```json
{"kind": "kinds", "variant": "main", "f10k": {"name": "probe 10k"}}
{"kind": "kinds", "variant": "search", "f10k": {"name": "probe 10k"}, "browser_owner": "<base's active playlist's GUID>"}
```

The trial starts from the first draw. Each step acts, then settles: at least 300 ms, then no draw for 300 ms with no
detection, edit work or art out, else 60 s (`settle=timeout`). While it runs the probe counts the derive spans (`apply_b`,
`applies`), on main those inside an open (`open_applies`) and those inside a detection job's landing (`job_land`,
`land_applies`: a large list's continuation derives there again after its open, as on any open), the opens begun on main
(`opens`: the session's open is the `rebuild` scope) and the SettingsChanged, ColumnsChanged and RedrawNeeded posts, all
and those made inside an open, and records the follow panel's draws: its style and the playlist it shows. Main's steps, on scratch playlists A, B and C of 2000 of the fixture's tracks each, made and visited once
(`setup`, `visit_b`, `visit_c`, `visit_a`) and removed at the end (`cleanup`):

| Step | Does | Expected |
|---|---|---|
| k1 | the follow panel on A, scrolled to track 1000 | List, Main; no style key and no owner key read since launch |
| k2 | A marked `linked:traktor` | Rows through the settings path (no adopt); the first track at or below the clip's top before it at the same place in the window after (D177, 1 pt) |
| k3 | the mark taken out | List, the same anchor check, the top as k1 left it |
| k4_mark, k4_ab, k4_bc, k4_cb, k4_ba, k4_ac | B marked; then A to B, B to C, C to B, B to A, and A to C (the same style, for timing) | every draw of the follow panel after the switch in the target's style (`wrong_target=0`: the target in another; `wrong_old=0`: the outgoing in the target's), one open with one derive in it, every other derive a landing's, one adopt applied (none for k4_ac); `first_draw_ms` is reported |
| k6_to_b, k6_preview, k6_revert | on B, the Display Style menu's preview of List (`probeStylePreviewBegin`, `Choice:0`), then closed with no choice | List in the preview, Rows after, nothing written (C1) |
| k5_grid, k5_same_preview, k5_same, k5_restore | A2b (A.5): the overlay on, the menu's Medium Tiles chosen on B (`probeStylePreviewChoice:7`, `End:7`); "Same as Playlists" highlighted (`Choice:9`), then chosen (`End:9`); the keys out of the overlay and the overlay off, SettingsChanged. The probe ends the trial (`k5_not_in_overlay`, `k5_overlay_value`) if the overlay doesn't hold `linked_display_style` 2, then -1 | Grid with `keys_written` exactly `linked_display_style:1,grid_tile_size:1` among the style keys, no `display_style`, the bound panel in List; List (Main's) in the preview with no style key written; List with pin `none` and `linked_display_style:1` alone; Rows by the run-wide pin |
| k7_to_c, k7, k7_undo | on C, in one turn a track added to C and C marked; then both taken out | no adopt, one style change among the draws, no post inside an open (I1) |
| k8_to_a, k8_done_show, k8_done_switch, k8_done_again, k8_done_end, k8_done_restore, k8_skip_show, k8_skip_switch, k8_skip_end | the welcome sheet's look (Grid) on both panels as WelcomeCoordinator's previewChanged gives it (`welcomePreviewShow:`), the follow panel switched to B, the sheet's next change (large tiles); Done: `display_style` 2 written to the overlay, SettingsChanged and each panel's keep in one turn, then put back; Skip: each panel's revert | B in Rows from the switch on with its welcome session ended there and none begun by the next change (I2); the bound panel keeping Grid for Done and back to List for Skip |

The search launch's: `k11` (each view's first draw, from process start: `# kinds_first_draw`: follow and styled on the
Browser, the embedded Browser on none), `k9_away` (a scratch playlist D of 200 tracks active: the follow panel Main, List,
an adopt applied), `k9_back` (the Browser active again: Search, Rows, an adopt applied); at both, every draw after the
switch in the target's style and an open with one derive in it in each of the two panels that follow the active playlist,
every other derive a landing's; `k10_off` and `k10_on` (Browsing pinned off and on through `browsingChanged`: Main's
List, then Rows through case (a)); `k12_radio` (a source's radio put into the active Browser as a Show does, the Radio
kind's style pinned to Grid: Radio, Grid; `finder_open_behavior` is pinned to 0 until `k12_end`, as this Browser carries no role
tag and the Finder-open override would undo the Show and append its tracks, D217), `k12_undo`, `k12_redo` and `k12_end` (the host's undo, redo and undo, which reach the
panel as two switches and no item event, D303: Search in Rows, Radio in Grid, Search in Rows; the embedded Browser, which
shows no playlist here, isn't judged in these four), `cleanup`.

Lines:

```
# trial_begin       index= kind=kinds variant=main|search panels= follow=0|1 other=0|1 browser=0|1 f10k=<index>
# kinds_first_draw  panel=follow|bound|styled|browser playlist= kind=main|linked|search style=list|rows|grid pin=none|layout|kind ms=
# kinds_step        index= step= name= settle=ok|timeout waited_ms= playlist=A|B|C|D|browser|f10k|other|none kind= style= pin=
                    expect= other_style= expect_other= welcome= other_welcome= browser_style= draws= wrong_target= wrong_old=
                    transitions= first_draw_ms= applies= opens= open_applies= land_applies= adopts= adopts_applied= posts=
                    posts_in_open= applied= config_writes= keys_written= key_reads= style_reads= owner_reads= top_index=
                    top_offset= k1_top= k1_offset= anchor_index= anchor_y_before= anchor_y_after=
# kind_style        index= step= name= panel= playlist= kind= style= pin=
# trial_end         index= kind=kinds variant= status=ok|timeout|error elapsed_ms= steps= timeouts= left=
# kinds_idle        key_reads= style_reads= owner_reads= posts= linked_most= browsing_seen= search_resolved= linked_resolved= adopts= adopts_applied=
```

`style` is the follow panel's view's, `expect` and `expect_other` what the step wants of the follow panel and of the bound
(main) or styled (search) one, "-" for none. `welcome` is 1 while a panel's welcome session is under way. `adopts` counts
the opens whose incoming playlist pinned another style; `adopts_applied` those that changed the settings. `transitions`
counts the follow panel's style changes from one draw to the next. The read counts are the reader's since launch.
`config_writes` counts the component's writes in the step, and `keys_written` names them as `# welcome_writes` does, a
suite key by its full name, each with a count (`anchors:4`), "-" for none. A switch saves the outgoing playlist's scroll
anchor in each panel that switched, and a detection's landing saves the incoming one's again (`storeFullLayout`): a2akinds1's
`config_writes=4` at `k9_away` and `k9_back` were those, two panels times two.

`# kinds_idle` is written at every launch's quit, after `# search_idle` (A.8, M7). A launch with no kinds trial whose line
says no mark was read (`linked_most=0`), Browsing was never on and no search view resolved is flagged in the label's report
if `style_reads` or `owner_reads` isn't 0: classic reads the marks key at start and at each switch, nothing more.

`probe_report.py --kinds-verdict <main folder> <search folder>` prints pass, or fail and which checks, and exits 2 on a
fail; the label's report has a "Kinds" section with each check's evidence. The checks: the trial ran every step and left
no scratch playlist; every step settled with each panel in its expected style; no post inside an open; no step wrote
`display_style`, `row_size`, `tile_size`, a kind style key or a suite key (`jl.`), but for K5's own writes to the overlay;
then K1, K2/K3 through the settings path, D177, K3's round trip, K4, K6, K5 (the style keys each choice wrote, exactly),
K7 and K8 (main), K11, K9, K10 and the quit's count of Browsing
and owner reads (search). `Tests/probe_report_check.py` holds the verdict on two synthetic fixtures (`kindsok`), each check
broken in turn, the command line, the report's section and the `# kinds_idle` flag.

**Runs:** a2akinds1 (2026-12-18): main passed; search failed K11, the settled styles and K9, a setup error (the Browser
was the 10k fixture, not active at launch, D46) and a count that took the landings' derives for the open's. Fixed in the
driver and the probe; not run again yet. Before it runs: a probe build (`./Scripts/build_probe.sh`). A2b added K5
(2026-12-18); not run yet.

## File Info trial (B1)

B1 of `docs/design/2026-12-18-display-profiles-and-file-info.md` (B.2-B.5): the `jl_fileinfo` element, SimPlaylist's File
Info panel, follows the selection. It shows the active playlist's focus track when that is selected, else the first
selected, else the playing track, else nothing; it reads cached info only, leaves the selection as it is, and runs one pass
per main-queue turn for whatever events came before it, a pass on the track it already shows changing only the caption.
A display hook's metadb change (`fromhook`) brings no pass.

`measure_open_path.sh --fileinfo --label <name>` runs one launch on a fresh run copy owned by the label, with a quit-check:
row `fileinfo`, `Scripts/layouts/fileinfo-pair.txt` (a panel that follows the active playlist beside `jl_fileinfo`),
Browsing off as every run. The 10k fixture is seeded with `--active`, but isn't active by the first draw (D46): the trial's
`setup` makes it active, and the end makes the playlist active at the start active again. A label, `--component`,
`--dry-run` and `--no-daily-ok`, nothing else. About 2 min, not measured yet. The plan:

```json
{"kind": "fileinfo", "f10k": {"name": "probe 10k"}}
```

From the first draw the trial finds the element (a visible view whose next responder is a `JLFileInfoController`), saves
the fixture's selection and focus, and runs its steps. Each sets the selection and the focus through the host as a click
would, then waits at least 600 ms (1.5 s for `refresh`), until the panel has no pass queued and its event and pass counts
stood still for 400 ms, else 10 s (`settle=timeout`):

| Step | Does | Expected |
|---|---|---|
| setup | the fixture made active, its selection as saved | the track the saved selection and focus pick |
| none | nothing selected | none (the sandbox plays nothing; with a playing track, the playing one) |
| one | track 5 selected, focus on it | track 5, "Selected", one render |
| three_focus_in | tracks 10-12, focus on 11 | track 11, "Selected: 2 of 3" |
| three_focus_out | the same, focus on 20 | track 10, the first selected, "Selected: 1 of 3" |
| same_track | tracks 10-13, focus still on 20 | track 10 again: the caption alone, no render |
| all | all 10,000, focus on 100 | track 100, "Selected: 101 of 10,000", exactly one render |
| refresh | `metadb_io::dispatch_refresh` on the focus track | no event, no render (`fromhook`, as the fields trial measured) |
| one_again | track 5 alone again | track 5, one render |

Then the fixture's selection goes back, and its focus when it had one at the start: a fixture with no focus then keeps
`one_again`'s, which the host saves at quit (the census would show `markers:fixture`). Nothing else is written: no tag, no
file, and the panel writes no key. The trial records the component's writes over the whole trial in `trial_end`
(`config_writes`, `keys_written`), not judged.

Lines:

```
# trial_begin    index= kind=fileinfo element=0|1 f10k=<index> items= watches= watches_made= attached= showing= renders= playing=
# fileinfo_step  index= step= name= settle=ok|timeout waited_ms= source=selection|playing|none want_source= shown_index=
                 want_index= count= want_count= same_track=0|1 meta= meta_fields= want_meta= info= info_fields= want_info= loc=
                 loaded= want_loaded= path_ok= want_path_ok= caption= want_caption= events= passes= renders= queued= dirty=
                 showing= attached= sel_kept=0|1 selected= focus=
# trial_end      index= kind=fileinfo status=ok|timeout|error elapsed_ms= steps= timeouts= restored=0|1 config_writes=
                 keys_written= guard_stops=
```

The panel's side is its `probeState`: `source`, `shown_index` and `count` (the selection's size at its last pass), the rows
of each section (`meta`, `info`, `loc`), the raw counts of the facts it read (`meta_fields`, `info_fields`), `loaded`,
`path_ok` (Show in Finder on), the caption (spaces as `_`, no digit grouping) and its counters' change in the step: `events`
(each event that asked for a pass: a focus move with one track selected or a new track with a selection doesn't), `passes` (passes run while showing) and `renders` (passes that rebuilt the
text). The `want_*` side is the probe's own: the fixture's selection mask and focus read back from the host after the step,
the track they pick (by handle, as the core's selection carries handles: a track the fixture holds twice is at its first place), that track's `get_info_ref` counts (`want_meta`, `want_info`, -1 with no info), and `want_path_ok` 1 for
a `file://` or `mac-volume://` path. `same_track` compares the panel's shown handle with that track's (both none counts).
`sel_kept` says the fixture's selection and focus are as the step set them. `watches` is the live File Info watches: one
panel, one.

`probe_report.py --fileinfo-verdict <folder>` prints pass, or fail and which checks, and exits 2 on a fail; the label's report
has a "File Info" section with each check's evidence. The checks: the element was found with one watch attached, every
step ran, the fixture was put back and the guard never stopped playback; every step settled, showing, with the source,
count, caption, place and track the playlist gives; each shown track's tags (facts and rows), info fields (facts, rows at
least as many), Show in Finder and location rows (3 or more for a file) as the metadb holds them; the selection and focus as
set at every step; at most one render a step, none at `same_track` and `refresh`, exactly one at `all`, and no event at
`refresh`. `Tests/probe_report_check.py` holds the verdict on a synthetic fixture (`fileinfook`), each check broken in turn,
the probe's step table against the report's, the command line and the report's section.

Not covered by the trial: the playing fallback (the sandbox plays nothing: `Tests/FileInfoModelTests.cpp` holds it), a
metadb change that isn't a display hook's (it needs a tag write), and a hidden panel's refresh at its next show (needs JL
Shell's tab, B.6).

**Runs:** none yet (2026-12-18). Before it runs: a probe build (`./Scripts/build_probe.sh`).

## Tag editing

S47: in-place tag editing in List and Rows (`docs/TAG_EDITING.md`). The trial proves on generated files that an edit writes
what was asked and nothing else, and checks the assumptions in that document's "To prove in the sandbox". It is the only
trial that writes to media files. Three locks keep it off any other:

- The files are generated. `Scripts/fixtures/make_tag_fixture.py` makes the fixture once, in `<root>/fixtures/tag-edit/`, and for
  each launch copies in that launch's own out folder, `out/<launch>/tags/`.
- No volume can be reached: the run copy has no volume bookmarks, and `check_volume_cut` ends the run if it does.
- `TagWriter` in a probe build refuses every file outside the folder given to `setProbeTagFolder`, links resolved. The trial
  gives it a folder only once that is, links resolved, inside the folder of the launch's own plan.

`measure_open_path.sh --tag-edit --label <name>` runs one launch, row `tag_edit`, on a fresh run copy owned by the label, with
the fields trial's provider registered (`--fields`) and a quit-check. A label, `--component`, `--dry-run` and `--no-daily-ok`,
nothing else. About 4 min, not measured yet.

The fixture: `full.flac` and `full.mp3` (ID3v2.4) with TITLE, two ARTIST and two GENRE values, ALBUM, DATE, TRACKNUMBER 3,
TOTALTRACKS, COMMENT, a custom field, BPM, the key (INITIALKEY in the FLAC, TKEY in the MP3), LYRICS of 100,000 characters
and a picture; `keys.mp3`, which has the key a second time as a custom INITIALKEY; `bare.flac` and `bare.mp3`
with only ALBUM ARTIST and ALBUM; `readonly.flac`; `sheet.cue` on a WAV. `bare.flac` has no padding, so a write has to move
its audio.

Each case is one edit on a copy of its own, so each file is held to one change. The cases are a table in the generator, which
prints them as the launch's trial; the probe and the verdict read them from the plan. Each of these runs in List and in Rows:

| No. | Case | What happens | Expected |
|---|---|---|---|
| 1 | title | a new title, Return | written |
| 2 | artist, artist_mp3 | two values, the second changed | both values written |
| 3 | album_removed | the field emptied | the tag is gone |
| 4 | unchanged | Return with nothing typed | the file untouched, its time too |
| 5 | escape | typed, then Esc | untouched |
| 6 | track | the row shows 03 | starts from 3; 4 written |
| 7 | track_total | 4/12 | refused, the field stays; untouched |
| 8 | bare_title, bare_artist | no such tag; the row shows a fallback; Return | an empty field with the fallback in grey; untouched |
| 9 | bpm, key, each also `_mp3`, `_new`, `_new_mp3` | changed, and added | written |
| 10 | date, date_mp3 | changed | written |
| 11 | readonly, cue | a mode 0444 file, a cue sheet's track | no field opens |
| 12 | changed | the probe changes the title in the file before Return | a message, the file as the probe left it, the row up to date |
| 13 | removed | the track leaves the playlist with the field open | closed, untouched |
| 14 | moved | a track put in above right after Return | the right file written |
| 16 | leave | the focus goes to the list | written |
| 17 | switch | the trial's second playlist made active with text typed, then back | closed, untouched |
| 18 | provider | a column with another component's field, empty for this track | no field opens |
| 19 | custom, custom_new | a tag of any name that is stored, and a usual one (MOOD) that isn't | written |
| 19 | custom_unknown | a tag of any other name that isn't stored | doesn't open |
| 20 | already | the file gets the wanted title from the probe before Return | no write, no message, the row up to date |
| 22 | key_both_mp3 | the key changed in a file that has the same one under both names | both written |
| 23 | genre | two values, the second changed (S48) | both values written |

And once each, asked of `writeTag` itself, the only way to see its result:

| No. | Case | Expected |
|---|---|---|
| 15 | no_folder, outside, link | refused: no folder given; a file beside the folder; that file through a link in the folder |
| 21 | write, same, stale | step write with code 0; already; changed, with a message |

From its first step to the quit the trial shows only its own two playlists, of generated files: a cloned one would have its
tracks' covers looked for on their volume. Both stay in the run copy, the first one active, so the launch's census says
`changed` for two playlists added. What the launch shows before the trial starts, up to the first draw, is the host's choice.
The custom columns are pinned in the layout and in the catalogue (`custom_columns`): a layout's custom column that isn't in
the catalogue is one the user deleted, and is dropped.

In a styled case the row is made the only one selected through the host, then a press and a release go to the view's own
`-mouseDown:` and `-mouseUp:` on the column's text, and `-firePendingLinkAt:` ends the double-click wait. Text goes into the
field's editor by `-insertText:replacementRange:`; Return and Esc are its `-doCommandBySelector:`. The rest is the product.

Lines:

```
# trial_begin    index= kind=tag_edit cases= folder=ok|refused
# tag_fixture    index= files= status=ok|missing|aborted|timeout|no_playlist
# tag_edit       index= case= n= file= field= style=list|rows|- why=-|<what stopped it> row= hit=0|1 waited=0|1
                 opened=0|1 start= placeholder= shown= kept=0|1|- closed=0|1 before= after= shown_after= settled=0|1
                 step=-|none|write|already|changed code= refused=0|1|- popup= popup_title= popup_text= console= ms=
# trial_end      index= kind=tag_edit status=ok|error active=scratch|other cases= elapsed_ms= guard_stops=
```

Text is in quotes and percent-encoded: the fixture's own words, never a path. `before` and `after` are the metadb's values,
`shown` and `shown_after` the row's text. `step`, `code` and `refused` are `-` in a styled case: the product's save asks
for no result, and the trial changes no product code to get one. There the file, the metadb, the row, any message and the
console say what happened.

`probe_report.py --tag-edit-verdict <folder>` prints pass, or fail and which checks, and exits 2 on a fail; the label's report
has a "Tag editing" section with every case. It has its own list of the cases and of which may write, so one lost from the
plan, or turned round, fails. Then it reads the files, with its own FLAC and ID3v2 readers, against the fixture:

- a file written has the wanted values, and every other field with all its values, every other block or frame, and the audio
  as before. Padding, the order of fields, the FLAC vendor string, and the version and encoding of an ID3v2 tag may differ. So
  may the spelling of a few names (ALBUMARTIST for ALBUM ARTIST). A tag after an MP3's audio counts as changed audio;
- a file not written has the same bytes, size, time and mode; one the probe changed has that change alone;
- nothing else is in the folders, and the fixture is unchanged. `tags-before.json` has the state before the launch.

`Tests/probe_report_check.py` holds the verdict on a launch `Tests/fake_tag_edit.py` makes, with faults put in one at a time;
the self-test's fake app uses the same file.

Not covered: a real mouse and keyboard, the real double-click interval, an input method; the view hidden or its window
closed with a save waiting; a file on a network volume, one in use by playback, and other formats; a file with several tracks
inside other than a cue sheet; and a quit with a write running.

**Runs:** s47tag (2026-12-22, 4b02e18e), all 68 cases in 132 s, stopped by `check_volume_cut`: at `rows_switch` the trial went
back to a cloned playlist, and its cover was looked for on the music volume. No tag but the asked one changed and nothing was
written that shouldn't be, except `list_key_mp3`, which added the key under a second name. Rows' missing BPM and Key couldn't
be clicked. The custom and provider cases never showed their column, as the trial didn't pin the catalogue. The key, Rows'
blank slots and the trial have changed since, and the genre case is new (70 cases), with no run yet.

## Notes

Note rows (`docs/NOTES.md`) on what only the host can show: its edits, undo and redo, the recycler, a lock, and the save at quit.

`measure_open_path.sh --notes --label <name>` runs two launches on one fresh run copy owned by the label, row `notes`, the
default layout, Browsing off, each with a quit-check. A label, `--component`, `--dry-run` and `--no-daily-ok`, nothing else. About
4 min, not measured yet. The trial edits only playlists it makes, of the 10k fixture's tracks. It adds a note as the
dialog's OK does, without the dialog, which is modal. Where a note has to be is worked out from the list as it was made.

| Steps | What is checked |
|---|---|
| open, add, rows, grid, list | notes above the first and a middle track and at the end: a row each, its text, its track below it, in List and Rows; none in Grid; Add Note not in Grid's menu; nothing selected |
| shown_*, hidden_*, repeat_* | the track below a note removed, the last track removed, a sort, tracks added, a drag; after each its undo, redo and undo again: the list and each note's place. On the playlist on screen (a real drop) and on one no panel shows (a host reorder). On one track six times over, both ways, without the sort and the drag |
| click_note, right_click_note, double_click | the selection stays, the note's own menu is asked for, a double-click on the row after a note activates that track. The menu is kept instead of opened, and the host's default action is recorded instead of made, so nothing plays |
| delete, delete_undo | five tracks selected across a note: exactly those go, the note stays between their neighbors |
| recycle, restore | a deleted playlist back from the recycler, with its notes |
| lock | a note added under a lock on the tracks. `save=` says whether the host took it; either passes if the property agrees |
| no_property, cleanup | no notes property on a playlist that went through the same edits without a note, nor on any other after the trial |
| quit | a note written and a track above it removed in the trial's last turn, before the places are saved |
| found, found_shown, found_cleanup | the second launch: that note and those places, before the playlist is shown and on screen |

Not covered: the pixels of a note (`Tests/SimPlaylistViewNotesTests.mm` has them), the dialog, and times on a large playlist. On a repeated track a reorder
leaves the same list, so its undo can't be told from it. The kept playlist is new in launch 1 and gone in launch 2, so both
censuses say `changed`. `# census_pl` has `notes=1` for a playlist with the property.

`probe_report.py --notes-verdict <launch 1's folder> <launch 2's folder>` prints pass, or fail and which steps with their values,
and exits 2 on a fail; the label's report lists every step under "Notes".

## Tag links

S48: the links of a year, a genre and a BPM (`docs/design/2026-11-17-unified-search.md`), typed `genre:` and `bpm:`, and Local's
table of these values (`Core/TrackFacets.h`) on the whole cloned library.

`measure_open_path.sh --tag-links --label <name>` runs one launch, row `tag_links`, on a fresh run copy owned by the label:
`search-plain.txt` (the search element above a plain panel), Browsing on, the own engine, no volume bookmarks, a quit-check. A
label, `--component`, `--dry-run` and `--no-daily-ok`, nothing else. About 3 min, not measured yet.

`Scripts/fixtures/make_link_fixture.py` generates seven files in the launch's `tags/`, and the same again in `tags-original/`
for the verdict. "Tag editing"'s three locks hold here too. The trial's own playlist, of these files, is active from its first
step to the quit. What it shows in the Browser is these files alone: their values are ones no library has (a year in the 1000s,
702 BPM, genres named after the probe), and the trial checks that against its reference before each Show. The library's own
values are only searched for. It stays in the run copy, so the launch's census says `changed`.

In order:

1. `bpm:128` typed into the field at 100 ms a key, three times: with nothing of Local made since the launch, with its index and no
   table, and with both. A key ends the search before it, so with no table each key starts the table again; `waits` has each
   key's time to its first results. Reported, not judged, but for the results being the same.
2. The reference: every track Local has, read again by title formatting. Then the memory a table and its map of tracks take,
   measured on ones the trial makes: other threads' allocations are in it. Reported.
3. The library's most frequent year, genre and BPM as links, and typed BPM texts, on the own engine, then on the core one.
   Each set of tracks against the reference's, and the two engines' against each other.
4. Between the two, a rebuild of Local with nothing changed, then a `bpm:` range at once: no further pass over the table, its
   first page within the plan's 30 ms.
5. The cases, on the own engine:

| Case | What happens | Expected |
|---|---|---|
| hover, hover_mp3 | the mouse over each of two genres in one cell | the text is the values with ", " between; each genre its own link, the hand, its own characters underlined |
| year, genre_second, bpm | the link clicked | one Show once the double-click wait is over: every file with that value, the row's track focused, the origin and its label |
| held | the year's link again | nothing written |
| results, back | a link clicked with a text's results up; Backspace in the Browser | the Show; the results again |
| menu | the track's menu | Go to Album, Go to Artist, Go to with the year, the BPM and each genre; the genre's item shows its tracks |
| no_values | a date with no year, a BPM that is no number, no genre | drawn, no links, no Go to |
| typed_bpm, typed_range, typed_genre | typed into the field | the count of the link's tracks; a range's; a part of a genre's |
| edited_genre, edited_bpm | Option-click, a new value, Return; a search for it cancelled at once, then another | found under the new value and not under the old, by a click too |

The same genre in other letter case and with two spaces, 701.97 BPM and dates as `1013-02-03` and `10130203` are among the files.

Lines: `# tag_links_files`, `_typing`, `_ref`, `_memory`, `_set`, `_rebuilt` and `_case`, their fields at the trial in
`OpenPathProbe.mm`. Counts, times and flags only: no value of the library.

`probe_report.py --tag-links-verdict <folder>` prints pass, or fail and which checks, and exits 2 on a fail; the label's report
has a "Tag links" section with the numbers. It reads the files as well: the two edited ones have the wanted values and all else
as before, the others are untouched. `Tests/fake_tag_links.py` makes the launch its cases and the self-test use.

Not covered: a real mouse and keyboard, the real double-click interval; Rows and Grid, as the trial draws List; a tag edited by
another program.

**Runs:** none yet (2026-12-23).

## Census

Whether a launch left the profile as it found it (W1, `code-reviews/2026-11-05-v2/p7-design.md`, D230 and §3.12). Phase 7's
Browsing is off for every install, and off it creates nothing and writes nothing: no playlist, no playlist property, no lock,
no `jl.browsing.*` key. The census is what shows it, from W1 on, on every kind of launch. From Z1 (census version 4,
p8-design P8-12) it also reads SimPlaylist's own config keys, so a launch shows exactly which of them it wrote: the classic
rule for 2.0 is that nothing beyond what a control run shows SimPlaylist writing by itself changes until the user opts in.

**Out of process**, `probe_sandbox.sh census <name> before|after`, with the run copy's process down: `before` once
`prepare-run` is done and before `launch`, `after` once the process has ended. It refuses with the run copy's lock held, with
the launch's pid still alive, `after` with no `before`, `before` once there's a launch, a census taken already, and a run
copy or base outside the probe root. It reads only: index.txt, each `playlist-<guid>-props.sqlite` and `config.sqlite`, and
base's index.txt and `config.sqlite` (W2d, below), the databases
through SQLite's read-only URI (`file:...?mode=ro`, the census's only way into SQLite), which writes no journal and makes
no file. A file that's a link, or has a journal beside it, isn't opened and reads `error` or `journal`. Names are read only to
tell the fixtures (`FIXTURE_NAMES`) from the rest; none is written. Into `census-<when>.txt` in the launch's folder:

```
census  version=5 when=before|after
index   guids= set=<sha256 of the sorted GUIDs> order=<sha256 in index order> bad_lines= duplicates=
pl      i= gh=<FNV-1a 64 of the GUID> fixture=0|1 dump= props= keys= nkeys= markers= rest= size= mtime= content=
orphans count= set=<sha256>
config  jl_browsing=<total> configInts= configStrings= configBlobs= configReals= config=
spl     key=<fixed name> table=<tables>|- vh=<sha256>|none                       (one per SPL_CENSUS_KEYS name)
spl     family=anchors|v1anchors|v1cache|other count= set=<sha256> values=<sha256>
jl      key=mode|owner.browser|owner.nowplaying|owner.copies table=<tables>|- vh=<sha256>|none
jl      family=other count= set=<sha256> values=<sha256>
active  index=<n>|- gh=<FNV-1a 64>|- from=base|base_unread|no_row|bad_index|out_of_range|not_listed base=<n>|- config=<n>|-
layout  vh=<sha256>|none|error bytes=<n>|-
shell_trial folder=none|present|error entries=<n>|-
shell_trial file=saved|state|edited vh=<sha256>|none|error bytes=<n>|-
```

- **`layout` and `shell_trial`** (P9-9, census version 5): the run copy's `UI-Layout.txt`, and the shell trial's folder
  `simplaylist_shell/` with its three files (`UI-Layout.saved.txt`, `state.txt`, `UI-Layout.shell-edited.txt`), each by the
  sha256 of its bytes and its size, never its text: `none` with no file, `error` for a link, not a plain file, or unreadable. The
  folder is `present` with how many entries it has (a temp file left over counts), or `error` for a link or not a folder, which
  makes its files `error` too. The report's deltas are `layout` (added, removed or changed) and `shell_trial` (the folder made or
  gone, its entries, a file added, removed or changed). No control file may allow either: in a launch with a shell_trial trial
  they are the trial's own files, named as such and judged by its verdict ("Shell trial"); in any other launch they read
  changed, which is how the census shows no new file on a normal launch. Version 4 still reads, with nothing to compare there;
  a launch whose census before and after differ in version is incomplete. The line `census` prints adds `layout <12 hex>,
  shell trial folder <none|present|error>`.

- **`spl` and `jl`** (Z1, census version 4): from the same read of `config.sqlite` as the `config` line, every row in the
  five config tables whose name starts `foo_simplaylist_mac.` or `jl.browsing.`, without that prefix. A **fixed name** has a
  line of its own: `probe_sandbox.sh`'s `SPL_CENSUS_KEYS` for SimPlaylist (every key `src/Core/ConfigHelper.h` names,
  `probe_report_check.py` holds the two to one set, then `schema`, `welcome_seen` (which `ConfigHelper.h` names from Z5, kept
  after `schema` so the lines keep their order) and the two retired keys 1.6.x left,
  `subgroup_height` and `active_preset_index`, then `preset_album_artist_added`, P11-2's flag, then `album_colors`, P13 S1's
  option), and the four suite keys of `shared/JLPlayRouterCore.h` for jl. `table` is the
  tables it's in, `vh` the sha256 of its rows, each its table and value (Python's `repr`) and sorted, `none` with no row. A
  **family** is the rest, by counts and hashes only, never a name, as its names hold playlist GUIDs and names: `anchors`
  (`scroll_anchor.g.<GUID>`), `v1anchors` (`scroll_anchor.<sanitized name>`, 1.6.x's), `v1cache` (`group_cache.<sanitized
  name>`, 1.6.x's) and `other` (a SimPlaylist key nothing names), and jl's `other` (a `jl.browsing.` key not on its list).
  `count` is its names, `set` the sha256 of the sorted names, `values` the sha256 of its sorted rows, each name, table and
  value. With a `config.sqlite` that can't be read (the `config` line says `error` or `journal`) there are none. The line
  `census` prints adds `SimPlaylist keys <n>`: the fixed names there plus every family's count.

- **`active`** (W2d, census version 3): the playlist active at launch, whose focus marker and playlist file the host saves
  at quit in every K1 control. It's base's: the host goes back at launch to the playlist it remembers, by identity (D46,
  "Cold rows"), and in every K1 control that was the one at the index base's config.sqlite holds, whatever the run copy's
  config.sqlite held by then. Never `prepare-run --active`'s seed (listops seeds the 10k fixture, and the host still wrote
  base's), nor what the host saved there at a launch before on the same copy (styles' second and third launches run on
  the copy its first visiting launch left, and the host still wrote base's). So `base` is base's `core.activePlaylistIndex`,
  `index` the position in the run copy's index.txt of the GUID on that line of base's, `gh` its hash, and `config` the run
  copy's own `core.activePlaylistIndex`, for the record (a seed, or what the host saved). `gh=-` when it can't be sure,
  and `from` says why: base's config.sqlite or index.txt unread (missing, a link, a journal beside it), no
  `core.activePlaylistIndex` row in base's, a line that isn't a GUID and a name or a GUID twice in either index.txt
  (positions not sure), base's index past base's list, or base's playlist not in the run copy's index.txt. prepare-run
  notes nothing for it. Base stays frozen (`base` replaces it only with `--replace`), so every copy reset from it has the
  same playlist active at launch. The report reads only the census before's.

- **`content`** (K11, from W2, census version 2): the sha256 of the playlist's file itself, `playlist-<guid>.fplite`, the
  tracks in it, read as bytes; `none` with no file, `error` for one that's a link or can't be read. The report holds it for
  each playlist the launch's plan doesn't name: not a user playlist whose GUID is anywhere in the plan (a `"guid"` field), and
  not the fixtures when the plan names one (a `"name"` of `probe 10k` or `probe 50k`), as a trial edits and puts back what it
  names. W1's census is version 1, W2's version 2 (no `active`) and W2d's version 3 (no `spl` or `jl`), which the report
  reads as incomplete; Z1's version 4 (no `layout` or `shell_trial`) still reads.

- **`pl`**, one per index.txt line. The props file in parts, each the sha256 of its rows sorted: `dump` all of it; `props`
  the `props` table (`key`, `data`), `keys` its keys, the property GUIDs, `nkeys` how many; `markers` the `markers` table,
  where the host keeps the focus; `rest` the schema (`sqlite_master` without `rootpage`, which a file written again with the
  same rows can change) and any other table. A playlist with no props file has `dump=none rest=none` and the hashes of empty
  tables for the rest. `size` and `mtime` (ns) say whether the file was written again with the same rows, which isn't a
  delta: the report counts it, which answers whether props files churn at quit.
- **`gh`** is FNV-1a, 64 bits, over the GUID as the host prints it, upper case with no braces (`pfc::print_guid`). The probe's
  `# census_pl` uses the same (`censusGuidHash` in `OpenPathProbeCore.h`), and the self-test and `OpenPathProbeCoreTests`
  hold both to one value.
- **`orphans`**: the `playlist-<guid>-props.sqlite` and `.fplite` files index.txt doesn't name, the recycler's for one.
- **`config`**: the rows whose name starts `jl.browsing.` in each of the five config tables, `-` for a table that isn't
  there.

**In process**, at the plan's end, before any quit (`endPlan`, and `quit_held`'s quit mid-trial, which times nothing between
its `quit_requested` and the gate), so a lock is read while its owner still keeps it: an owner lets go at `on_quit`. Not at the
in-flight trial's quit (`quitInQuery`): from its `quit_requested` to the gate is what that trial measures, with the query
still out, and the census's playlist walk, its lines and `listDomainValues` on main would sit in that gap. So an in-flight
launch that quits in its query has no in-process census, and its verdict says so (incomplete); the census after still holds
its files, and the other launches of the same build cover the locks and keys. Reads only: the playlist manager's lock queries,
from W12 its `playlist_have_property` for the play router's two properties (`role`, `origin`: `jl_router::kRoleProperty` and
`kOriginProperty`, shared/JLPlayRouter.h), and configStore's `listDomainValues`, the real store, never the config overlay,
so a pin (D183, D230) never shows here:

```
# census_pl   <t_ns>  i= gh= lock=0|1 mask=0x<filter mask> lockname_hash=<FNV-1a 64 of the lock's name>|- role=0|1 origin=0|1
# census_cfg  <t_ns>  jl_browsing=<listDomainValues("jl.browsing") count>|- spl_keys=<listDomainValues("foo_simplaylist_mac") count>|- playlists= us=
# census_error <t_ns> reason=playlists_threw|store_threw
```

`us` is what the census took on main. `spl_keys` (Z1) is how many keys SimPlaylist's own domain lists at the plan's end,
the domain without its trailing dot as `listConfigKeys` passes one; the report shows it beside the census before's and
after's counts and holds nothing to it, as the files give every key by name and value (whether the bare domain lists every
key is p8-design section 8's item 1, and the numbers side by side answer it).

**The verdict**, `probe_report.py`, launch by launch: the census after against the census before, and the plan's end against
the census before. One word and what:

- **untouched**: nothing differs, apart from host deltas `Scripts/census_host_deltas.txt` allows, which the text names.
- **changed**: something else differs. Each delta by its code first, as the host deltas file would name it: `added` and
  `removed` (playlists), `order`, `index` (index.txt's other lines), `keys:<class>` (a property GUID added or removed),
  `values:<class>` (property values, the same GUIDs), `markers:<class>`, `rest:<class>`, `content:<class>` (the playlist
  file, K11), `orphans`, `jl_browsing` (rows in
  config.sqlite), `jl_browsing_live` (keys in the store at the plan's end against the rows before), and
  `lock:<lockname_hash>:<mask>` (a lock at the plan's end, on a user playlist, a fixture, or one the census before hasn't
  got); from Z1 `spl:<name>` (a fixed name's key `added`, `removed` or `changed`), `spl:<family>` (its count, its names or
  its values, which the text says), `jl:<suffix>` (`jl:enabled`, `jl:owner.browser`, ...) and `jl:other`. `<class>` is `fixture` or `user`, and for `markers` and `content` also `active`: the playlist active at launch
  (W2d), fixture or user. Its other parts stay `fixture` or `user`. From W12, `router_marks` (K11): in a launch whose
  `# pin_settings` says `jl.browsing.enabled=0`, every run but the router trial's, any `router_lock` or `router_prop` mark,
  the play router installing a lock or writing a playlist property with Browsing off, whatever the files say. No control
  can allow it. A launch from before W12, whose pin line has no `jl.browsing.enabled`, isn't held to it.
- **incomplete**: nothing differs that could be read, and something couldn't: no census before or after, a census of another
  version, a props file or config.sqlite read as `error` or `journal`, a playlist file read as `error`, `# census_error`, the
  store unread, a census with no `spl` or `jl` lines or a line one census has and the other hasn't (Z1), a line in the host
  deltas file or the SimPlaylist allowances file that isn't one it may hold, or no in-process census at all: a probe build from before W1, or a launch
  with an in-flight trial, whose quit takes none (above), which the text names. And the playlist active at launch not
  known (`gh=-`, no `active` line, or a hash the census before hasn't got): then nothing is the `active` class, its markers
  and playlist file read as `user` or `fixture`, which no `active` line allows, and with nothing else the verdict is
  incomplete, never untouched.

`measure_open_path.sh` takes the census around every launch of every mode, writes the word into `measure.done` as `census=`,
puts it on the launch's line, and the whole verdict under it when it isn't untouched. It fails no launch. The report's
"Profile census" has a row per launch (playlists before and after, props files written again with the same content, locks
at the plan's end, with from W12 how many playlists carried the router's role tag and origin there when any did, the verdict) and flags every launch that isn't untouched. A label with no census, as every label from
before W1, has no such section. `probe_report.py --census-verdict <launch folder> [--host-deltas <file>]` prints one launch's.

**SimPlaylist's own writes** (Z1). `Scripts/census_spl_allow.txt`, in the host deltas file's form (below): what a control
run shows SimPlaylist writing in its own keys by itself, as the scroll anchors at quit. It may name only `spl:<name>` and
`spl:<family>`; a `jl:` line, or one of another form, keeps every verdict short of untouched, and the host deltas file can't
name an `spl:` code either. The verdict names what it let through as `(SimPlaylist's own writes allowed: ...)`, after the
host's. Beside the trial kinds and `panels_bound`, a line's first word may be `migrating`: a launch whose census before has no
`foo_simplaylist_mac.schema` key, SimPlaylist 2.0's first launch on that profile, which runs the one-time migrations (the
schema, the anchors by GUID, column ids and `columns.pre_ids`, and from P11-2 the preset "Album artist - album / cover"
added once: its flag, and the stored preset list when base has one), as the first launch on every fresh copy of base does
(base is a clone of a profile from before 2.0) and no later launch on the copy. Its `*` lines come from the second launch on a copy
(p8-design L3), its `migrating` lines from a first. `--spl-allow <file>` takes another file. It ships with one line, from
the design rather than a control (Z8): `* spl:v1cache`, the sweep's removal of 1.6.x's group cache rows, which comes in the
first launch on a copy that runs past the sweep's 30 s, if base has such rows, first or later, and never again on that
copy; `probe_report_check.py` and the self-test hold the file to letting it through. The controls fill the rest.

**Host deltas.** `Scripts/census_host_deltas.txt`, one per line, `<trial kind or *> <delta> [why]`: a launch whose plan has a
trial of that kind may differ that way, and the verdict says it did. Beside the trial kinds, the first word may be a scope
(`CENSUS_SCOPES` in `probe_report.py`): `panels_bound`, a panels trial with the bound steps (`bound_steps` 1), and no
other panels run. What a control may allow: `order`, `orphans`,
`values:fixture`, `values:user`, `markers:fixture`, `markers:user`, `markers:active`, `rest:fixture`, `rest:user`,
`content:fixture`, `content:user`, `content:active`, and `lock:<16 hex>:0x<mask>`. Never a playlist added or removed, a
property GUID, index.txt's other lines, or a jl.browsing row or
key: those are what SimPlaylist's own writes change, so no file can let them through. A line of another form keeps every
verdict short of untouched, and `probe_report_check.py` fails on one in the tracked file. What goes in comes from the
control run, by hand, with the reason. If the props dumps churn at quit, allowing `values:<class>` and
`markers:<class>` (and `rest:<class>` if the schema moves) is the fallback to the set of property GUIDs per playlist, which
stays held.

What it holds, from K1's controls (W2d): `* markers:active`, `* content:active` and `* orphans`; and from A2's gates (W6f):
`estimated markers:fixture` and `panels_bound markers:fixture`, as those trials click in a probe fixture, which moves its
focus, and the host saves the focus marker at quit (the bound steps' put_back sets a focus back only where the fixture had
one); and from P9-7's design, `sort markers:fixture`, which no sort launch has needed yet ("Header sort"). Nothing else:
`probe_report_check.py` holds it to those six, and holds `markers:user` a failure on A2's two trials. A
blanket `content:user` would hide the very write K11 is there to catch, a write to any other user playlist, so the host's
own write is allowed on the playlist active at launch alone.

**The control runs** (orchestrator; agents never launch), K1's two, across smoke, listops, panels with `shell-typed`,
`shell-chrome` and `shell-tabs`, and styles:

- **Out of process, on 7e6fc44's archive**, which writes nothing and has no in-process census: every verdict there is
  incomplete in process and says what changed in the files. It answers whether props files and playlist files are written
  again at quit and the host's own file deltas per trial kind. It can't answer what locks the host keeps or what keys the
  store holds at the plan's end: that build writes no `# census_pl` or `# census_cfg`.
- **In process, on W1's own archive**, whose probe writes both lines at the plan's end: the host's own locks
  (`lock:<hash>:<mask>`) and the store's jl.browsing keys while the process is up.

Each `changed` delta they show is the host's own, or the trial's (listops' scratch playlists, the edits trial's put back):
read which, and write the host's into the host deltas file with why. The outcome goes into `docs/DEVLOG.md`.

**What they showed** (2026-11-16, on 7e6fc44's archive across smoke, listops, the three panels layouts and styles, and on
7fc54db's across listops, panels and the bound runs): the same in every run kind. Out of process, the markers table and
the playlist file of one and the same user playlist, every time the one at the index base's config.sqlite holds, seeded
or not; and `orphans` 2 -> 0 at the first launch on a fresh copy. No other delta: no property value, schema or other
table on any playlist. In process (7fc54db): no lock and no jl.browsing key on any playlist. Those runs' census files,
read again by W2d's report with the `active` line the census writes for each of them, base's playlist (a copy, version
and line added by hand): the launches on W1's and W2's archives (listops, panels typed, bound-pair, bound-mixed,
`--edits --bound`) come out untouched under the three lines, 7e6fc44's (smoke, listops, the three panels layouts, and
styles' three launches, two of them on a copy the first had used) incomplete only for the in-process census that build
hasn't got. With the seed's playlist as `active` instead, listops and `--edits --bound` come out `changed` on
`markers:user` and `content:user`, which is why the census doesn't take the active playlist at `on_init`: there the host
still has the seed's (D46). And with the index config.sqlite held before the seed, which W2d's first version took on a
used copy, styles' second and third launches come out the same `changed`.

**Z1's controls** (orchestrator; agents never launch), on Z1's archive: the census of smoke, listops, panels (the three
layouts), styles, a matrix run and the bound runs. Each run's first launch on a fresh copy gives the `migrating` lines; the
launches after it on the same copy give the `*` lines: styles' second and third, and a matrix run's app launches after its
first visiting one (listops and panels launches are each the first on their copy, and take no `--reuse-run`). What each
shows goes into `census_spl_allow.txt` by hand, with why, and the outcome into `docs/DEVLOG.md`. Expected, unverified:
`spl:anchors` at quit on a later launch, if any; `spl:schema`, `spl:anchors`, `spl:columns`, `spl:custom_columns` and
`spl:columns.pre_ids` on a first.

**Not verified in the host:** whether a configStore write reaches config.sqlite before quit; where the host keeps the
playlist it goes back to (D46), so whether any launch could move it off base's: none of K1's did, on a fresh copy or a
used one (styles). The census of a launch that did would read the host's write as `markers:user` and `content:user`,
`changed`, never untouched.

## Edits on a large list

What an edit costs on main from the moment it's made to the next draw, and whether the whole list is read for it: the visible gain
S20 is for. `--edits` adds a trial to the app-cold launches of the fixture rows, after the last revisit, so it starts on the target at
its anchor.

```bash
M=./Scripts/measure_open_path.sh
$M --matrix hit --label s20-edits --rows 50k-deep --edits --dry-run
$M --matrix hit --label s20-edits --rows 10k-deep,50k-deep --edits
```

```json
{"kind": "edits", "label": "50k", "anchor": "deep", "visit": "edits", "expect": "any"}
```

- **What it edits, in the run copy only.** A copy of the last track's handle added after it, then removed; a copy of the middle
  track's added before it, above the view at a deep anchor, then removed. Only the copy the trial added is removed, at the index
  `playlist_insert_items` gave it, so the list ends as it started. Then `metadb_io::dispatch_refresh` on the track at the top of the view:
  the metadb's callback fires for it as for a tag edit, and no file is opened or written, which is the plan's rule for media (R11). Whether
  the host also fires `on_items_modified` for it isn't known, and the report's path says which it was.
- **The full replace (X1), for D11's target**, "the visible region is replaced and regrouped in under 50 ms; the whole list follows
  without movement". Step 6 puts the other fixture's tracks in place of the whole list, named by the plan's `replace_with` (the driver
  gives the 10k fixture's for the 50k and the other way round), and step 7 puts the list back as it was, its selection with it. Each is
  `playlist_clear` and then `playlist_add_items` in one block on main. The host has no one call that swaps a list for other tracks;
  its own swaps reach a panel this way, as a list emptied and filled in one turn: a Library Viewer Selection refill and every undo
  and redo (D35, D45), and `playlist_update_content` with a set that shares nothing. So the panel takes it in one flush, as one
  delta that was emptied, a `replaceAll`, which `planRefresh` can't build on (`Redetect`): it opens the list again where it lands,
  and an emptied list lands at its top. The count changes, as a browser's would, so that's a window at the top and then the whole
  list off main. Fair for D11: what a Browser or Now Playing replace does to a panel, the tags warm from the trial's own visits.
  The fixtures share tracks (`p2` and the start of `p4` are in both, at other places), but the 10k starts with `p2` and the 50k with `p1`, so the rows
  in view after the replace are the other list's top, not the deep anchor's rows from before; and as the list is emptied first,
  the shared tracks don't make it a smaller edit, where `playlist_update_content` with the other fixture would keep them. Not
  measured here: a replace that keeps the count, or a one-call reorder (reversed, shuffled, a sort), which keep the old layout up
  until validation has read the whole list (`showsFullLayout` in `PlaylistViewportSession::open`). The grouped-draw rule can't see
  those stale groups, as none is estimated, so such a step would read as grouped at once.
  After step 7 settles the probe sets the focus back, waits a hop for the focus's own handler, and scrolls the view back to where step 6
  found it (`isPutBackSettled`), then writes `# edits_put_back`: whether the list is the one from before, track for track, and the view
  back. An error or a target no longer active on the way, after step 6, puts the list back at once, untimed, and says so with
  `timed=0`. Nothing touches a media file.
- **Each step** marks `edit_b` (`a` the step, `b` the index, or for steps 6 and 7 the count it puts in, `c` the count) just before its call, and waits for `isEditStepSettled`: the
  flush that takes it, nothing it set off still out (a rebuild, a job, a lookup), a draw since that has stood for 300 ms, nothing in view
  waiting for art. Then `edit_e` (`b` 1 settled, 0 timed out at 60 s) and 500 ms before the next.
- **The report's `## Edits on a large list`**, a row per target and step: from the edit to the first draw after its flush, to the flush, the
  main thread's part (`delta`, and `find_hop` for the tag update), what its queries read, in how many samples the whole list was read (a
  `rebuild` or as many tracks as the list has: `FLAG`), and what the flush did, by `delta`'s path. Before S20 every row would flag.
- **A step's drift** (FX4): a tag update's span, read on main in answer to its lookup or off main, is a correction and marks
  `anchor_drift`. A step with one is flagged unless it's 0.00, with its correction, as a timing trial's is. The session works the
  number out in every build (`Counts`), so the tables check it.
- **Under it, On main by part** (E1), medians in ms, from the spans inside each step's `delta` and `find_hop`: Plan (`delta_plan`),
  List (`delta_handles`, and in how many samples its `a` says the list was patched from the one before rather than copied from the
  host, and flagged, how many were copies because the list held didn't match the playlist, `a` 2), Compile, Read and Print (an inline `span_sync`'s `span_compile`, its queries and `span_print`), Splice (the rest of that
  `span_sync`), Push (`apply`) and of it Model (`apply_cache`), Store (`delta_store`), Finish (`delta_finish`) and Rest, what the flush
  spent outside all of those. A label from before E1 has its plan, compile, print, store and finish in Rest.
- **The full replace's own table**, under those, a row per target for step 6 and for step 7: tracks before and after; from the edit to
  the first draw after its flush, to the first draw whose rows in view are grouped (the timing tables' rule: groups up to the top row
  and no estimated group in view), and to the whole list's `groups_complete`; the row it landed at; how far the top row moved after
  that grouped draw, in rows and in px at the same row, the most of the samples; the path (`delta_plan`'s kind, `delta`'s path, the
  window it put up or the old layout kept and checked, and what finished the whole list); and how many were grouped in under 50 ms.
  Step 6 is judged: over 50 ms, no grouped draw, a row in view that moved after it or no `groups_complete` is a `FLAG`. Step 7, from the
  other fixture's top, is shown and not judged. Both read the whole list by design, so the main table says `as it must` there and no
  flag. A line under it counts the put backs that left the list as it was and the view back, with a `FLAG` on any that didn't, and
  Flags lists them, as it does a missing note or one put back untimed. The driver stops at a put back that didn't leave the list as it
  was, as every later launch on that copy would see another list.
- **An old build.** A probe from before S20 has no edits trial: it writes `# trial_error ... unknown_kind=edits` and the driver stops
  with "a trial couldn't run". One from S20 to before X1 runs the first five steps and ignores `replace_with`, and the report flags each
  such trial: "the plan asked for a full replace, and the probe has no such step: a build from before X1".
- **The Finder-open policy's marks** (BT1). The full replace and its put back have a Finder open's shape, a clear and an add at the
  top, so the policy in `core/simplaylist/fb2k/FinderOpenPolicy.cpp` sees them, and with `finder_open_behavior` 1 or 2 in the run copy
  it acts on them a hop later. `finder_arm` at each clear of the active playlist that reaches the detector, `a` 1 if it
  armed; `finder_detect` at the add that uses the clear up, `a` 1 for a Finder open's replace; `finder_exit` at each way out of
  `applyFinderOpenOverride`, `a` the `FinderExit`, `b` the mode. Under the full replace's table, a row per target, step and what the
  marks say in words, such as "armed, detected, refused: no undo point (append)": the trial makes no undo point, so append refuses
  (D125), and the list stays the trial's. An exit that acted (`finder_acted`, or `finder_cleared` with send) changed the list under the
  trial, and is flagged by step. With the override off a clear reads "not armed". A label from before BT1 has a line that says it has
  no marks.
- **On a bound panel's playlist** (W2): `--edits --bound` runs the full replace and its put back on the 10k fixture while one
  panel bound to it shows it and the 50k fixture is active, then two more replaces, `edit_update_content` (8) and
  `edit_same_count` (9), each put back, shown in these tables and not judged: "Bound panels".
- **The Browser's Shows** (W18): `--browser` runs this trial's browser variant, each step a Show through the play router into
  the Browser a role:browser panel shows, `edit_b`'s `a` 10 to 14, in these tables under `browser`, 11 and 13 judged as X1:
  "Browser replace and the 200k Browser".
- **Not with `--flick` or `--return`**, which start from the anchor too: give each its own label. The driver waits 480 s longer for such a
  launch, seven steps and the put back at their 60 s timeout. A `prime` launch has none.

First run in the app at 4ec0ce1 (`d3-edits`, DEVLOG 2026-11-08): every step read 10-29 tracks, and the flush's part on main was
1.2-3.4 ms at 10k and 8.5-15 ms at 50k, which E1's split is for.

## Edits on the list on screen (S20)

A flush on the playlist on screen applies its deltas where they are (`RefreshPlan` in `PlaylistDelta.h`), so it marks no rebuild:

- `delta` is the whole of it on main. `a` is `DeltaPath`: 1 opened again (a `rebuild` span inside it), 2 nothing to do, 3 a
  window moved and its correction started again, 4 a span read inline, 5 a span off main with the shifted layout up, 6 a span that
  waits for the same flush's lookup of changed tracks, 7 flat rows. `b` is the tracks its span may read (`spanReadBound`), `c` the count.
- `delta_handles` is the list taken again for it. From E1 an edit's is made from the list before where it can (`TrackPatch`,
  `PlaylistHost::snapshotPatched`), with `a` 1: the kept handles moved over, only what the edits put in or changed read from the host.
  `a` 0 is a whole copy: no list held, one a job or a lookup still holds, or one taken while a note waited for its flush, which may
  already hold the edit. `a` 2 (FX4) is a whole copy because the list held wasn't the playlist's at a place the host checks before
  building on it (`patchCheckPlaces`: the kept tracks next to each edit and spread over the list, at most 96): an edit no flush
  brought. The edits report counts and flags those. A clean switch back takes from the host no list, but takes back the one it left with if nothing has marked
  the playlist since that was taken (`kParkedLists` of them are kept), so its first edit is patched too.
- `delta_plan` (E1) is `planRefresh`, `applyDelta` over what's up, with `a` its `RefreshPlan::Kind`. `delta_store` is an inline span's
  layout and position put in the store, `delta_finish` the edit's refresh after its layout (`PanelHooks::editFinished`: the view's caches
  by row, the host's selection, focus and playing row).
- `span_sync` is an inline span's read, with its `query_called` inside, and from E1 `span_compile` (its patterns) and `span_print` (the
  fingerprint of what it gives). `span_bg` and `span_hop` are one off main, as `val_bg` and `val_main` are a validation's. A window's
  correction started again has the `cont_*` spans, as on an open.
- `find_bg` and `find_hop`: where the metadb's changed tracks are in the list, off main, and its answer on main, with the flush it
  takes first and the span it reads inside. `find_bg`'s `a` is the tracks found, `b` the changed tracks, `c` the count. Before S20 that
  was a scan of the whole list on main in each panel's flush, with no mark. A lookup out holds settled back as a job does, and so do
  a note's tracks waiting for it: from FX3 a panel has at most one lookup out, and notes while it is join one set that goes when it's
  back, so a burst of flushes with notes has two `find_bg` in all where it had one or more a flush. `find_bg`'s `b` then counts every
  waiting note's tracks, each once.
- `knob_wait` (S23): an answer came back while the scroller's knob was held, and waits for the live scroll's end. `a` is 1 for a job's,
  2 for a lookup's. `cont_hop` and `find_hop` end as it comes; `val_main` and `span_hop` end in its routine, so for an answer that
  waited they hold the wait. No timing trial holds a knob, so no label has one; the knob trial does ("Knob held").
- `metadb_cb`, `cb_flush` and `job_land` (P9S-F): SimPlaylist's own `on_changed_sorted`, a flush of what the callbacks noted (one
  with something to take), and a job's answer on main from its hop's start, where `cont_hop`, `val_main` and `span_hop` begin off
  main as it's queued. The fields trial sums them ("Fields refresh"); the report's generic sums of spans on main leave them out.

## Adding or moving a timer

- Spans are `SPL_BEGIN(name)` and `SPL_END(name, a, b, c)`, and `SPL_SCOPE(name)` in a
  function with several returns. Instants are `SPL_MARK(name, a, b, c)`. New names go in
  the lists at the top of `OpenPathTimers.h`.
- No logic in macro arguments beyond reads: they run only in an armed probe build.
- Code that moves keeps its macros. A detection job's are in `GroupDetectionService.mm`, by the path it's on, and each path's completion ends its hop.
  Since S22 the open, its restore, the commits, the edits and the lookups time themselves in `PlaylistViewportSession.mm`
  (`rebuild`, `out_save`, `anchor_load`, `cache*`, `val_handles`, `sync*`, `cont_*`, `open_restore`, `restore_deferred`,
  `reload`, `delta*`, `span_sync`, the hops' ends and `groups_complete`), with the same names and the same work inside
  each. What the controller does on the session's behalf keeps its own there: `sel_sync` and `playing` in an open's
  landing, `apply` in a push, `dur_walk` in the durations. The art plan's `art_plan` and the 16 ms batch's
  `art_redraw` are in `core/simplaylist/PanelCovers.cpp`, and the decoration notes (`SPL_NOTE_GROUP_BADGE`, `SPL_NOTE_GROUP_PREPARE`) in `core/simplaylist`.
- The probe reaches a panel only through `Integration/PanelProbe.h`, compiled by `build_probe.sh` alone, which reads and sets the
  controller's models by `core/simplaylist/fb2k/PanelAccess.h`. The list-operations trial's drags go through
  `PanelWindow::dragSource` and its
  install, so a change to how a drag start is built changes what that trial drives with it.
- Code on main that can print a SimPlaylist line no list operation causes (a timer, a hop of background work, a notification
  from outside, a draw) opens `SPL_CONSOLE_ASIDE()` first, around a `runGuarded` and not inside its block, so the guard's
  line is held too, and never around a flush of the callbacks, which may be a step's. Code that moves keeps it (BT3f).
