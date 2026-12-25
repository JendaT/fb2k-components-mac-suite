# LAN Remote

Control foobar2000 from a phone, tablet or another computer on the same network, in its web browser. The component runs a small web server on your Mac, and the phone opens it by scanning a QR code. There is no app to install.

Contributed by [Scannou](https://github.com/Scannou).

| Now Playing | Playlists | Now Playing (Light) | Playlists (Light) |
|-------------|-----------|---------------------|-------------------|
| ![LAN Remote Now Playing screen, dark theme](images/remote-now-playing-dark.png) | ![LAN Remote playlist list, dark theme](images/remote-playlists-dark.png) | ![LAN Remote Now Playing screen, light theme](images/remote-now-playing-light.png) | ![LAN Remote playlist list, light theme](images/remote-playlists-light.png) |

## Setup

1. Open **Preferences > Tools > LAN Remote** and turn on **Enable remote control**. The status should read "Listening on port 8890".
2. Scan the QR code with the phone's camera, or type the link shown under it. The link carries the pairing code, so a phone that opens it is paired.
3. Optional: add the page to the home screen so the remote is one tap away:
   - **Android (Chrome):** ⋮ menu > **Add to Home screen**
   - **iPhone / iPad (Safari):** Share button > **Add to Home Screen**

The first time the server starts, macOS may ask whether foobar2000 may accept incoming network connections. Click **Allow**. If you clicked Deny, allow foobar2000 in **System Settings > Network > Firewall > Options**.

Give your Mac a fixed address on your router (a DHCP reservation). The link and the home-screen icon store the address, so they stop working when the Mac's address changes.

## Features

### Now Playing
- Title, artist and album with a progress bar; tap the bar to seek.
- Play/pause, stop, previous and next.
- Volume in dB: a slider over an adjustable range (default -70 to 0 dB) that follows perceived loudness, so half way sounds about half as loud as the top (about -10 dB), and − / + buttons with a selectable step (0.1 to 2 dB) that repeat while held. + never raises the volume above the slider's top, so a quiet setting can't jump loud by accident.
- Mute.
- When the output device controls the volume, the buttons send volume steps instead of dB values.
- The playing playlist under the controls, around the playing track: tap a track to play it. **All tracks** opens the Current List.

### Current List
- The whole playing playlist, opened at the playing track. Scroll up or down from there; tracks load where you scroll, so long playlists open just as fast.
- In long playlists, drag the handle on the right edge to reach any part of the list. It shows the track number while you drag.
- The target button, or the tab itself, returns to the playing track.

### Playlists
- All playlists and their tracks, in the same kind of list. The playing playlist and track are highlighted, and a button jumps to the playing track.
- Tap a track to play it. If the playlist changed on the Mac since the phone loaded it (sorted, shuffled, tracks moved), the remote reloads the list instead of playing a different track.
- **Playlist Organizer folders:** when [Playlist Organizer](plorg.md) encodes folder paths in playlist names (its default, "Encode folder path in playlist names"), the remote shows the same folders. Folders and playlists appear in foobar2000's playlist order, which can differ from the order in Playlist Organizer, and empty folders don't appear.
- Back (on Android, or the ‹ button) goes up one level.

### Settings (per phone)
The gear button opens the settings: the button step, the slider's bottom and top in dB, and the colors (System, Dark, Light, High contrast, Dim and Red for use at night). They are kept in the phone's browser.

## Preferences

**Preferences > Tools > LAN Remote**

| Setting | Description |
|---------|-------------|
| Enable remote control | Starts the web server. Off by default. |
| Port | TCP port, default 8890 (1024 to 65535). |
| Status | "Listening on port …", or why the server could not start (for example, the port is in use). |
| Links and QR code | The address of each Wi-Fi or Ethernet connection of this Mac, with the pairing code. The QR code shows the first one. |
| New pairing code | Replaces the pairing code. Every paired phone has to scan the QR code again. |

## Security

- **Local network only.** Connections from outside addresses are refused: only loopback, private (10.x, 172.16-31.x, 192.168.x, IPv6 ULA) and link-local addresses get through. The Host header must be a local address, `localhost` or a `.local` name, which blocks DNS rebinding.
- **Pairing code.** Every API request must carry the 128-bit code from the QR link; without it the server answers 401. Other devices on the same Wi-Fi therefore can't control playback or read playlist names unless they have the link. Other websites open on the phone can't send commands either: the code travels in a custom header, which browsers only send cross-origin after a CORS check this server never approves.
- **Plain HTTP.** The code and everything else travel unencrypted over your network. The pairing code keeps other devices from taking control casually; it doesn't protect against someone who can capture your Wi-Fi traffic. The link with the code is also kept in the phone's browser history and in anything you share it to.
- **Not paired?** The page says "Not paired" when it has no code or an old one. Scan the QR code again. A home-screen icon keeps the link it was created with: after **New pairing code**, delete the icon and add it again from the browser.

## Technical Details

- **Server:** Network.framework listener on the chosen port, all interfaces. One request per connection; 8 KB of headers, 16 KB of body, 15 s to deliver a request, at most 32 open connections. No files are served besides the bundled page.
- **Threading:** requests are parsed and checked on the server's own queue; player and playlist calls run on the main thread.
- **Page:** a single self-contained HTML file in the component bundle, with a strict Content-Security-Policy and no external resources.
- **API:**

  | Method | Path | |
  |--------|------|-|
  | GET | `/api/state` | Playback state, track, position, volume |
  | POST | `/api/play_pause`, `/api/play`, `/api/pause`, `/api/stop`, `/api/next`, `/api/previous` | Transport |
  | POST | `/api/volume?db=` or `?delta=` | Volume in dB, absolute or relative (device-controlled volume: `delta` only, as steps) |
  | POST | `/api/mute` | Toggle mute |
  | POST | `/api/seek?position=` | Seek, in seconds |
  | GET | `/api/playlists` | Names, item counts, active and playing playlist |
  | GET | `/api/playlist_items?playlist=&offset=&limit=` | One page of tracks, each with its `key` |
  | POST | `/api/play_item?playlist=&item=&key=` | Play a track; 409 when another track is at that position |

  Every `/api/` request needs `X-Fb2k-Remote: <pairing code>`.
- **Tests:** unit tests for HTTP parsing, the network policy, the pairing check, routing, volume, seek and playlist arguments run before every build.

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0 or later
- A phone or tablet with a current browser on the same network
