# Open-path probe

Timers for the playlist open path: cold start, switch-in, group detection, paint and
album art. Compiled out of normal builds. Used to measure, in a throwaway copy of a
foobar2000 profile. Not for a daily profile.

Status: built and gated, not yet run. The sandbox, the plan-file driver, fixtures, the
report and the screenshots come in later steps.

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

## Output

All next to the plan file:

| File | Content |
|---|---|
| `refused.txt` | Why the interlock refused, and the paths it saw |
| `probe.pid` | This process's pid |
| `events-<pid>.tsv` | One event per line, under a `#` header of paths and pid |

Columns: `t_ns` (`CLOCK_UPTIME_RAW`), `event`, `thread` (mach port; `# main_thread` names
the main one), `a`, `b`, `c`. `OpenPathTimers.h` lists every event and what its integers
mean. `#` lines in the stream: `# state` (playlist count and `is_playing`, when they
change), `# trial`, `# dropped`.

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
