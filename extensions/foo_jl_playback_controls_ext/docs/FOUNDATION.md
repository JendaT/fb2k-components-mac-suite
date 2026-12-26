# Playback Controls: how it works

For whoever changes the code. What a user sees is in the [guide](../../../docs/playback_controls.md).

## Parts

- **`core/playback_controls/`**: everything that decides, in plain C++ for macOS and Windows, with its tests.

| Files | What |
|---|---|
| `Arrangement`, `BuiltIns` | an arrangement as data, its JSON, the six built-in ones |
| `ArrangementLayout` | where each item goes, what gives way in a small panel, where a drop lands |
| `ArrangementStore`, `OldSettings` | the stored arrangements, which panel uses which, the import from 0.2.0 |
| `ArrangementEditor`, `Customize` | changing one, with undo; the palette and the inspector as data |
| `PanelModel`, `ControlsState`, `ItemLook`, `ArrangementMenu` | one panel: its state, how each item looks, its menu |
| `VolumeModel`, `VolumeMemory`, `StepVolume`, `SeekModel`, `PlayerUpdates` | volume, seeking, and following the player |
| `Selectors`, `MenuCommands` | foobar2000's lists and menu commands |
| `ControlsPreferences` | the preferences page as data |
| `fb2k/` | the calls into the SDK, and the callbacks from it |

- **`src/UI/`**: the views. `PlaybackControlsPanelView` makes a view for each item and sets frames, without constraints. `PlaybackControlsEditOverlay` lies on top while a panel is edited and takes every mouse event, so no control can fire. `PlaybackControlsPalette`, `PlaybackControlsPickers` and `PlaybackControlsCustomizePanel` are the window beside it. `PlaybackControlsPreferences` is the page, with a real panel view as its preview.
- **`src/Integration/`**: registration, and the shared objects behind `ControlsHost.h`.

## Which panel is which

`ui_element_mac` gives a panel no identity, so the key is, in this order:

1. in JL Shell (`jl_host=shell`): `shell.<slot>`. The footer of a column also says `bar`, so it shares the bar's choice;
2. with `instance_id=<id>` in the layout line: `id.<id>`. An empty id counts as none;
3. otherwise `main`.

There is no other layout parameter.

## Stored settings

In foobar2000's configuration, prefix `foo_jl_playback_controls.`:

| Key | Type | Meaning |
|---|---|---|
| `arrangement.<uuid>` | string | one arrangement, JSON |
| `panel.<key>` | string | the id of the arrangement that panel uses. Absent: never set up, so the old settings are imported |
| `imported.classic`, `imported.player-bar` | string | what the import made, so that later panels share it and nothing is imported twice |
| `last_audible_volume` | float | dB, for unmuting |
| `volume_scroll`, `hold_to_customize` | bool | the two switches, on by default |

The keys of 0.2.0, `foo_playback_controls.[<id>.]` with `button_order`, `display_mode`, `top_row_format` and `bottom_row_format`, are only read.

An arrangement with a higher `version`, broken JSON or more than the limits (3 rows, 64 items, 64 KB) is never written over; the panel shows its default. Unknown items and fields are kept and written back.

## What JL Shell uses

JL Shell calls `playbackControlsCustomize:` on the panel's controller, if it answers to it. Keep that name.

## foobar2000 for Mac, as measured in 2.26

- `is_playing()` is true from `on_playback_starting` on, also while a stream opens. A refused address may stay there with no further report, so `PlayerUpdates` looks once a second.
- `fb2k::toolbarDropDown` offers Output, Order, ReplayGain, Playlist, Stream and DSP. `selectionChanged` comes inside `setSelectedIndex`. ReplayGain and DSP end with "Configure...", which is a command, not a value.
- Stream sends `contentChanged` several times per track.
- `config_object_notify` for stop after current comes at once, also while stopped.
- The context menu that `contextmenu_manager` builds gives no command ids. They come from `contextmenu_item` itself, see `fb2k/ContextCommands.h`.
- An item with sub commands, such as "Copy to...", has no display data for an empty sub id; ask for its root.
- Sub ids of "View/Switch to Playlist" belong to one playlist each and stay after a restart.
