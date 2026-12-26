# Artist Biography

A panel for foobar2000 macOS that shows the biography, pictures and tags of an artist. The text comes from Last.fm, or from Wikipedia when Last.fm has none, and is kept on your Mac so that it can be shown again without a connection.

## Features

### Which Artist Is Shown

The panel follows the selected track in the active playlist. When nothing is selected, it follows the playing track. While a track stays selected, the panel stays with its artist, even when playback moves on to another one.

The artist's name is read from the track's tags. The first of these that has a value is used:

1. `ARTIST`
2. `ALBUM ARTIST`
3. `ALBUMARTIST`
4. `PERFORMER`

A tag with several values counts with its first one. The panel waits 0.3 seconds before it loads an artist, so skipping quickly through a playlist doesn't load every artist on the way.

### Biography

The artist's name stands above the text, and the text scrolls. You can select and copy it. Biographies are in English.

- **Last.fm** is asked first. It may correct the spelling of the name, and the panel then shows the corrected name.
- **Wikipedia** is used when Last.fm knows the artist but has no biography. The panel shows the summary of the English article, which is found through MusicBrainz and Wikidata, not by guessing its title.

The line **Source** below the text says which of the two it came from.

### Tags

Up to 10 tags from Last.fm, usually genres, stand in a row at the bottom. Scroll the row sideways when it is wider than the panel.

### Artist Pictures

A strip of thumbnails appears above the text when pictures are found. Scroll it sideways to see more. If a thumbnail further along the strip stays a grey placeholder, you can still click it to open its picture.

| Source | When it is used |
|--------|-----------------|
| **Fanart.tv** | When the artist's MusicBrainz ID is known; its pictures come first |
| **TheAudioDB** | Always asked |
| **Deezer** | Always asked |
| **Last.fm** | Only when the others have no picture |

The MusicBrainz ID comes from Last.fm, or from MusicBrainz itself when Last.fm has none. You don't need to tag your files with it.

### Picture Viewer

Click a thumbnail to see the picture large, over a darkened screen. A counter at the bottom shows which picture you are looking at.

| Action | Result |
|--------|--------|
| Left / Right arrow key | Previous or next picture |
| Click an arrow at the side | Previous or next picture |
| Esc | Close |
| Click outside the picture | Close |

Pictures are made smaller to fit the screen, but never enlarged.

### Messages

| Message | Meaning |
|---------|---------|
| **Loading biography for ...** | The text is being fetched |
| **No track playing** | No track is selected or playing, the track has no artist tag, or no biography was found |
| **Unable to load biography** | Last.fm could not be reached or doesn't know the artist, and there is no saved text |

**Retry** below the last message asks again. If your connection works and the message comes back, check how the artist's name is spelled in the track's tags.

### Saved Data

| Data | Asked for again after |
|------|-----------------------|
| Biography and tags | 7 days |
| List of an artist's pictures | 24 hours |
| Pictures | Kept, not downloaded again |

When a biography is older than 7 days and Last.fm can't be reached, the saved text is shown instead. The panel doesn't mark it as old.

Saved biographies are limited to about 100 MB; the ones you haven't looked at for the longest time are removed first. Saved pictures have no such limit. They are in `~/Library/Caches/foo_jl_biography`, a folder you can delete while foobar2000 is not running.

### What Is Sent

To find the text and pictures, the panel sends the artist's name to Last.fm, TheAudioDB and Deezer, and to MusicBrainz when needed. Fanart.tv, Wikidata and Wikipedia are asked by the artist's ID or article. No account is needed.

## Configuration

The panel has no settings. The page **Preferences > Display > Biography** only shows information about the component.

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `biography` (recommended)
- `Biography`
- `Artist Biography`
- `artist_biography`
- `foo_jl_biography`
- `jl_biography`

Example layout with the biography beside the playlist:
```
splitter vertical
  simplaylist
  biography
```

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later
- An internet connection for artists that aren't saved yet

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_biography_mac/CHANGELOG.md)
