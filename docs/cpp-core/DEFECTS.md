# Defects found during the extraction

Each one is moved as it is, with a test that records it where the last column names one. Fixing is the user's decision, in commits of its own. The maps in `map/` list more that nobody has met again yet.

**First to decide:** the four marked with a star. They lose data, end the player, or are probably audible.

## Loses data, crashes or hangs

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| * Scrobble | `ScrobblePolicy.h`, called by `ScrobbleService` `handleScrobbleError` | An error that isn't Last.fm's own, such as no connection or a reply that isn't JSON, gives Drop: scrobbles made offline are marked as sent and lost | `core/scrobble/tests/ScrobblePolicyTests.cpp` (the rule) |
| * Effects DSP | stretch effects, SoundTouch's asserts | They end the player: exactly 16 channels; rate below -100 %; stereo tempo shift in chunks of 1 or 31 frames (arm64) | `StretchStopTests` |
| * Effects DSP | phaser | Each stage amplifies: at the default settings the output grows without limit and becomes NaN after about 50 frames | reference output |
| * Waveform Seekbar | `WaveformCache::initialize` | Calls `close()` with `m_mutex` held, which `close()` locks again: a deadlock if creating the tables fails | reading only |
| Effects DSP | stretch effects | The first chunk throws above 192 kHz or at 17 or more channels, even at amount 0 | recorded |
| Effects DSP | stretch effects | After a refused rate that comes with another channel count, the library keeps the old count and reads past the input | recorded in part |
| Effects DSP | SoundTouch `FIFOSampleBuffer::setChannels` | Keeps the read position: a switch to more channels can read past the buffer | recorded |
| Effects DSP | rate of exactly -100 % | Loops or writes out of bounds, by the map. Not run | - |
| Tidal | `parseURL` | Never returns for a web link with a malformed escape (`https://tidal.com/browse/track/%FF`) | recorded |
| Tidal | response parsing | A null, array or object as a count raises an exception; a count above 2^63 becomes negative | recorded |
| Tidal | `FlacFromFmp4` | A 64-bit box length isn't checked for overflow, so parsing can jump backwards | recorded |
| Cloud Streamer | `MixcloudParser`, `YtDlpParser` formats, `MetadataCache` | `"data": null`, a `format_id` that isn't text, wrong types in the cache file, or a tag that isn't UTF-8 raise an exception | `Tests/` of the component |
| Biography | `LastFmParsing.mm` | `null` or a wrong type in several fields raises an exception | `requests.json` |
| Waveform Seekbar | `requestWaveform` | Calls listeners with `m_pendingMutex` held in its second cache check | reading only |
| Waveform Seekbar | cache open | When `sqlite3_open_v2` fails, the handle is dropped without `sqlite3_close` | reading only |

