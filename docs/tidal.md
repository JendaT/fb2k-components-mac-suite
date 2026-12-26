# Tidal

Plays TIDAL tracks in foobar2000 macOS playlists, and adds a panel for searching TIDAL, browsing your favorites and syncing playlists. You need a TIDAL account; the sound quality depends on your subscription.

## Features

### Playback

TIDAL tracks sit in your playlists beside local files. The next TIDAL track is prepared while the current one plays, so it starts with less delay.

Entries carry title, artist, album, track and disc number, date, ISRC, BPM and copyright where TIDAL provides them, and album art.

You can also add links to single tracks: `tidal://track/<id>`, and track links from tidal.com or listen.tidal.com. Links to albums, playlists and artists are not accepted; open those in the panel instead.

### Quality

| Setting | Format |
|---------|--------|
| **HiFi Plus** | FLAC up to 24-bit/192 kHz |
| **Lossless** | FLAC 16-bit/44.1 kHz |
| **High** | AAC 320 kbps |
| **Normal** | AAC 96 kbps |

This is the highest quality to ask for. When a track is not available to you at that quality, or is copy-protected, the next lower one is tried. If TIDAL offers only a preview clip, the track fails instead of playing the clip.

### Search

Choose **Search** at the top of the panel, then **Tracks**, **Albums** or **Artists**, and type. Results appear shortly after you stop typing. Scroll down to load more. The last search returns when foobar2000 starts again.

| Double-click | Result |
|--------------|--------|
| A track | Add it to the active playlist and play it |
| An album | Show its tracks |
| An artist | Show the albums, or the top tracks if there are none |
| A playlist | Show its tracks |

The back arrow returns to the previous list where you left it. In an album opened from an artist, click the artist's name above the list to go back to the albums.

The **Quality** column shows the best format TIDAL lists: Hi-Res, Lossless or High.

### Library

Choose **Library** for your own collection on TIDAL: **Favorites** (tracks), **Albums** and **Playlists**.

### Adding to Playlists

Drag tracks or whole albums from the panel into a playlist, or right-click:

| Item | Action |
|------|--------|
| **Play** | Add to the active playlist and play |
| **Add to Playlist** | Add to the end of the active playlist |
| **Add to Playlist with Quality** | Add with a fixed quality, whatever the preference says |
| **Queue** | Add to the active playlist and to the playback queue |
| **Import as New Playlist** | Make a foobar2000 playlist from an album or playlist |
| **Go to Album** | Open the album of the track |
| **Add to Favorites** / **Remove from Favorites** | Change your favorite tracks on TIDAL |
| **Copy URL** | Copy the `tidal://` links of the selected tracks |

**Add to Playlist with Quality** offers Hi-Res Lossless, Lossless, High (AAC 320) and Low (AAC 96). A lower quality is still used when the chosen one is not available.

If the active playlist does not accept new tracks, for example an autoplaylist, they go to a playlist named "Tidal".

### Playlist Sync

**Pull** and **Push** appear in **Library**. Both first list what will change and wait until you click **Apply**.

| Button | Direction |
|--------|-----------|
| **Pull** | Copies your TIDAL playlists, favorite tracks and favorite albums to foobar2000 |
| **Push** | Copies foobar2000 playlists named "TIDAL » …" to TIDAL |

Pulled playlists are named "TIDAL » Title", or "TIDAL » Folder » Title" when they are in a TIDAL folder.

Before you apply a **Pull**, check the list:
- **Create** adds a new playlist.
- **Update** replaces the tracks of the local playlist with those on TIDAL. Tracks you added locally are lost unless you pushed them first.
- **Move** renames a local playlist that was renamed or moved on TIDAL.
- **Remove** deletes a local "TIDAL » …" playlist that is not on TIDAL. This includes one you made yourself and have not pushed yet.

A **Push**:
- adds missing tracks to the TIDAL playlist, but never removes or reorders any
- creates a TIDAL playlist when there is none yet
- finds local files on TIDAL by their ISRC tag, and skips files without one
- leaves out favorite tracks and favorite albums
- lists every playlist that is already on TIDAL as an update, without counting the new tracks first

A change that affects only the order of tracks is not noticed in either direction. Favorite tracks are compared by their number only.

A playlist that Pull has just created is locked: you can change its tracks, but not rename or delete it.

## Signing In

1. Open **Preferences > Tools > Tidal**.
2. Click **Connect to Tidal**. Your web browser opens, and the preferences page shows a code.
3. Confirm in the browser. If it asks for the code, type the one shown.

The sign-in is stored in the macOS Keychain and renewed automatically. If the page says "Token expired", click **Reconnect**. **Disconnect** signs you out.

## Configuration

Access settings via **Preferences > Tools > Tidal**.

### Audio Quality

| Setting | Description | Default |
|---------|-------------|---------|
| Quality menu (no label) | HiFi Plus (up to 24-bit/192kHz), Lossless (16-bit/44.1kHz FLAC), High (320kbps AAC) or Normal (96kbps AAC) | HiFi Plus |
| Use TIDAL ReplayGain | Use the volume values TIDAL provides | On |

ReplayGain matters only when ReplayGain processing is on in foobar2000. If your local files have no ReplayGain tags, turn the setting off; otherwise TIDAL tracks play quieter than the rest.

### Advanced

| Setting | Description | Default |
|---------|-------------|---------|
| Enable debug logging | Write details to the foobar2000 console | Off |
| Download LOSSLESS via DASH segments | Play lossless and hi-res streams that TIDAL delivers in segments | On |
| Browser status line | Show nothing, Show email or Show username at the bottom of the panel | Show email |

Leave **Download LOSSLESS via DASH segments** on unless playback fails. With it off, those streams fall back to a lower quality, normally 320 kbps AAC, and the next track is not prepared ahead.

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `tidal-browser` (recommended)
- `Tidal Browser`
- `tidal_browser`
- `TidalBrowser`
- `foo_jl_tidal_browser`

Example layout with the panel beside the playlist:
```
splitter vertical style=thin
  simplaylist
  tidal-browser
```

TIDAL tracks already in your playlists play without the panel.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later
- A TIDAL account

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_tidal_mac/CHANGELOG.md)
