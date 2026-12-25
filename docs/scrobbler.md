# Last.fm Scrobbler

Sends the tracks you play in foobar2000 macOS to Last.fm, ListenBrainz, Libre.fm and other scrobbling services. An optional panel shows your Last.fm charts, recent tracks and listening streak.

![Preferences with the list of services](images/scrobbler-settings.png)

## Features

### Services

Connect as many services as you like. Every play goes to all of them, and each has its own queue, so a problem with one doesn't hold up the others.

| Service | What you need to connect |
|---------|--------------------------|
| **Last.fm** | Approve access in your web browser |
| **Libre.fm** | Approve access in your web browser |
| **ListenBrainz** | User token from your ListenBrainz settings page |
| **Rocksky** | API key from Rocksky's API Applications page |
| **teal.fm** | Bluesky (AT Protocol) handle and an app password |
| **Maloja** | Address of your server and one of its API keys |
| **Koito** | Address of your server and an API key from its settings |
| **Pleroma** | Address of your server and an access token |
| **Other ListenBrainz server** | API address of the server, without the final `/1`, and a token |
| **Other GNU FM server** | Address of the server, then approval in your web browser |

Worth knowing:
- **teal.fm** stores plays publicly in your Bluesky account. Use an app password, not your account password.
- **Pleroma** takes no play time, so plays that can't be sent within 10 minutes are dropped.
- **Rocksky** skips a track played again within 30 seconds, so queued plays go out one every 31 seconds.
- An address starting with `http://` works only on your local network; macOS blocks the others. Use `https://` for them.
- Last.fm, Maloja, Koito and the teal.fm protocol were tested against real servers. Libre.fm, ListenBrainz, Rocksky and Pleroma are new and were not yet tested with a real account. Please [report](https://github.com/JendaT/fb2k-components-mac-suite/issues) anything that goes wrong.

### Scrobbling

A track counts as played after half of its length or after 4 minutes of listening, whichever comes first. Seeking forward does not count as listening.

The scrobble is sent when the track ends, or when you pause, stop or skip it. If you quit foobar2000 in the middle of a track that already counts, the scrobble is saved and sent at the next launch, with the time you started the track.

A track is scrobbled only when:
- it has an artist and a title tag
- it is at least 30 seconds long

Internet radio streams that report no track length are therefore not scrobbled.

### Now Playing

After about three seconds of listening, the connected services show the track as playing now. teal.fm and Pleroma don't get these updates.

### Scrobble Queue

Scrobbles that cannot be sent yet wait in a queue, which is kept when foobar2000 quits. They wait:
- while your Mac is offline
- while a service is unavailable or reports too many requests; sending is tried again after 5 seconds, then at growing intervals of up to 5 minutes
- while a service needs you to sign in again

Plays are not collected for a service that is not connected.

### Stats Panel

The panel shows data from Last.fm only, so it needs a connected Last.fm account. Scrobbling to any service works without it.

The panel has two views. Switch with the first button in its header, or with the arrows that appear at the left and right edges when the pointer is over the panel.

| View | Shows |
|------|-------|
| **Charts** | Your top 10 albums, artists or tracks: Weekly, Monthly or All Time |
| **Tracks** | Your last 10, 30 or 50 scrobbled tracks, with the current track at the top |

The buttons in the header choose the period and type, or the number of tracks. Scroll when the list is taller than the panel.

| Action | Result |
|--------|--------|
| Click a chart item or a track | Open its page on Last.fm |
| Point at a chart item | Show its name and number of plays |
| Click the profile link | Open your Last.fm library for the current chart |
| Click the reload button | Refresh now |

The panel refreshes every 5 minutes while it is visible. In Charts, **Cache chart data for** decides whether a refresh asks Last.fm again. The Tracks list also refreshes about 15 seconds after a scrobble.

### Slideshow

The slideshow button in the header cycles through Recent Tracks, Top Albums, Top Artists and Top Tracks. Right-click the button to set the interval (5 seconds to 1 hour) and which screens are included. Charts keep the selected period, and switching screens yourself restarts the countdown. While the slideshow is on, loaded charts are reused for at least 5 minutes.

### Display Styles

| Style | Description |
|-------|-------------|
| **Default (Grid)** | Pictures in a grid, each with its rank |
| **Playback 2025 (Bubbles)** | Round pictures; the rank appears when you point at one |

The styles apply to the Charts view.

### Footer

The footer shows your listening streak, the number of scrobbles today, the number of queued scrobbles, and the time of the last update.

The streak appears once it is at least 2 days long. "(continue today)" means that you have not scrobbled anything today yet. Counting a long streak takes a while, because each day is checked separately; until it finishes, the number has a plus sign.

### Context Menu

| Item | Action |
|------|--------|
| **Chart Period** | Weekly, Monthly or All Time |
| **Chart Type** | Albums, Artists or Tracks |
| **Display Style** | Grid (Default) or Bubbles (Playback 2025) |
| **Refresh Now** | Load the charts again |
| **Show Stats** | Turn the charts on or off |

## Connecting a Service

1. Open **Preferences > Tools > Last.fm Scrobbler**.
2. Click **Connect...** beside the service.
3. For Last.fm, Libre.fm and other GNU FM servers, your web browser opens: allow access there within 10 minutes. For the others, fill in what the dialog asks for.

The line then shows "Connected as" and your name, with the number of scrobbles sent and queued.

- The checkbox switches a service off without disconnecting it.
- **Disconnect** removes the token or session. If scrobbles are still waiting, you can keep them until you connect again, or delete them.
- **Reconnect...** appears when a service no longer accepts your token. Plays are queued until you reconnect.

You never type your Last.fm password into foobar2000. Tokens and sessions are stored in the macOS Keychain.

If you used an earlier version, your Last.fm account stays connected after the update.

## Configuration

Access settings via **Preferences > Tools > Last.fm Scrobbler**.

### Scrobbling Options

| Setting | Description | Default |
|---------|-------------|---------|
| Enable scrobbling | Send played tracks to the connected services | On |
| Send Now Playing notifications | Show the current track on your profiles | On |
| Only scrobble tracks in Media Library | No effect in this version | Off |
| Scrobble from dynamic sources (radio, etc.) | No effect in this version | On |

The last two are saved but not used yet: tracks are scrobbled the same way whether they are on or off.

### Widget Settings

| Setting | Description | Default |
|---------|-------------|---------|
| Cache chart data for | How long a loaded chart is reused: No caching, or 1 minute to 180 days | 5 minutes |
| Display style | Default (Grid) or Playback 2025 (Bubbles) | Default (Grid) |
| Show listening streak in footer | Streak at the start of the footer | On |
| Use glass background effect | Translucent background | Off |
| Background color | Solid background; disabled when glass is on | Window background |

Loaded charts are kept in memory, so they are always fetched again after a restart.

### Scrobble Queue

The table lists the waiting scrobbles with service, artist, title, album and date. Select one or more and click **Delete Selected** to remove them. Deleted scrobbles are not sent.

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `lastfm_scrobbler` (recommended)
- `Last.fm Scrobbler`
- `lastfm-scrobbler`
- `foo_jl_scrobble`
- `jl_scrobble`
- `scrobbler`

Example layout with the panel beside the playlist:
```
splitter vertical style=thin
  simplaylist
  lastfm_scrobbler
```

Scrobbling works without the panel.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later
- An account with at least one of the services

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_scrobble_mac/CHANGELOG.md)
- [How each service is handled](scrobble-services.md)
- [Build Instructions](../extensions/foo_jl_scrobble_mac/README.md)