## Wrong sound, picture or behaviour

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Effects DSP | `BiquadFilter`, first-order lowpass and highpass | `a1` has the wrong sign on `cos(w0)`. At 1 kHz and 44.1 kHz the lowpass passes 0 Hz at 0.125 instead of 1, the highpass the top of the band at 1.99 instead of 1 | `core/effects_dsp/tests/BiquadFilterTests.cpp` |
| Effects DSP | echo | Flush clears half of the buffer, so delays up to 2.5 s repeat old audio after a seek | recorded |
| Effects DSP | IIR, WahWah | Unstable above half the sample rate | recorded |
| Effects DSP | tag overrides `pitch_amt`, `tempo_amt`, `pbrate_amt` | Never apply: nothing calls `on_new_track` | reading only |
| Effects DSP | stretch effects | The tail of a stream isn't played at the end | the map |
| Playback Controls | `VolumeModel::toggleMute` | The button knows only the volume of its own last mute. If the player was silenced another way, unmuting sends 0 dB (full volume) or an old value | `VolumeModelTests.cpp` |
| Playback Controls | `ButtonOrder::move` | A drop in the compact view saves the order without Stop and track info; both are then missing in the full view | `ButtonOrderTests.cpp` |
| Playback Controls | `ClassicLayout` | Edit mode mixes view and row coordinates: drop line and presses are 8 points off | `ClassicLayoutTests.cpp` |
| Queue Manager | `StopAfterQueuePolicy::onQueueAdvancedToEmpty` | Doesn't know whether Stop After Current was already set, so a later refill or skip can clear a flag the user had set | in part; needs a look in the app |
| Level Meter | `MeterRenderer.mm`, Theme face with glass | The face turns opaque black in light appearance too | `preview.sh --check` |
| Level Meter | `MeterRenderer.mm`, LED segments with glass | The gaps between segments are opaque black instead of clear | `preview.sh --check` |
| Vectorscope | `updateColorMode` | A stored `color_mode` above 2 draws the dark colours, but the panel's appearance stays the system's | `ScopeReferenceTests.mm` |
| Vectorscope | preferences | An unknown `correlation_position` draws the meter at the bottom, while the page shows Auto | drawing only |
| Spectrogram | `SpectrogramEngine.cpp` | One NaN sample makes all levels NaN in each column that hears it | `SpectrogramEngineTests.cpp` |
| Spectrogram | `SpectrogramColormaps.h` | A stored map number of 23 or more draws Inferno but reads its sRGB numbers as Display P3 | `SpectrogramColormapsTests.cpp` |
| Spectrogram | `SpectrogramEngine.cpp`, `configure` | A lowest frequency below 5 Hz is raised to 5 in the picture but not on the axis | `SpectrogramEngineTests.cpp` |
| Biography | `panelLayout` | If the panel is lower than its bar and pictures together, the text covers both | `LayoutTests.cpp` |
| Biography | `ArtistGalleryView.mm` | Thumbnails out of view never load, and a late one lands in the next artist's strip | `ViewLayoutTests.mm` |
| Biography | `LightboxWindowController.mm` | The window can't become key, so arrow keys and Escape shouldn't reach it | `ViewLayoutTests.mm` |
| Biography | `AudioDbClient`, `WikipediaBioClient` | `&` in an artist's name and `/` in a title aren't escaped | `requests.json` |
| Biography | `LastFmParsing.mm` | Text that holds only markup becomes an empty biography, so the summary isn't shown | `requests.json` |
| Cloud Streamer | `buildTracklistQuery` | `"` and `\` in user or slug aren't escaped | `MixcloudParserTests.mm` |
| Cloud Streamer | `isValidYtDlpBinary` | The allowed folders are a text prefix: `/opt/homebrew/bin/../../../usr/bin/true` passes | `YtDlpWrapperTests.mm` |
| Cloud Streamer | CUE sheet | A negative start time gives `0-1:0-1:0-37` | `CueSheetTests.cpp` |
| Waveform Seekbar | position timer | A view that disappears and returns during playback may not restart it | the map |
| Waveform Seekbar | `getDatabasePath` | Cuts `file://` without decoding percent escapes | reading only |

## Odd input, small effect

| Component | What happens |
|---|---|
| Tidal | `parseURL` accepts foreign hosts that end in `tidal.com`; an encoded NUL cuts a track id; `1%2F2` gives id 1 |
| Tidal | File names: `/` stays when a combining mark follows; the 180-unit cap can split a surrogate pair; `"a. ."` ends in a dot |
| Tidal | An ISRC with a trailing newline is accepted; `12024-01-01` reads as 2024; a stored quality outside 0 to 4 goes through; the sign-in check and the 403 fallback ignore the error's domain; the rate limiter follows the wall clock |
| SimPlaylist | `decodeScrollAnchor` accepts UTF-16 and keeps the first of equal JSON keys; File Info cuts gain and peak texts after 31 characters; the cover guard doesn't resolve `..` on the Mac |
| Intake | JSON: 2^63 reads as -2^63; `-1e400` as -infinity; a leading U+FEFF is dropped; UTF-16 and trailing commas are accepted |
| Intake | A path that isn't UTF-8 makes invalid JSON in `setupSpecJson`; an id that isn't UTF-8 becomes empty in `formatRunFile` |
| Plorg, Intake | A lone byte A9 counts as U+FFFD, any other stray byte leaves the text raw; a leading U+FEFF is dropped before folding |

## Tests

| Component | What happens |
|---|---|
| Album Art | `testFetchesDrainAtQuit`: 20 fake fetches spin on a queue that runs 18 at once here. Under load the abort block gets no thread and the test fails. Old and new gate alike |
