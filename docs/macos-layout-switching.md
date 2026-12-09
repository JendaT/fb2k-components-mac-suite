# Switching the window's layout on macOS

What a component can and can't do to change foobar2000's window layout on the Mac, found while building SimPlaylist's
Try JL Shell card (P9-9 and P9-10). In short: **there is no SDK layout API. A switch is a new `UI-Layout.txt` plus a
restart.**

SimPlaylist's implementation is described in `extensions/foo_jl_simplaylist_mac/docs/SHELL_HOSTING.md`, "Try JL Shell";
the sandbox runs behind the measured facts are in that component's `docs/OPEN_PATH_PROBE.md`, "Shell trial", and its
`docs/DEVLOG.md`, 2026-11-20.

## No layout call in the SDK

Read in SDK 2026-10-01:
- `ui_element_mac` (`ui_element_mac.h`) has `instantiate`, `match_name`, `get_name` and `get_guid`, nothing else. The host
  asks each element whether it matches a name on a layout line and instantiates it with the line's parameters as an
  `NSDictionary` of strings; an element can't ask for a layout.
- `ui_control` (`ui.h`) has `is_visible`, `activate`, `hide`, `get_main_icon`, `load_main_icon`, `show_preferences` and
  `override_status_text_create`, and `ui_control_v2` adds only status hosts: nothing about layouts.
- The Layout editor (View › Layout › Edit Layout…) is the host's own; no service exposes it.

So a component that wants another layout writes the file and has foobar2000 restart.

## The file

- **Where**: `<profile>/UI-Layout.txt`. `core_api::get_profile_path()` (`core_api.h`) gives the profile as a `file://` URL;
  strip the scheme. [measured] ASCII, LF, no trailing newline in the daily file, one space of indent per level.
- **When it's read**: at launch. [measured] A file replaced while foobar2000 is down is the next launch's layout.
- **What the host writes**: [measured] the core doesn't rewrite it at launch, nor at quit when the layout wasn't edited in the
  Layout editor, so a file written from outside while foobar2000 runs survives a normal quit (R2; held in three batches of
  sandbox runs, D301, D303, D306). Whether the quit inside `main_restart()` behaves the same is untested.
- **The running window doesn't change**: [measured] its panels were the same a second after the outside write. The new layout
  shows only after a restart.
- **A one-line layout is enough**: an element name and its parameters, as `jl_shell mode=window pages=simplaylist ...`.

## Restarting

`standard_commands::main_restart()` (`menu_helpers.h`) runs the main menu's restart command. It returns true when the command
resolves, not when the restart happens: whether it returns true on the Mac is untested, so show "quit and reopen foobar2000"
when it returns false. The restart is a full quit and relaunch: playback stops, and every panel reopens from the file.

## What else the round trip touches

- **`Mac.UI.layoutID`** (a config string the host keeps): [measured] the same before a switch, in the switched layout's launch
  and after going back. It doesn't follow the file; nothing needs to write it.
- **Window and splitter frames** live in the shared `com.foobar2000.mac` defaults: [measured] no key was added, changed or removed
  in any launch of the switch and back (30 launches).
- **`componentversion`** reports a component under its file name: [measured] JL Shell 0.1.3 as `foo_jl_shell` with its version,
  so a component's loaded version can be read on the Mac.

## Doing it safely

What SimPlaylist does, and why:
- **Keep the user's layout first, byte for byte**, in a folder of your own in the profile, and make that copy durable before
  `UI-Layout.txt` is replaced: write a temp file in the same folder, `fcntl(F_FULLFSYNC)` (plain `fsync` where the volume refuses
  it), rename, then `fsync` the folder. `rename(2)` alone doesn't put the data on disk.
- **Leave a record** (hashes of the saved copy and of the written line, whether a layout existed) and remove it last when going
  back. Then the state is a function of the files alone: a crash between any two steps leaves files that say what is safe to do
  next, and nothing has to run at launch.
- **Refuse what you can't put back**: a symlink, something that isn't a regular file, or a file larger than you'll hold.
- **Keep what you'd overwrite**: a layout edited since the switch, or changed by hand after an earlier trial, is saved aside
  before the restore writes over it.
- **Give a way back by hand**, with the real paths shown in the app only: quit foobar2000, copy the saved copy over
  `UI-Layout.txt` (or delete `UI-Layout.txt` when there was none before the switch), delete the record.
- **Never call `main_restart()` from a test harness** that runs foobar2000 on a copied profile: the relaunch might not carry the
  copy's profile and arguments.
