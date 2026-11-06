# Open-path probe

Timers for the playlist open path: cold start, switch-in, group detection, paint and
album art. Compiled out of normal builds. Used to measure, in a throwaway copy of a
foobar2000 profile. Not for a daily profile.

Status: the sandbox driver and the smoke and probes trials are built, and the driver's guards
pass its self-test against a fake tree. Whether a second process really runs in the sandbox
is untested until the smoke test below has run. Fixtures, timing trials, the report and the
screenshots come in later steps.

## Build

```bash
# From the component directory:
./Scripts/build_probe.sh                 # after adding files: --regenerate
```

Output: `build/probe/Release/foo_jl_simplaylist.component`. Release configuration, so
optimised. `build/Release` is not written, and there is no `--install`. `./Scripts/build.sh
--clean` deletes all of `build/`, including `build/probe`.

## Three layers of off

1. **Normal build:** every `SPL_*` macro in `src/Core/OpenPathTimers.h` is empty and its
   arguments aren't evaluated. The generated project also leaves `OpenPathProbe.mm` out,
   through `EXCLUDED_SOURCE_FILE_NAMES`, which `Scripts/probe.xcconfig` clears. An `#if`
   around the file isn't enough: the prefix header alone gives a translation unit a static
   initializer from the SDK (`service_by_guid<ui_element>` in `ui_element.h`), which moves
   `__text`.
2. **Probe build, no plan:** nothing arms without `SPL_PROBE_PLAN` in the environment.
3. **Armed:** the interlock below.

To check that a normal build has no trace of it:

```bash
BIN=build/Release/foo_jl_simplaylist.component/Contents/MacOS/foo_jl_simplaylist
nm "$BIN" | grep -c spl_probe                                # 0
otool -arch arm64 -s __TEXT __text "$BIN" | shasum -a 256    # same with and without the macros
```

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
local.conf   Untracked key=value lines, for what doesn't belong in a public script.
```

`local.conf` keys so far: `music_mount=<path>`. A launch logs whether that path is there.

Excluded from `base`: plorg, tidal, scrobble, cloud_streamer, biography, bpm, shell. A
component on neither of the script's two lists isn't cloned either, and the script says so.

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
- Prefs diff: the two instances share a prefs domain. A frame key is logged, and with
  `--restore` put back only if its value is what the probe logged for the sandbox's window.
  Any other changed key is a stop, and a stop writes nothing.

Exit codes: 0 ok; 1 refused, nothing done; 2 the test failed; 3 stop launches.

`./Scripts/probe_sandbox.sh --self-test [dir]` checks the guards against a fake tree, under a
fake `HOME` with stubs for everything that reaches the real world. It touches no real profile
or prefs, and starts no foobar2000. The tests are in `Scripts/probe_sandbox_selftest.sh`.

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
$S launch smoke-1 --trials smoke && $S wait smoke-1 --timeout 300
$S prefs-diff smoke-1
$S manifest-diff smoke-1
$S smoke-check smoke-1
```

`smoke-check` prints one PASS, FAIL, STOP or INFO line per check, and ends with `SMOKE:
PASSED`, `FAILED` or `STOP`. Removing panels changes the host's layout hashes, so the first
launch can add `foo_ui_std-tabs-*` and splitter keys to the shared prefs. Added frame keys
are logged. An added tabs key is a stop unless `prefs-diff` is given `--allow-added-tabs`.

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
| `m4 step=... event=...` | The event order of a clear-then-add, of the undo after it, and of the undo after a plain remove |
| `m8 resolved shown disabled ran windows_opened` | Does `main_playlist_search` resolve, is it enabled, and does running it open a window? |

The `on_init` order is in every events file: `comp_loaded`, `init_stage`, `on_init`,
`instantiate`, `load_view_b`.

## Plan file

```json
{ "sandbox": "<probe root>/run", "out": "<probe root>/out/<name>", "launch": 1,
  "trials": [{"kind": "smoke"}], "then": "quit" }
```

`launch` writes it. Output goes next to it. Trials run in order on the main queue, after
`on_init`, and `then: quit` ends the process cleanly with `[NSApp terminate:nil]` after the
last one. Kinds so far:

- `smoke`: waits for the panel's first `drawRect:`, and after 30 s without one calls
  `orderFrontRegardless`, then waits 15 s more. Then it records the profile path,
  `NSHomeDirectory`, the playlist count, whether it's playing, whether `drawRect:` fired,
  `occlusionState` and whether there's a modal window.
- `probes`: the table above.

An unknown kind logs `# trial_error` and is skipped. Whatever the trials, the playback guard
stops playback at arming if it's playing, and stops any later start, and logs each.

## Output

All next to the plan file:

| File | Content |
|---|---|
| `refused.txt` | Why the interlock refused, and the paths it saw |
| `probe.pid` | This process's pid |
| `events-<pid>.tsv` | One event per line, under a `#` header of paths and pid |

Columns: `t_ns` (`CLOCK_UPTIME_RAW`), `event`, `thread` (mach port; `# main_thread` names
the main one), `a`, `b`, `c`. `OpenPathTimers.h` lists every event and what its integers
mean. `#` lines in the stream, written at once and with `t_ns` as their second field unless
noted: `# state` (playlist count and `is_playing`, when they change), `# smoke`
(`key=value`), `# probe`, `# guard`, `# occlusion`, `# window` and `# split` (autosave name
and what this process's window and split views hold, which `prefs-diff` compares with),
`# plan_done`, `# trial_error`, and `# trial` and `# dropped`, which have no `t_ns`.

Events reach the file on a 1 s main-queue timer and at `on_quit`. The ring holds 65,536
entries; if a flush falls that far behind, the oldest go and `# dropped` says how many.
`mark_ns` is the measured cost of one mark, timed off main at startup.

## Adding or moving a timer

- Spans are `SPL_BEGIN(name)` and `SPL_END(name, a, b, c)`, and `SPL_SCOPE(name)` in a
  function with several returns. Instants are `SPL_MARK(name, a, b, c)`. New names go in
  the lists at the top of `OpenPathTimers.h`.
- No logic in macro arguments beyond reads: they run only in an armed probe build.
- Code that moves keeps its macros.
- The probe reaches the controller and the view only through the `OpenPathProbe`
  categories in `SimPlaylistController.h` and `SimPlaylistView.h`.
