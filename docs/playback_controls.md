# Playback Controls

A panel for foobar2000 macOS with playback buttons, a volume control and the name and time of the playing track.

## Features

### Buttons

| Button | Action |
|--------|--------|
| **Previous** | Go to the previous track |
| **Stop** | Stop playback |
| **Play/Pause** | Start, pause or resume |
| **Next** | Go to the next track |

The Play/Pause button shows a pause sign while a track plays, and a play sign when playback is paused or stopped.

### Volume

The slider runs from -100 dB (silent) on the left to 0 dB (full volume) on the right. The speaker icon beside it changes with the volume. Click the icon to mute, and click it again to return to the previous volume.

If you silenced the player by dragging the slider to the left end instead, raise the volume with the slider too: clicking the icon can then jump to full volume.

Some output devices, such as UPnP renderers, have their own volume steps. The slider is then replaced by **-**, the device's volume and **+**. Each click changes the volume by one step. This has not been tested with a real device yet.

### Track Information

Two rows show the playing track:

| Row | Shows |
|-----|-------|
| Top | Artist and title |
| Bottom | Elapsed time and length |

The time is updated every second. When playback is stopped, the top row says "Not Playing". What the rows show can't be changed in this version.

### Show the Playing Track

Click the track information to go to the playing track. Its playlist becomes the active one, and the list scrolls to the track.

## Configuration

Right-click the panel to open its menu. The page **Preferences > Display > Playback Controls** has no settings of its own; it only says where to find them.

| Menu item | Description | Default |
|-----------|-------------|---------|
| Edit Layout | Turns edit mode on; the item then reads **Done Editing** | Off |
| Display Mode | **Full** or **Compact** | Full |

### Display Mode

| Mode | Shows |
|------|-------|
| **Full** | All four buttons, the volume and the track information |
| **Compact** | Previous, Play/Pause, Next and a shorter volume slider |

The panel changes when it is next created, not at once: restart foobar2000 after choosing another mode.

### Edit Mode

Edit mode is for changing the order of the buttons, the volume and the track information. Turn it on with **Edit Layout**, or press and hold the panel for half a second. The items shake while it is on.

Drag an item to another place. A colored bar marks where it will go, and the order is saved when you drop it. Choose **Done Editing**, or press and hold again, to finish.

- The buttons stay active in edit mode: a click still controls playback, and a drag may not start on a button.
- Change the order in the Full mode only. An order changed in the Compact mode leaves out Stop and the track information, and they are then missing in the Full mode too.

### More Than One Panel

All Playback Controls panels share the same display mode and order. Only one of them, the one that appeared last, follows playback. Use a single panel if you can.

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `playback_controls` (recommended)
- `Playback Controls`
- `PlaybackControls`
- `transport`
- `transport_controls`

`playback-controls`, with a hyphen, is foobar2000's own element, not this one.

Example layout with the controls above the playlist:
```
splitter horizontal
  playback_controls
  simplaylist
```

## In JL Shell

In the player bar of JL Shell, and in the band across its top, the panel has a layout of its own:

- The track name has a row to itself, across the full width. Point at it to read the whole name when it is cut off, and click it to go to the playing track.
- Below it are Previous, Stop, Play/Pause, Next, the time and the volume.
- The panel's menu, the display mode and edit mode are not available there.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_playback_controls_ext/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_playback_controls_ext/README.md)
