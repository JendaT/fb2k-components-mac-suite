# Playback Controls

A panel for foobar2000 macOS with the playback controls you choose, where you want them: buttons, volume, seek slider, times, the track's name and cover, and any menu command.

## Features

### Controls

| Control | What it does |
|---------|--------------|
| **Previous**, **Stop**, **Play/Pause**, **Next** | The usual buttons |
| **Random Track** | Plays a random track |
| **Back**, **Forward** | Jumps by 10 seconds, or by 1 to 600 seconds as you set it |
| **Stop After Current** | Stays pressed while it is on |
| **Playback Order** | A menu with foobar2000's orders, such as shuffle and repeat |
| **Seek Slider** | A thin line. The track jumps when you let go |
| **Time** | Elapsed, remaining or total time, or your own title format |
| **Volume**, **Mute** | See below |
| **Text** | One or two rows, by default the artist and the title. Click it to go to the playing track |
| **Cover** | The playing track's cover. Click it to go to the playing track |
| **Lists of foobar2000** | Output device, ReplayGain, DSP preset, playlist and stream |
| **Menu Command...** | Any command of the main menu or of a track's context menu, with a symbol you choose |
| **Space**, **Divider**, **New Row** | For the arrangement |

A track that takes a moment to open, such as a slow stream, shows "Opening...".

### Volume

The slider follows how loud things sound: the right end is 0 dB, full volume, the middle -18 dB, a quarter of the way -36 dB, and the left end is silence. Hold Option while dragging to move it more slowly. The mouse wheel, or two fingers on a trackpad, changes the volume while the pointer is over the control.

Click the speaker to mute, and again to return to the last volume you could hear.

Some output devices, such as UPnP renderers, have their own volume steps. The slider is then replaced by **-**, the device's volume and **+**, with a mute button if there is room. This has not been tested with a real device yet.

### When There Is Little Room

Nothing is cut off. Texts and sliders get shorter first, then the volume becomes a button that opens its slider, then controls move into a **...** menu at the end of the row. Each control has a setting for how long it stays.

## Arranging the Controls

Right-click the panel and choose **Customize Controls...**, or hold the mouse on an empty spot of the panel for half a second. In JL Shell's player bar, right-click an empty spot of the bar and choose **Customize Playback Controls…**. A small window opens beside the panel.

| To | Do this |
|----|---------|
| Add a control | Drag it from the window into the panel |
| Move it | Drag it, or select it and press Option with an arrow key |
| Remove it | Drag it out of the panel, or select it and press Delete |
| Group two controls | Drop one on the other |
| Put a cover beside all rows | Drop it at the left or right end |
| Change a control | Click it; its settings are in the window |
| Undo, redo | Command-Z, Shift-Command-Z |
| Finish | **Done**, Return or Escape |

The controls do nothing while you arrange them, so you can't stop playback by accident. **Revert** goes back to how it was when you opened the window. There can be up to three rows.

Each change is saved at once.

### Arrangements

What you arrange has a name and can be used by several panels. A change shows in all of them at once.

| Built in | Shows |
|----------|-------|
| **Classic** | Four buttons, volume, and two rows of text. The default in normal layouts |
| **Compact** | Previous, Play/Pause, Next and a short volume slider |
| **Player Bar** | The track's name above the buttons, the time and the volume. The default in JL Shell's bar |
| **Player Bar Plus** | The same, with the playback order and Stop After Current |
| **With Artwork** | The cover beside the name and the buttons |
| **Everything** | Three rows with nearly all controls |

A built-in arrangement never changes: your first change makes a copy. Choose another one in the panel's menu under **Arrangement**; **Save as New...** there keeps the present one under a new name.

If you used version 0.2.0 and had changed its button order, that order is taken over as "My Controls". The old settings stay, so you can go back.

### More Than One Panel

foobar2000 can't tell two panels apart by itself, so all panels in a normal layout share one arrangement. To give one its own, choose **Use a Separate Arrangement for This Panel...** in its menu. It copies a line such as

```
playback_controls instance_id=controls-2
```

Put it in place of the panel's line in the layout editor.

## Configuration

**Preferences > Display > Playback Controls**:

- **Arrangements**: duplicate, rename, delete and arrange them, with a live preview at the width and height you set.
- **Where they are used**: which arrangement each panel shows.
- **Behaviour**:

| Setting | Default |
|---------|---------|
| Change the volume by scrolling over it | On |
| Hold the mouse on an empty spot to customize | On |
| Color of the sliders: the system's accent, grey or your own | System accent |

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

The player bar and the band across the top start with the arrangement Player Bar and can be customized like any other panel. The bar has its own choice in the preferences; the bottom of a column shares it.

Beside the waveform the controls have 320 pt. If yours need more, set **Controls width** in **Preferences > Display > JL Shell**, up to 640 pt. This setting and the menu entry need a JL Shell newer than 0.2.2.

## Known Limits

- A menu command that no longer exists, for example because its component was removed, stays as a dimmed button.
- With more than 500 tracks selected, a button for a command on the selection doesn't show whether it is on.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_playback_controls_ext/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_playback_controls_ext/README.md)
