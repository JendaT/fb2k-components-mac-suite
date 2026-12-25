# Get the suite's other components from any component's preferences

Status: approved by the user 2026-12-24 with updates included and the small pages; built. The section below
replaces what differs in the rest. Size: large (shared code + 18 components).

## As built (user's decisions, 2026-12-24)

- Updates are part of the popover from the start; they come ticked.
- The popover is shared code only. `JLAddPreferencesInfoButton` adds the button, so pages and `Main.mm` files are
  untouched; a component that lacks the three small unit files does not link.
- All components at once instead of a Vectorscope pilot; tested in foobar2000 afterwards.
- "Changed since launch" is the bundle's change time against the component's `on_init`.
- Not done: release script entries for Biography, Cloud Streamer and Intake (at their first scripted release).

## What will be done

- A download button (down arrow) left of "?" on every component's preferences page.
- It opens a popover listing the suite's released components: name, one line, version, installed or not.
- Tick the wanted ones, click Install. Each is downloaded, verified and put in `user-components`.
  The popover's footer then offers Restart foobar2000, now or whenever it is opened again before a restart.
- Installed components are shown as installed. Updating them is left out of the first version (see Open questions).
- Album Art, Biography, BPM Analyzer, Effects DSP and Playback Controls have no preferences page. They get a small
  one: title, both buttons, and a line saying where their settings are.

## Verified facts (2026-12-24)

- `shared/jl_dependency/JLComponentInstaller` already downloads, verifies, locks and installs one component.
  `JLDependencyManager restartFoobar` already restarts. Waveform Seekbar and SimPlaylist use them.
- 13 components call `JLAddPreferencesInfoButton`. Five have no page (Playback Controls' is commented out).
- 11 of the 16 newest component releases have no `SHA256SUMS`, which `pickRelease` requires. GitHub's API gives a
  `digest` (sha256) for all 16 packages.
- All 16 packages were downloaded and pass: digest, archive layout, no links, executable, version, codesign.
  Biography 1.0.0 is arm64 only and tagged `foo_jl_biography-v1.0.0`.
- One `GET /releases?per_page=100` returns every release today, 470 KB. Unauthenticated limit: 60 requests/hour/IP.
- Cloud Streamer and Intake have no release, so they are not listed until they have one.

- No `jl_dep` symbol is exported by the released Waveform Seekbar 2.1.1 or the installed SimPlaylist (dyld_info,
  arm64), so copies in different components do not mix today. Nothing enforces it.

## Steps

1. Shared core, popover and tests, wired into Vectorscope only (pilot). Build and test Waveform Seekbar and
   SimPlaylist too: both compile the shared installer. Try in foobar2000, screenshot, user's OK.
2. The other pages that have "?": one commit per component.
3. The five small pages. BPM Analyzer and Effects DSP also need a `ComponentInfo.h`, and `component_info.h` a way to
   say "no layout element". The About texts of Album Art, Biography and Playback Controls say "Preferences: none": fix.
4. SimPlaylist, Tidal, Cloud Streamer, Shell, Intake: wired last, after their open branches land (these change the
   same preferences files).
5. Release script entries for Biography, Cloud Streamer and Intake; changelogs and docs/jl-dependency.md. Users get
   the button with each component's next release; releases wait for the Browser, as decided 2026-12-22.

## Implementation

- `jl_suite_core.h` (pure C++, tested): from the release list, the newest published version per component. Grouped by
  asset name (`foo_jl_[a-z0-9_]+.fb2k-component`), not tag prefix: Biography's and Waveform's prefixes changed, and
  components released later appear without updating the ones already installed. Names and one-line descriptions from
  a built-in table; unknown components use the release title and no description.
- Row state, from disk and `componentversion` (which gives a file name, not a path):
  bundle at `user-components/<id>/<id>.component` and loaded: Installed; on disk, not loaded: Restart needed, or
  "foobar2000 did not load it" if it was there at launch; loaded without that bundle: Installed elsewhere, no
  checkbox; a flat `user-components/<id>.component`: refused, with the reason (two copies).
- Checksum: the API digest only, exactly `sha256:` + 64 hex, else refused. Same trust as `SHA256SUMS`: both come from
  GitHub over HTTPS. The existing dependency flow stays on `SHA256SUMS`; `pickRelease`, `JLDependencyManager` and its
  `initWithDescriptor:` (used by SimPlaylist's subclass) are unchanged.
- Suite installs also require the bundle's version to equal the release's, and the executable to have the running
  architecture ("Not available for Intel Macs": Biography 1.0.0).
- Release list: its own method and 4 MB cap; fetched when the popover opens, kept 10 minutes; next page until one has
  fewer than 100 entries, at most 3, then "list may be incomplete" and a link to the releases page.
- `JLSuitePopover.h/.mm`: Objective-C names through `JL_DEPENDENCY_PREFIX`, C++ under hidden visibility in the shared
  headers themselves; a check that built components export no `jl_dep` or suite symbols.
- No alerts: errors on the row, the restart in the footer, so nothing closes the popover mid-way.
- One flow object per component, so closing the popover or page does not lose it. Rows install one after another
  ("Waiting" for queued ones); a failure does not stop the rest.
- Restart is disabled while this component's batch runs or any component holds the install lock. The restart becomes a
  shared function returning success or failure; SimPlaylist keeps its own override.

## Checks

Core tests (current release list, digest missing or malformed, two tag prefixes, unknown component, bad names, full
third page); existing dependency tests; build of every changed component; in foobar2000: install one, install several,
cancel, offline, rate limited, busy elsewhere, restart now, restart later.

## Open questions

- Small pages for the five components without one? Recommended: yes.
- Updates from the popover? Recommended: not in the first version. It means replacing bundles in use: BPM Analyzer,
  for one, opens its model from its bundle on first use, so until the restart the old code could load a new model.

## Out of scope

Uninstalling, automatic update checks, beta releases, Windows.
