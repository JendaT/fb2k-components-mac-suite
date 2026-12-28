# Spectrum Analyzer

A real-time spectrum analyzer UI element for foobar2000 macOS. Contributed by [Scannou](https://github.com/Scannou).

## Features

### Real-Time FFT Bars

Frequency bars driven by PCM from the core `visualisation_manager` stream, updated once per display frame. The component runs its own FFT (Apple vDSP, Hann or Blackman-Harris window) and maps it into a configurable number of bars over a dB window set by Top and Range (default 0 dB to -90 dB). A full-scale sine reads 0 dB. Both windows' far sidelobes fall away fast, so steep roll-offs (e.g. a CD master's cut-off just below 20 kHz) show as a cliff instead of a leakage floor; the core's own spectrum uses a Gauss window, which leaves a floor only 45-70 dB below the music.

At the low end, where several log-scale bands fall inside a single FFT bin, each band is sampled at its centre frequency, interpolated in dB along a monotone cubic through the neighbouring bins (Steffen's tangents), instead of reading the same bin as flat steps. The cubic rounds the corners the coarse bin spacing of the bass would otherwise show, and never overshoots a bin's level.

### Filter Bank

**Analysis: Filter bank** measures the spectrum the way hardware real-time analysers do (RME's DIGICheck and ADI-2 analysers use this method too): the audio runs through one band-pass filter per band, and each band's level is the RMS of its filter's output. **Bands** sets the band width: 1 octave (10 bands), 1/3 octave (31), 1/6 octave (60) or 1/12 octave (120) over 20 Hz-20 kHz, centred per IEC 61260-1 (base 10). A full-scale sine at a band centre reads 0 dB, as in FFT mode, so Top, Range and the dB scale work the same. FFT stays the default.

It differs from the FFT, even from the **RTA, 1/3 octave** preset (FFT 8192, averaged over 1/3 octave), because one FFT window serves all frequencies. At 44.1 kHz, 8192 points is a 186 ms window with 5.4 Hz bins. The 25 Hz band (22.4-28.2 Hz) is narrower than the Blackman-Harris main lobe (about 43 Hz), so the 20-50 Hz bands share energy, while the 10 kHz band reacts as slowly as the 25 Hz band. A filter bank gives each band its own trade-off: the 25 Hz band (1/3 octave) is 5.8 Hz wide and settles in about 0.4 s, the 10 kHz band in about 1 ms. A 25 Hz tone lights its own bar, with its neighbours about 18 dB lower.

- **Bars**: one bar per band, labelled with the band's nominal frequency at 1 and 1/3 octave (31.5, 63, 125 ... 12k5, 16k, 20k) and with its centre at 1/6 and 1/12 octave. The axis is logarithmic and runs from the first band's lower edge to the last band's upper edge, so **Bars** and **Frequency scale** do not apply and are hidden
- **Curve**: a smooth curve through the band levels, at the panel's resolution, on the chosen frequency scale and range. **Curve detail** does not apply (the bands are fractional-octave already) and is hidden, as are **FFT size** and **Window**
- **Range**: the bands whose centre lies within Lowest and Highest frequency, with 2% to spare so the "20 Hz" band (19.95 Hz) is kept. At 44.1 kHz the 20 kHz band's upper edge is held at 0.95 x Nyquist; at 32 kHz the 16 kHz and 20 kHz bands have no filter and read zero, keeping their place
- **Pink noise reads flat**, since each band sums the power over the same fraction of an octave. In FFT mode pink noise falls 3 dB per octave, which a Slope makes up for; the **Filter bank, 1/3 octave** preset sets Slope to 0
- **CPU**: every sample runs through every filter, so the cost grows with the band count and the sample rate; 1/6 and 1/12 octave show "More CPU on hi-res audio" in Preferences. Measured times are under [Filter Bank Analysis](#filter-bank-analysis)
- RMS average, attack / decay, Peak smoothing, shadow, peaks, Mid + side and Slope work as in FFT mode

### Draw Modes

| Mode | Description |
|------|-------------|
| **Bars** | Discrete frequency bars with configurable gap and fill style |
| **Curve** | Smooth curve spanning the full plot width, in one of four curve styles; always drawn at full resolution (one point per point of panel width, up to 2048), so the Bars setting does not apply. **Curve detail** sets how much of the FFT's detail it shows. The live curve is the strong line; the peak line is a thinner, fainter line in the same colour, and a small **Live / Peak hold** legend names them (**Show legend** hides it) |

**Curve detail** (Curve mode only) sets how much of the FFT's detail the curve shows. **Full** (the default) draws every FFT bin. **1/24** (close to studio analyzers), **1/12**, **1/6** or **1/3 octave** averages the signal power over that fraction of an octave around each point (fractional-octave smoothing, as measurement analyzers offer), for a calmer curve with less detail; the peak and side lines follow it. At the low end, where the window is narrower than an FFT bin, the curve keeps reading the bins directly and blends into the average as the window widens.

The curve uses monotone cubic interpolation (Steffen), so it never overshoots between bands: peaks stay where the data puts them and the curve stays inside the 0..1 range.

![Spectrum Analyzer in bars mode](images/spectrum-bars.png)

### Curve Styles

Curve mode can be drawn four ways:

| Style | Description |
|-------|-------------|
| **Filled** | Stroked line over a gradient-filled area |
| **Line** | Stroked line only |
| **Color bars** | Stripes over the full height of the plot, more opaque where a frequency is louder; no line |
| **Line + color bars** | Stroked line, with the stripes filling only the area under it |

Color bars use the theme colour, with each stripe's strength following the square of its level (as on MiniMeters), so dominant frequencies stand out at a glance while mid-level bands stay visible. **Color bar brightness** sets how strong the loudest stripe gets. The shadow fill is not drawn in the two color-bar styles, and the peak line is not drawn in **Color bars**.

Filled:

![Spectrum Analyzer in curve mode, filled style](images/spectrum-overview.png)

Line + color bars:

![Spectrum Analyzer in curve mode with color bars](images/spectrum-curve.png)

### Frequency Scales

| Scale | Description |
|-------|-------------|
| **Logarithmic** | Equal width per octave |
| **Linear** | Equal width per Hz |
| **Logarithmic (compact bass)** | `log10(1 + f/50)`: logarithmic in the highs and close to linear below about 50 Hz, so the bottom octaves take far less width than on a pure log axis |

Bars, gridlines, labels and the frequency readout all follow the selected scale.

### Smoothing Modes

| Mode | Description |
|------|-------------|
| **Attack / decay** | Fast rise and slower fall, applied to the displayed dB value |
| **RMS average** | Running average of signal power per FFT bin; levels rise and fall at one even rate, like a real-time analyzer |
| **Peak** | Levels rise at once and fall in a straight line at the **Release** rate (3-60 dB/s, default 20), like a hardware analyzer |

In **RMS average** an **Averaging time** slider (0-500 ms, in 5 ms steps) takes the place of Smoothing, and in **Peak** a **Release** slider does. Each mode keeps its own value, so switching modes does not carry an amount over that means something else in the other mode. Settings from 0.3.0, where RMS used the shared Smoothing value at 2 ms per step, carry over until the slider is moved.

### Spectral Slope

**Slope** tilts the displayed spectrum around 1 kHz by 0 to 6 dB per octave, so high frequencies read higher and bass lower. Music usually falls off towards the highs; a slope flattens the display so detail there is easier to see. The dB scale then shows sloped levels, not true ones.

### Level Range

The display shows a fixed dB window, as pro analyzers do: there is no auto gain, so a level always sits at the same height. **Top** sets the level at the top of the display (0 to -60 dB); lower it to fill the height with quiet music. **Range** sets the span down to the bottom: 50, 60, 80, 90 or 120 dB. The dB scale follows both, with a guide every 10 dB (every 20 dB at 120 dB range).

### Full Screen

Double-click the panel, or right-click and choose **Full Screen**, to open the spectrum in its own full-screen Space on the same display. It uses the same settings as the panel. Leave with Esc, a double-click, or **Exit Full Screen** in the context menu. The panel pauses while it is fully covered.

### Orientation

Horizontal (frequency along X, magnitude grows up) or vertical (frequency along Y, magnitude grows sideways). The dB scale and frequency axis follow the orientation.

### Three-Layer Dynamics

Each bar has three layers that rise instantly and fall at different rates:

| Layer | Behavior |
|-------|----------|
| **Bar** | Current level, smoothed by the selected smoothing mode |
| **Shadow** | Dim fill behind the bar that eases down at a steady medium rate; in RMS average and Peak its fall is scaled to the curve's own fall rate, so it always trails the curve |
| **Peak** | Thin cap that holds for a configurable time, then falls at a steady dB/s rate |

The peak line is the highest of every recent level, each held for the hold time and then falling at the peak fall rate. A level that arrives during another's hold is kept, not forgotten, so neighbouring bands fall together and the line stays as smooth across frequency as the curve.

**Hold peaks until clicked** keeps the peak line at the highest level so far, e.g. over a whole song, instead of letting it fall; it stays while playback is stopped and while the panel is hidden. A plain click on the panel, or **Reset Peaks** in the context menu, starts the peaks again from the current levels (also with the option off). So does a change of the level range, the slope, the frequency range or what is analysed.

### Channels

**Channels** picks what the spectrum is of:

| Channels | Shows |
|----------|-------|
| **Mono** | The channel average, (L + R) / 2 |
| **Mid + side** | Mono, plus the side channel, (L - R) / 2, as a second line in the bar color's complementary hue. Mono content leaves the side line at the bottom; wide content brings it up towards the mid curve |
| **Left** / **Right** | One channel; a mono source shows its only channel in both |
| **Louder of L / R** | Both channels analysed, and at each frequency the louder one shown, so a sound panned hard to one side reads its full level, where Mono shows it 6 dB lower |

By default the curve uses RMS averaging at 255 ms (falling up to about 17 dB/s), and the peak line holds for 920 ms and then falls 12 dB/s. For reference, real-time analyzers commonly use the IEC 61672 "Fast" time weighting (125 ms, up to about 35 dB/s), and digital peak meters return 20 dB in 1.7 s (about 12 dB/s, IEC 60268-18). The curve shows what is playing now; the peak line above it shows how loud each band just was. Peak fall settings from 0.3.0 (a 0-100 accelerating speed) convert to the steady rate that covers the first 20 dB in the same time.

### Bar Styles

| Style | Description |
|-------|-------------|
| **Solid** | Single bar color |
| **Gradient** | Vertical gradient from a darkened to a lightened bar color |
| **Spectrum** | Hue mapped across frequency (low to high) |

**LED segments** (Bars mode) cuts the bars into 4 pt segments with a 1 pt dark gap, lights whole segments only, and leaves the unlit ones glowing faintly up to the top, like a hardware analyzer; peak caps land on segment edges. Every bar style works with it. LED bars have an **Afterglow** instead of the shadow: a segment the level has left glows at about a third of full brightness and fades out over 0.25, 0.5 (the default) or 1 s, or not at all with Off. Shadow fill and Shadow fall are disabled while LED segments are on.

### Grid

- **dB scale**: guide lines every 10 dB (20 dB at 120 dB range), labelled with numbers only (the top line names the unit), positioned against the same Top / Range window the bars use; the top label always stays whole, sitting just below the top line
- **Frequency axis**: on both logarithmic scales, gridlines at 1..9 x 10^n Hz; decades (100 Hz, 1 kHz, 10 kHz) are drawn at 70% of the grid opacity, the lines between at 45%. Labels go to decades first, then 2x and 5x, then 3x, 4x, 6x and 8x (20 30 40 50 60 80 100 200 ...), each only where it clears its neighbours; decades are bolder and brighter, in a monospaced font; the linear scale uses round steps
- **Labels** take the background colour blended 62% towards white (or black on light backgrounds), decade labels 92%, so they stay readable with a theme's deliberately dim grid; dB labels that would overlap in a short panel are left out, their lines stay
- **Per-bar labels**: in Bars mode each bar is labelled with its centre frequency, on one or two staggered rows depending on density
- Both auto-hide when the view is too small; color and opacity are configurable (0% hides the grid)
- **Floor**: in Curve mode a line (live, peak or side) is not drawn where it lies on the floor: it meets the bottom and stops, so silence, a stopped player or a track without highs leaves only the grid there

### Color Themes

Fourteen presets stamp level, background, and grid colors for both light and dark appearance at once. Four are named after CRT phosphors, one colour each with a near-black background tinted towards it and a pale grid: P31 green, P3 amber (the default), P4 white and P7 blue. They are listed first; the others are Default (Blue), Classic (Green), Nord, Dracula, Gruvbox, Solarized, Tokyo Night, Catppuccin, Monokai and Sunset. Editing any color well switches the theme selector to Custom.

### Glass Background

Optional translucent behind-window blur instead of a solid background color (same effect as SimPlaylist and Waveform Seekbar).

### Frequency Readout

Hover over the plot to read the spectrum under the mouse: a dashed crosshair through the live curve, a dot on it, and a box with the frequency, the nearest note with its offset in cents, and the level in dB. In Bars mode it reads the bar under the mouse at its centre frequency. In Curve mode the frequency is also marked on the axis.

### Light and Dark

Separate bar, background, and grid colors for light and dark. **Use** picks the pair: System (the default) follows foobar2000's light or dark appearance and redraws when it changes; Light mode or Dark mode keeps one pair whatever the appearance.

## Configuration

Access settings via **Preferences > Display > Spectrum Analyzer**, or right-click the element and choose **Preferences...**. Changes apply live. The page is laid out like P31 Spectrum's settings page: settings that do not apply to the current ones are hidden (for example the Bars rows in Curve mode), or disabled with a note saying why. It scrolls when the preferences window is shorter than the page.

![Spectrum Settings](images/spectrum-settings.png)

### Presets

**Preset** replaces every setting, colors included, with a factory preset (the Glass background and Use settings are left alone):

| Preset | Description |
|--------|-------------|
| **Default** | All defaults |
| **Classic bars** | 48 bars, attack / decay smoothing at 60, logarithmic scale |
| **RTA, 1/3 octave** | Filled curve at 1/3-octave detail, logarithmic scale, FFT 8192, 500 ms averaging |
| **Filter bank, 1/3 octave** | Filter bank at 1/3 octave, one bar per band (31 bars), 250 ms averaging, Slope 0, peaks on |
| **Fine detail** | Line at full detail, FFT 16384, Blackman-Harris window, logarithmic scale, 120 dB range |
| **Mid + side** | Mid + side lines (Line style) at 1/12-octave detail |
| **Hardware RTA** | Like a hardware 1/3-octave analyzer: the filter bank at 1/3 octave as bars of LED segments with a 0.5 s afterglow, Peak smoothing at 20 dB/s, peaks held 2 s then falling 15 dB/s, Louder of L / R, 0 dB top, 50 dB range, Slope 0 |

### Display

| Setting | Description | Range | Default |
|---------|-------------|-------|---------|
| Draw mode | Curve or Bars | Curve, Bars | Curve |
| Curve style | Curve mode only | Filled, Line, Color bars, Line + color bars | Line + color bars |
| Curve detail | Curve mode, FFT only: Full draws every FFT bin, an octave fraction averages power over that band around each point | Full, 1/24, 1/12, 1/6, 1/3 octave | Full |
| Color bar brightness | Strength of the loudest color bar (Curve mode; color-bar styles only) | 10-100% | 76% |
| Bars | Bars mode, FFT only (the filter bank draws one bar per band); Auto draws one bar per 2 points of panel width (up to 2048) | Auto, 16-512 | 96 |
| Bar style | Bars mode only | Solid, Gradient, Spectrum | Gradient |
| Bar gap | Bars mode only, % of slot width | 0-80% | 2% |
| LED segments | Bars mode only: bars split into segments, unlit ones glowing faintly | | Off |
| Afterglow | LED bars only: how long a segment the level has left keeps glowing | Off, 0.25, 0.5, 1 s | 0.5 s |
| Orientation | | Horizontal, Vertical | Horizontal |
| Top | Level at the top of the display | 0 to -60 dB | 0 dB |
| Range | dB from the top of the display to the bottom | 50, 60, 80, 90, 120 dB | 90 dB |
| Show peaks | Peak caps in Bars mode, a peak line in Curve mode | | On |
| Shadow fill | Dim, slow-falling fill behind the levels; not drawn (and disabled) in the color-bar styles and with LED segments | | On |
| Show dB scale | dB guide lines and labels | | On |
| Show frequency axis | Frequency gridlines and labels | | On |
| Show legend | Curve mode only: the Live / Peak hold key in the plot's top-left corner | | Off |

### Analysis

| Setting | Description | Range | Default |
|---------|-------------|-------|---------|
| Analysis | FFT, or a filter bank of fractional-octave band-pass filters | FFT, Filter bank | FFT |
| Bands | Filter bank only: band width; 1/6 and 1/12 octave note that they use more CPU | 1 octave, 1/3, 1/6, 1/12 octave | 1/3 octave |
| FFT size | FFT only: larger sizes resolve low frequencies better but react more slowly | 1024-32768 | 2048 |
| Window | FFT only: Blackman-Harris keeps loud tones from spilling into quiet neighbours, at the cost of wider peaks | Hann, Blackman-Harris | Blackman-Harris |
| Channels | What the spectrum is of; Mid + side adds the side channel as a second line | Mono, Mid + side, Left, Right, Louder of L / R | Mono |
| Frequency scale | Band mapping; not in filter-bank Bars mode, which is always logarithmic | Logarithmic, Linear, Logarithmic (compact bass) | Logarithmic (compact bass) |
| Lowest / Highest frequency | Displayed range; the top is limited to half the sample rate | 10-2000 / 1000-24000 Hz | 20 / 20000 Hz |
| Slope | Tilt around 1 kHz, in 0.1 steps | 0-6 dB/octave | 1.0 |

### Motion

| Setting | Description | Range | Default |
|---------|-------------|-------|---------|
| Smoothing mode | How levels are smoothed over time | Attack / decay, RMS average, Peak | RMS average |
| Smoothing | Attack / decay only (higher = smoother) | 0-100 | 82 |
| Averaging time | RMS average only, in 5 ms steps | 0-500 ms | 255 ms |
| Release | Peak only: how fast levels fall | 3-60 dB/s | 20 dB/s |
| Shadow fall | How fast the shadow falls; disabled while the shadow is not drawn | 0-100 | 76 |
| Peak fall | How fast peaks fall after their hold; disabled while peaks are off or held until clicked | 1-60 dB/s | 12 dB/s |
| Peak hold | How long a peak stays before it falls; disabled while peaks are off or held until clicked | 0-2000 ms | 920 ms |
| Hold peaks until clicked | Peaks stay at the highest level until a click on the panel or Reset Peaks; disabled while peaks are off | | Off |

### Appearance

| Setting | Description | Default |
|---------|-------------|---------|
| Theme | Color preset (Custom + 14 presets, phosphors first) | P3 amber |
| Grid opacity | Grid line opacity (0% hides the grid) | 60% |
| Levels / Background / Grid | Light and dark color for each | P3 amber colors |
| Use | Which color pair is drawn: System (follows foobar2000's appearance), Light mode or Dark mode | System |
| Glass background | Translucent blur instead of solid color | Off |

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `spectrum` (recommended)
- `Spectrum Analyzer`
- `spectrum_analyzer`
- `foo_jl_spectrum`
- `jl_spectrum`

Example layout:
```
splitter horizontal style=thin
  waveform-seekbar
  spectrum
  simplaylist
```

## Technical Details

### Audio Analysis

- `visualisation_stream_v2::get_chunk_absolute` with a backlog of at least 1 s, more when one frame is longer (large FFT sizes at low sample rates), all channels; one FFT-size frame centred on the playback position, falling back to the frame ending there (no look-ahead) or starting there (no history, right after a start or seek)
- Mono (mid) is the channel average, side half the difference of the first two channels, Left and Right the first and second channel; Louder of L / R analyses both and keeps the larger level per bin (or band) before smoothing; non-finite or absurd samples read as silence; each frame has its window-weighted mean (DC) removed, then gets the analysis window (periodic Hann, or 4-term Blackman-Harris) and a vDSP real FFT, scaled by `1 / sum(window)` so a full-scale sine reads 1.0
- Band edges recomputed when the stream's sample rate changes; the DC bin is skipped
- Peak magnitude across each band's bins (reads punchier than the average)
- RMS average keeps a one-pole average of power for every FFT bin and reads the bars off the averaged spectrum. With nothing coming in, the curve falls at most `10 x log10(e) / tau` dB/s (about 17 dB/s at 255 ms); the shadow fall slider maps to 15-90% of that rate
- Peak smoothing raises a bar to its new level at once and otherwise lowers it by the release, never below the new level; with nothing coming in it falls to the floor at that rate. The shadow fall slider maps to 15-90% of the release
- Bar height is `(dB - (Top - Range)) / Range`, clamped to 0..1; peak fall, Peak smoothing's release and the shadow fall that follows a rate are converted to height per frame against the current Range, so their dB/s rates hold at any range
- The slope is a per-bar gain of `slope x log2(f / 1 kHz)` dB at the bar's centre frequency
- Rates for smoothing, shadow fall, peak fall, and peak hold are defined per 1/60 s and scaled by the time since the previous update, so motion is the same at any refresh rate

### Filter Bank Analysis

- **Band table** (IEC 61260-1, base 10): G = 10^(3/10), reference 1 kHz; at 1 and 1/3 octave the centres are 1000 x G^(x/b), at 1/6 and 1/12 octave 1000 x G^((2x+1)/(2b)); edges at G^(+-1/(2b)) around the centre. The table does not depend on the sample rate, so the bar count is known before audio is read; a range that holds no band gets the one nearest its geometric centre
- **Filters**: 6th-order Butterworth band-pass per band (3rd-order prototype, three biquads), by the bilinear transform with both edges pre-warped; double-precision coefficients and state, transposed direct form II, laid out per section across bands. At any fraction the adjacent band reads about -18 dB and the one beyond about -37 dB. The usual design for IEC 61260 class 1 filters; the unit tests check the figures here, not compliance. Designed when the band fraction, the range or the sample rate changes, not on a resize
- **Level**: each band's squared output goes through a one-pole with a time constant of 1 / f1 (56 ms for the 20 Hz 1/3-octave band, 1 ms at 1 kHz), which removes the ripple at twice the band frequency that one frame does not average out in the lowest bands; a frame's value is the mean over the samples fed in it, and the level is sqrt(2 x power)
- **Reading**: the filters need every sample once, in order, so each frame reads from where the previous one stopped to the playback position. They restart (state zeroed, then 0.1 s of audio before the playback position as pre-roll) on a start or seek (playback time going back), a gap of more than 0.1 s, or a change of sample rate or channel count. With no history (just started or seeked) the frame reads 0.1 s ahead of the position and feeds nothing more until playback catches up. Paused, the levels hold. A restart keeps the averaged RMS power, so the bars do not dip; a change of analysis, band fraction, range or stereo mode clears it
- **Into the bars**: band i's level goes into bin i + 1 of the same vector the FFT fills (bin 0 stays zero, like the DC bin), so RMS averaging, attack / decay, shadow, peaks and slope run unchanged. Curve points read between band centres along the monotone cubic used between FFT bins, and hold the end bands' levels beyond them
- **CPU**, measured per 1/60 s of audio on Apple Silicon (M5 Pro) at -Os, the Release build's level; Intel Macs untested:

| Bands | 48 kHz mono / Mid + side | 96 kHz | 192 kHz |
|-------|--------------------------|--------|---------|
| 1 octave (10) | 0.01 / 0.03 ms | 0.03 / 0.05 ms | 0.05 / 0.10 ms |
| 1/3 octave (31) | 0.04 / 0.11 ms | 0.11 / 0.21 ms | 0.21 / 0.42 ms |
| 1/6 octave (60) | 0.08 / 0.20 ms | 0.20 / 0.41 ms | 0.41 / 0.82 ms |
| 1/12 octave (120) | 0.17 / 0.41 ms | 0.41 / 0.82 ms | 0.81 / 1.63 ms |

### Rendering

- Core Graphics (Quartz 2D), layer-backed view
- On macOS 14 and later, updates come from the view's `CADisplayLink`, in step with the screen's refresh; on fast displays every second or third refresh is used (60-90 fps). macOS 12-13 uses a 60 fps `NSTimer` on the main run loop (common modes)
- LED segments are drawn through a clip of stripes across the level axis; the afterglow fades in 8 brightness steps, each one a single fill of all its segments
- Redraws only while audio is live, bars are still settling or LED segments still glow, and not while the window is fully covered
- Color bars are a single gradient along the frequency axis with a stop at each band centre
- The plot and its labels run edge to edge, with no margin around the panel; a dB label on the very top line sits just below it so it stays whole
- Hidden (tab or page switch, a folded pane, the window minimised or ordered out): the updates stop and the bars are cleared, but the visualisation stream is kept for as long as the view is in a window. A stream created during playback returns no audio for the current time at first (the SDK's vis.h: "shortly after visualisation_stream creation data for currently played audio might not be available yet"), presumably until the audio already queued for output has played: the delay seen was about 3 s with an output buffer of 3391 ms. Releasing it on every hide, as up to 1.1.2, made the bars wait that long each time the panel was shown again; now the panel starts at once. The full-screen window still waits about one output buffer: it has its own controller, which creates its own stream when the window opens. The stream is created when the view enters a window, hidden or not, and released when it leaves one. The cost is that the core keeps the visualisation backend running while a hidden Spectrum is in a window
- Console: `[Spectrum] stream ready after N ms` once per new stream, on its first read with audio, timed from the first read attempt that got a playback time. Reads happen only while the view is shown and its window uncovered, so a stream that warmed up while hidden, before its first read, reports about 0 ms; a hide after that first read does not restart the timing, so the hidden time counts too. `[Spectrum] first live frame N ms after shown` only if the first moving frame came more than 250 ms after the view was shown during playback: the panel should not log it, the full-screen window is expected to on each open during playback

### Lifecycle

- An `initquit` service stops every live view's updates and releases its stream before the core tears down the visualisation backend; holding a stream through shutdown throws `exception_service_not_found` and aborts. After that no path creates a stream again (window changes and ticks check the shutdown flag first)
- Hosted by JL Shell (`jl_host=shell`, any `jl_slot`), the panel draws no background, adds no glass blur, clips no corners, ignores Use (it follows the shell's appearance) and sets no minimum size, so the shell's panel shows through and sizes it. These overrides are never saved; in other layouts nothing changes. Parsed in `src/Core/ShellHostParams.h`
- Settings persist via `fb2k::configStore` under the `foo_jl_spectrum.` prefix (cfg_var does not persist on macOS v2)

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_spectrum_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_spectrum_mac/README.md)
