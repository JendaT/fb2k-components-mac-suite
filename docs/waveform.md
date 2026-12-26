# Waveform Seekbar

An interactive waveform display and seekbar for foobar2000 macOS.

## Features

### Complete Waveform Display

Shows the entire track waveform at a glance - not just the current audio buffer. See the full structure of your music including quiet intros, build-ups, and loud sections.

<!-- Screenshot: Waveform overview -->
![Waveform Seekbar Overview](images/waveform-overview-v3.png)

### Interactive Seeking

Click anywhere on the waveform to seek to that position. The playback cursor carries an optional elapsed-time chip.

### Zoom

Pinch on the trackpad, or scroll vertically with the mouse wheel or trackpad, to zoom in on the part under the pointer; scroll horizontally (or hold Shift with a wheel) to pan. Clicking seeks within the zoomed part. **Reset zoom** at the bottom right returns to the whole track, and each new track starts unzoomed.

Zoomed in, the view can follow the playback cursor (Preferences > Zoom, or the cog at the bottom right):

- **Don't follow the cursor** (default): the view stays where you put it.
- **Follow the cursor**: while the cursor is in view, the waveform moves under it and the cursor stays where it is (where it came into view). Panning, zooming or a click with the cursor in view sets that spot. While the cursor is out of view the view stays. With the mixer, a click or a beat jump keeps that spot once the jump is heard, wherever it lands (the view doesn't move before the audio does, and the cursor never leaves the view through a jump).
- **Reset zoom** also switches following off.
- **Keep the cursor centred**: the cursor stays in the middle; at the track's start and end the view shows empty space beyond it, the only mode that does. Panning does nothing, zooming zooms about the cursor.

Zoom can be switched off in Preferences > Zoom. **Fine detail for deep zoom** (off by default) keeps 7-8x finer detail per track, more for long mixes, so zooming goes that much deeper; it is gathered in the same analysis pass. It costs about 1 MB of cache per track (up to 5 MB for long mixes), and fine detail is the first thing dropped when the cache is over its size limit. Tracks analysed before the option was on are analysed again in the background when played; for a stream that means downloading it once more, since its audio is not kept on disk.

### Styles

| Style | Description |
|-------|-------------|
| **Layered** | Each channel mirrored in its own lane on a dBFS axis (one lane in Mono; L up and R down around one centre line in Split): the peak envelope around a momentary (400 ms) loudness body. The gap between them is the crest factor, so compression is visible. The body is tinted by each passage's spectral balance: darker where bass dominates, brighter where highs do. |
| **Two-tone** (default) | Split L/R lanes, linear: peaks at 50 % with an RMS core |
| **Glow** | Peaks fade to the tips, RMS core runs to a hot centre |
| **Heat** | One layer coloured by amplitude, deep to hot |
| **Heat map** (classic) | Each column coloured by its peak, blue → green → yellow → red |
| **Rainbow** (classic) | Hue runs through the rainbow across the track |
| **Solid** (classic) | The theme colour fading from the centre out in steps (Gradient bands: none to 32) |

Every style can show **Stereo** (L and R apart) or **Mono** (both mixed into one). **Split** draws L above and R below one centre line, each at twice the height of a Stereo lane: Layered and Classic up to each channel's peak, Simple with each channel's larger excursion and its core.

### GPU Designs

Settings start with a **Category**. Classic, the default, holds the styles above. The other seven hold 24 animated designs that draw the waveform, the cursor and the background as one picture, computed from the track's own spectrum, harmony, repeats and hits. Every picture below is the same track at the same moment.

Seeking works the same in all of them, as do the hover readout, loudness summary, clip and phrase markers, time ruler and mixer. Zoom, the glass background, the level scale and the played-part settings belong to Classic.

#### Light

Lamps, lasers and lenses, with the cursor as the source of light.

**Canyon Sun**: The cursor is the only sun in a dark canyon, and the waveform is the matter it lights. Light has a speed here, so every kick runs down the strip as a bright front.

![Canyon Sun](images/waveform-designs/canyon-sun.webp)

**Reference Beam**: A laser shines through a slit shaped like the track, and the strip shows the diffracted light. The played part is sharp and bright, the rest soft, and ripples spread from the cursor.

![Reference Beam](images/waveform-designs/reference-beam.webp)

**Branched Flow**: The cursor fires a sheet of light into the music still to come. It splits into branches like a river delta, and the branches follow the coming spectrum.

![Branched Flow](images/waveform-designs/branched-flow.webp)

**Polariscope**: The track presses on a bar of clear resin between two polarisers. The colours are the stress inside it: more fringes mean more level.

![Polariscope](images/waveform-designs/polariscope.webp)

**Light Band**: A lacquer disc is cut from the track and lit by one lamp at the stylus. Diffraction rings cover the played grooves; the uncut lacquer ahead stays black.

![Light Band](images/waveform-designs/light-band.webp)

#### Signal

Instruments that listen: radio, sonar and particle detectors.

**Dedispersion**: The unplayed track is a radio signal that has crossed a galaxy, with every hit smeared into a curve. The cursor swings the curves upright, and behind it the beats stand as clean lines.

![Dedispersion](images/waveform-designs/dedispersion.webp)

**Towfish**: A side-scan sonar survey. The waveform is the black water under the fish, the spectrum is the seabed beside it, and the part ahead is only a chart.

![Towfish](images/waveform-designs/towfish.webp)

**Event Display**: A particle beam crosses a bubble chamber. Every hit is a collision that throws out curling tracks: wide arcs for bass, tight spirals for highs.

![Event Display](images/waveform-designs/event-display.webp)

#### Matter

Fluid, growth and ice that the cursor changes for good.

**Hysteresis**: Black magnetic fluid in the shape of the track. The cursor is a magnet: ahead of it the fluid is a calm mirror, behind it a forest of spikes that stay.

![Hysteresis](images/waveform-designs/hysteresis.webp)

**Plasmodium**: The track is food on a plate and the cursor is the growing edge of a slime mould. Behind it the veins thin out to the ones it needs, and they pulse with the bass.

![Plasmodium](images/waveform-designs/plasmodium.webp)

**Draft**: A sheet of sea ice seen from the side; its depth is the loudness. The cursor breaks it into crystals, and sunlight falls through the rubble behind.

![Draft](images/waveform-designs/draft.webp)

#### Structure

How the track is built: repeats, harmony and form.

**Rhyme Vault**: Every arch joins two moments of the track that sound alike. The cursor lights the arches that lead from the passage playing now.

![Rhyme Vault](images/waveform-designs/rhyme-vault.webp)

**Light Cone**: A landscape of every possible excerpt of the track, short ones at the bottom and long ones at the top, coloured by harmony. The present is a horn that opens upward from the cursor.

![Light Cone](images/waveform-designs/light-cone.webp)

**Ringing the Changes**: The twelve notes of the scale are twelve silk strands that may only swap places with a neighbour. The track becomes a braided rope, and you can watch a key change being plaited.

![Ringing the Changes](images/waveform-designs/changes.webp)

**Slit**: Each pixel column is a slice of a different fractal. The harmony picks which one, so the strip shows the path the music takes through them.

![Slit](images/waveform-designs/slit.webp)

#### Arcade

Particles, falling grains and grass that react to every hit.

**Formation**: The waveform is a docked fleet of bullets. Every hit fires a volley that opens into a turning figure, then drops back in and builds the played wave.

![Formation](images/waveform-designs/formation.webp)

**Assay**: The unplayed track is raw ore. The cursor cuts it into grains that fall and settle in layers: bass at the bottom, mids above, highs on top.

![Assay](images/waveform-designs/assay.webp)

**One Wind**: A meadow where every blade is one moment of the track. Each gust at the cursor also bends the grass in every other passage that sounds like now.

![One Wind](images/waveform-designs/one-wind.webp)

#### Craft

Ink on water and thread on a loom.

**Raked Ink**: The track floats as bands of ink on a marbling bath. The cursor is the stylus, and every hit it passes is pulled through the ink.

![Raked Ink](images/waveform-designs/raked-ink.webp)

**Bar Loom**: The track is folded at its bar length and woven: across is the whole track, down is one bar. A steady kick makes even bands, and a fill shows as a flaw in the cloth.

![Bar Loom](images/waveform-designs/bar-loom.webp)

#### Cosmos

Cosmic architecture made of 3D fractals: the Mandelbulb and its relatives.

**Basilica**: One long temple in open space, grown from Mandelbulbs. Its domes stand on the loudest passages, and lamps on slender spires mark the peaks. Moonlit stone waits ahead; behind the cursor, a star inside a living bulb, warm light burns in every window.

![Basilica](images/waveform-designs/basilica.webp)

**Hollow Moon**: A moon hollowed out by the track: rows of ribbed vaults hung with fractal rosettes, and the opening they leave is the waveform. The cursor ignites a nebula in the colours of the harmony, and kicks run away from you through the arches.

![Hollow Moon](images/waveform-designs/hollow-moon.webp)

**Shipyard**: A ship as long as the song, still in its dock: bare steel truss ahead of the cursor, a plated and lit hull behind it. Welders at the cursor throw sparks on every hit, and the windows show the spectrum.

![Shipyard](images/waveform-designs/shipyard.webp)

**Daybreak**: A city of fractal towers on a planet, seen from low orbit; its skyline is the loudness. The cursor is the sunrise: behind it daylight and long shadows, ahead a night lit by windows in step with the spectrum.

![Daybreak](images/waveform-designs/daybreak.webp)

#### Settings of a design

![Settings of the Draft design: category, design, quality and sliders](images/waveform-settings-designs.png)

- **Quality**: High (the default) draws about 60 frames a second at the screen's full resolution. Normal draws half as many frames at a slightly lower resolution, to save energy. It applies to all designs.
- **Sliders**: each design has its own, eight at most, and a **Reset to Defaults** button. Changes show at once.

#### Good to know

- The designs need more analysis than Classic. A new track gets it in the same pass as its waveform; a track whose waveform is already cached is read once more in the background. It is cached beside the waveform, about 1-2 MB a track. Nothing extra is analysed while Classic is chosen.
- Classic is drawn instead for live streams, on a Mac without Metal, and when a design fails to draw.
- A design stops drawing while paused, once it has settled, and while its window is hidden. Ten seconds after it goes out of use its memory is freed.
- The designs need more energy than Classic, and some more than others.

### Controls (the cog)

Hovering the waveform shows a cog at the bottom right. Its menu picks the controls (also in Preferences > Overlays, "Controls on hover") and the zoom's follow mode:

- **No controls** (default): only the cog; clicks seek.
- **Mixer**: beat jumps and loops (below); needs BPM Analyzer.
- **Analytics**: the hover readout and the loudness summary, as their preferences set them.

### Loudness Analysis

Each track is analysed once and cached: BS.1770-4 integrated loudness, EBU Tech 3342 loudness range, 4x oversampled true peak, PLR, clip runs, per-moment short-term loudness, correlation and Lo/Mid/Hi energy. The readout and the summary show with the **Analytics** controls.

- **Readout on hover**: time, LUFS-S, peak, crest, correlation and band split under the mouse; next to the mouse, top right, or bottom right above the summary
- **Loudness summary**: `I −12.4 LUFS  LRA 15.9 LU  TP +0.4 dBTP  PLR 12.8  17 clips` (off, on hover or always)
- **Clip markers**: red ticks on the top edge where the audio hits full scale (0 dBFS) for 3+ samples in a row, i.e. clipping in the master; adjustable brightness

### Phrase Markers

With [BPM Analyzer](bpm.md) installed (it finds each track's beat grid), a hairline every 16 or 32 beats, where the music's phrases start. Off by default.

| Marker | Meaning |
|--------|---------|
| Quiet line | Locked: the beats sit on the grid (within 10 ms) |
| Amber line + bottom tick | Drifting: 10-25 ms off, or fewer of the beats heard on the grid (a beat the music leaves out, as in a sparse build-up, does not count against it) |
| Red line + bottom tick | Broken: the music has left the grid here |
| Dashed, dim | No pulse: no beat to judge by (intro, breakdown) |
| Triangle on the top edge | A new grid begins: a tempo change or an edit |

- **Follow tempo changes** (on by default): after a new grid the markers move to it, on its own tempo, and count phrases from there; off keeps them on the track's main grid. Beat-synced cursor effects follow the same grid.
- Hovering a marker adds a line to the readout (`Phrase 12 · bar 45 · +18 ms`, `New grid · 141.64 BPM`); the summary shows the grid tempo and the share of Locked phrases. Markers thin out (every 64, 128 beats...) where they would crowd, and say so in the readout.
- Without BPM Analyzer (or with one older than 0.1.0) the settings are greyed out and offer **Install BPM Analyzer...**: it looks up the newest BPM Analyzer release on GitHub, shows its version, size and where it will go, and on confirmation downloads it, checks it against the release's SHA-256 checksum, installs it to `user-components/foo_jl_bpm` and offers a restart. After the restart the phrase markers are switched on and the preferences reopen. Nothing is downloaded without the click.

### Beat Jumps and Loops

With the **Mixer** controls (the cog; needs BPM Analyzer), the bottom bar shows on hover:

| Control | Does |
|---------|------|
| `‹32` `‹16` / `16›` `32›` | Jump 16 or 32 beats back or on (with Option while looping: move the whole loop) |
| `‹` `4▾` `›` | Jump the chosen size back or on; the menu sets the size (1 to 32 beats) for these and the loop |
| `Snap` | On (the default; lit in the system accent colour): clicks go to the nearest beat, and hovering shows it. Off: clicks go exactly where clicked |
| `Loop` | Loop that many beats from the beat behind the cursor, or from a 16-beat phrase start near it; click again to stop |

In a narrow view the bar leaves out `‹32` and `32›` first, then shows the cog alone. A click in the bar between its groups does nothing.

- Jumps keep the playback position's place within its beat, count beats on the grid that holds there (following a new grid when Follow tempo changes is on), stop at the start going back and do nothing when they would reach the end.
- **Snap**: a click or a drag on the waveform goes to the beat nearest the mouse, at any distance and zoom, and jumps there at once in time with what plays: it lands at the same place within its beat as what was playing, so at most half a beat from the beat (snap with quantize, as on a DJ deck). Across a tempo change it lands on the beats of the grid at the click. A click on the loop's end beat (or past it) lands past the loop and plays on. Hovering the waveform shows that beat as a line with its time to the hundredth of a second; zoomed out, the beats are a few points apart. A drag that stays nearest one beat does not jump again. Snap is remembered and shared by every seekbar.
- **Trusted sections**: beats, jumps, loops, the phrase starts loops catch and beat-synced effects follow a grid section only where it fits its own bars (at least 8 bars with a beat land within 15 ms of the grid with 3 in 4 of their heard beats matched, half or more of the bars judged) and runs at 0.45-2.25x the main grid's tempo (a section at 3x is a triple of the beat, not a tempo change). Elsewhere they use the track's main grid. Phrase markers still show every section as BPM Analyzer stored it.
- **Phrase starts**: asked for up to 4 beats after a 16-beat phrase start (16 and 32-beat loops; 2 for 8, 1 for shorter) or a beat before it, the loop starts on the phrase. Where a grid section starts, that counts as a phrase start only if the tempo or the beat changes there; where the main grid's beats carry on, it is mid-phrase.
- A new loop forms around what plays, without a jump back to its first beat (that would break the beat): playback wraps at its end, on the beat. It is drawn in green. It **stays set until the Loop button switches it off** (or a new track starts): a click or jump outside it plays from there; playback before it runs into it and loops again; past it, playback plays on and the loop waits. **Option** with a jump button, or **Option-drag** on the waveform (applied on release), moves the whole loop by whole beats. A new size keeps its start.
- A narrower size applies at once: playback past the new end goes back into the loop, as far in as it was past a multiple of the new length (bar 5 of 8, narrowed to 4: bar 1). A wider one plays on past the old end in the same pass.
- **Keeping the beat**: jumps count from what plays when the DSP takes them, so the beat holds however late that is; clicks with Snap jump in phase (above). The DSP measures the place in the beat at the frame where the new audio starts and crossfades with both streams running, so a jump it holds adds no delay. A jump it doesn't hold becomes a seek: a short silence, landing where the beat would be once it is heard. The seekbar measures that gap on its own seeks (the timing line in the console shows it) and adds it. Those seeks (not a drag's) start 32 beats and 1 s before their target (at most 30 s, never before the track's start) and the DSP plays from the target, keeping the audio before it, so a jump back right after a seek plays without another one; the cursor shows the target. The cost: that audio is decoded before the first sound, which adds to the silence (from a network share by an unknown amount; the timing line shows the last pre-roll's own time).
- **Without a gap or a click**: choosing the Mixer adds a "Beat loop (Waveform Seekbar)" DSP first in the playback chain (Preferences > Playback > DSP; leaving the Mixer removes it). It keeps the track's last 40 s and the audio decoded ahead; loops, new sizes, loop moves and jumps are splices inside that audio with a 5 ms crossfade, not seeks (every seek flushes foobar2000's output, which is a gap). A jump beyond that audio still seeks; while the mouse is over the seekbar the decoder runs up to 2 minutes ahead (less towards the track's end, below). Until the next track is heard, jumps, clicks and loop changes still play from the current track's audio, even when the decoder has already moved on to the next track.
- **Decode-ahead reserve**: while the mixer has the track's beat grid, the DSP also keeps 32 beats and 2 s (at least 20 s) decoded ahead with the mouse elsewhere, so a 16 or 32-beat jump forward plays without a seek. It builds a second after each seek or track change, at eight times the decoder's pace (16 beats about a second after a seek); the same pace while the mouse is over the seekbar. That needs the source to deliver eight times real time for a few seconds (more CPU for decoding meanwhile; from a slow share the output can run dry while it gets ahead). Towards the track's end the audio decoded ahead (the reserve, and the run-ahead while the mouse is over the seekbar outside a loop) stays under half of what is left before the last 20 s: it shrinks from about a minute before the end and is gone 20 s before it, so the change to the next track happens live, as without the DSP. Streams and tracks without a grid play straight through, and get no short steps on hover either. The seekbar renews the reserve and the mouse-over short steps at every position update; when it closes or stops updating (paused, stopped, hidden), the DSP drops both within a second and foobar2000's low-latency hint goes (with two seekbars, each one's mouse-over counts).
- **Trade-off of the reserve**: while audio is held ahead, foobar2000's own time display and other components that read the playback position rely on foobar2000 allowing for the latency the DSP reports, as it already does while the mouse is over the seekbar (up to 2 minutes); untested. Likewise after a seek with a pre-roll: foobar2000 seeks to the earlier time, and its display shows the target only if it allows for that latency. The seekbar's cursor follows what plays either way.
- **Console**: a jump, click or loop that still has to seek says so once: `Mixer: jump target 182.41 s not in the DSP's audio (it holds 140.02-181.95 s); seeking, which does not keep the beat`, or `(it has no track time yet)` right after a seek. A drag's seeks are not listed.
- **Delay**: a change is heard after foobar2000's output buffer and the audio the DSP has already handed on (30 ms steps while the mouse is over the seekbar, at most an eighth of the decoder's block so it runs ahead at eight times its pace even with short blocks, such as MP3's 26 ms). While the mixer is on, the seekbar sets that buffer to 100 ms (Preferences > Overlays, "Output buffer with the mixer": Unchanged, 50-200 ms) and puts your own back when the mixer goes off, or at the next launch if foobar2000 quit in between; playback restarts once at each switch. While the mouse is over the seekbar the DSP also sends short steps (otherwise 1 s steps keep the decoder from running far ahead; after 300 s of decoded audio waiting, a loop ends). The console says once how long a change takes.
- While the DSP plays from its buffer (a loop, or after a jump back until it catches up), foobar2000's own time display may lag or stand still; the seekbar's cursor follows what plays. Without the DSP in the chain, loops run by seeking, with a short gap at each start.

### Scales

Optional time ruler under the waveform and a dB gutter on the right.

### Played Part

The part already played can be dimmed (default 25 %), with a cursor effect at its edge: None (default), Gradient, Glow (a bloom centred on the cursor line, pulsing), Scanline, Pulse or Shimmer. The animated ones can follow the track's beat grid (from BPM Analyzer) or its BPM tag. A saved Trail effect (removed) shows as Gradient.

Experimental effects, drawn only near the cursor:

- **Particles**: sparks burst off the waveform's edge at the cursor, more and further where the track is louder (sudden rises count most), so they fall on the beat by themselves. Not tied to BPM sync.
- **Firewall**: flames stand on the cursor, leaning back as it moves, and the played part keeps burning behind it as a row of fires, each as tall as the track is loud at its spot, settling lower and redder further back.
- **Earthcrusher**: the cursor is a jagged, glowing fissure; the 20-40 pt of waveform just behind it are scorched and cracked into plates, fading further back, with embers in the freshest cracks and clods thrown up on loud beats. Its colours are the waveform's own: burnt shades of the wave colour and a bright fissure in its hue.

Firewall and Earthcrusher draw their own cursor; Firewall keeps its fire colours in every theme.

### Waveform Caching

SQLite-based cache stores analyzed waveforms for instant loading:
- SHA-256 hash keys for reliable file identification
- Configurable cache size (default: 2GB)
- Automatic LRU eviction when limit reached
- WAL mode for concurrent access
- **Clear Missing Files** (Preferences > Cache) removes only the entries of local files that no longer exist; streams, archive members and files on a volume that is not mounted are kept

### Colours

Theme presets shared with Spectrum Analyzer (P31 / P3 / P4 / P7 phosphors, Nord, Dracula, ...) or custom light / dark colours. Darker and brighter shades for gradients are derived from the theme in OKLCH.

### Light and Dark

Each theme has a light and a dark pair of wave and background colours, used by every style. **Use** picks the pair: System (the default) follows foobar2000's light or dark appearance; Light mode or Dark mode keeps one pair whatever the appearance.

### Retina Display

Crisp rendering on high-DPI displays using native `backingScaleFactor`.

## Configuration

Access settings via **Preferences > Display > Waveform Seekbar**

<!-- Screenshot: Settings panel -->
![Waveform Settings](images/waveform-settings-v3.png)

### Available Settings

| Card | Setting | Default |
|------|---------|---------|
| Category | Classic, or a category of GPU designs with its Design, Quality and sliders | Classic; High |
| Appearance | Style, Body tint, Gradient bands, Channels, Colours, Use, Glass background | Two-tone, off, 8, Stereo, P4 white, System, off |
| Scales | Time ruler, Level scale | off, on |
| Overlays | Text size, Readout on hover, Elapsed time on the cursor, Loudness summary, Clip markers | 14 pt, on, off, on hover, on (67 %) |
| Overlays | Phrase markers (every 32 or 16 beats, Colour grid breaks, Follow tempo changes) | off (32, on, on) |
| Played part | Shade played portion, Dimming, Cursor effect, Sync animations to track BPM | on, 25 %, None, off |
| Cache | Max size, Keep for | 2048 MB, 180 days |

### Cache Location

Waveform data is cached at:
```
~/Library/foobar2000-v2/waveform_cache/waveforms.db
```

## Layout Editor

Right-click the seekbar for **Lock Width** and **Lock Height**. With **Locked size follows the screen** (Preferences > Appearance, on by default) a locked size is kept as a share of the screen, so it stays in proportion when the window moves to another display or the resolution changes; off keeps it in points.

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `waveform-seekbar` (recommended)
- `Waveform Seekbar`
- `waveform_seekbar`
- `foo_jl_wave_seekbar`

Example layout:
```
splitter horizontal style=thin
  waveform-seekbar
  simplaylist
```

## Technical Details

### Audio Analysis

- One decode pass per track in the background (Grand Central Dispatch), cancelled on track change
- Fine blocks (~900-1000 frames) of sample min/max/RMS and 100 ms hops of K-weighted power, band power and L*R
- Loudness, true peak and clips cover every channel (BS.1770 weights: surround 1.41, no LFE); the first two are drawn
- Long local tracks decoded in parallel segments on the foobar2000 CPU thread pool
- Per-column values are aggregated from the cached blocks, so resizing never re-decodes

### Rendering

- Core Graphics: layers cached as alpha masks per track and size, coloured per theme
- Frames redraw only the played boundary, cursor and overlays (60 FPS timer)
- GPU designs: Metal, in a layer below the overlays; see [GPU-RENDERERS.md](../extensions/foo_jl_wave_seekbar_mac/docs/GPU-RENDERERS.md)

### Mixer DSP

- foobar2000 creates a new DSP instance for a track started by hand. The view tells the DSP's seeks apart by a count that is unique in the process and never 0 (0 meant "no DSP"): a count per instance starting at 0 left the mixer off at such a track until the first seek
- The cursor's clock (a visualisation stream) and the low-latency hint are released in `initquit::on_quit`: a global still holding one at exit throws `exception_service_not_found` and aborts foobar2000

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_wave_seekbar_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_wave_seekbar_mac/README.md)
