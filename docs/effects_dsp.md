# Effects DSP

Eleven audio effects for foobar2000 macOS, among them echo, reverb, filters, and changes of pitch and speed. It is a port of [foo_dsp_effect](https://github.com/mudlord/foo_dsp_effect) by mudlord.

## Effects

| Effect | What it does |
|--------|--------------|
| **Echo** | Repeats the sound after a delay |
| **Reverb** | Adds the sound of a room |
| **Chorus** | Adds a slightly wavering copy, for a fuller sound |
| **Phaser** | Moves a sweeping filter through the sound |
| **WahWah** | Moves a narrow band up and down the spectrum |
| **Tremolo** | Makes the volume waver |
| **Vibrato** | Makes the pitch waver |
| **IIR Filter** | Cuts or boosts a part of the spectrum |
| **Pitch Shift** | Changes the pitch, not the speed |
| **Tempo Shift** | Changes the speed, not the pitch |
| **Rate Shift** | Changes speed and pitch together |

## Adding Effects

The effects are DSPs, not panels, so they have no name for the Layout Editor. Add them in **Preferences > Playback > DSP Manager**, where each one is listed under its name from the table above, and open their settings there.

The page **Preferences > Tools > Effects DSP** has no settings of its own; it only says where to find them.

## Settings

Every effect has its own settings window. Move a slider, or type a number into the field beside it and press Return. Numbers outside the range are moved to the nearest allowed value. Changes are passed on at once.

Settings without a unit run from 0 to 1, where 1 means 100%. In **Wet/Dry Mix**, 0 is only the original sound and 1 is only the effect.

### Echo

| Setting | Range | Default |
|---------|-------|---------|
| Delay (ms) | 1 to 5000 | 200 |
| Feedback | 0 to 1 | 0.50 |
| Wet/Dry Mix | 0 to 1 | 0.50 |

Feedback sets how much of each echo is repeated again. At 1 the echoes don't fade.

### Reverb

| Setting | Range | Default |
|---------|-------|---------|
| Room Size | 0 to 1 | 0.50 |
| Damping | 0 to 1 | 0.50 |
| Wet Level | 0 to 1 | 0.30 |
| Dry Level | 0 to 1 | 1.00 |
| Stereo Width | 0 to 1 | 1.00 |

Damping makes the high tones of the reverb fade faster. Wet Level is the volume of the reverb and Dry Level that of the original sound.

A Dry Level of 0.50 keeps the original sound at its own volume; the default of 1.00 makes it twice as strong (+6 dB). Lower it if the sound distorts. With surround sound, only the first two channels get reverb.

### Chorus

| Setting | Range | Default |
|---------|-------|---------|
| Delay (ms) | 1 to 50 | 20 |
| Rate (Hz) | 0.05 to 5 | 0.50 |
| Depth | 0 to 1 | 0.50 |
| Feedback | 0 to 0.95 | 0 |
| Wet/Dry Mix | 0 to 1 | 0.50 |

Rate is how fast the copy wavers, Depth how far.

### Phaser

| Setting | Range | Default |
|---------|-------|---------|
| Rate (Hz) | 0.05 to 5 | 0.50 |
| Depth | 0 to 1 | 0.70 |
| Feedback | 0 to 0.99 | 0.70 |
| Stages | 2 to 12 | 6 |
| Wet/Dry Mix | 0 to 1 | 0.50 |

Rate is the speed of the sweep and Depth its width. Stages is the number of filters in a row.

### WahWah

| Setting | Range | Default |
|---------|-------|---------|
| Rate (Hz) | 0.1 to 10 | 1.5 |
| Depth | 0 to 1 | 0.70 |
| Resonance | 0.5 to 10 | 2.5 |
| Center Freq (Hz) | 200 to 5000 | 700 |
| Freq Range (Hz) | 100 to 3000 | 500 |

The band moves around Center Freq, by up to Freq Range times Depth in each direction. A higher Resonance makes the band narrower.

### Tremolo

| Setting | Range | Default |
|---------|-------|---------|
| Rate (Hz) | 0.1 to 20 | 5 |
| Depth | 0 to 1 | 0.50 |

The volume moves both below and above the original level, so loud music may distort at a high Depth.

### Vibrato

| Setting | Range | Default |
|---------|-------|---------|
| Rate (Hz) | 0.1 to 14 | 5 |
| Depth | 0 to 1 | 0.50 |

### IIR Filter

| Setting | Range | Default |
|---------|-------|---------|
| Filter Type | See below | Lowpass |
| Frequency (Hz) | 20 to 20000 | 1000 |
| Q / Bandwidth | 0.01 to 100 | 0.707 |
| Gain (dB) | -30 to 30 | 0 |

| Filter Type | What it does |
|-------------|--------------|
| **Lowpass** | Keeps what is below the frequency |
| **Highpass** | Keeps what is above the frequency |
| **Bandpass (CSG)** | Keeps a band; a higher Q also makes it louder |
| **Bandpass (CZPG)** | Keeps a band, its peak at the original level |
| **Notch** | Removes a narrow band |
| **All-pass** | Keeps the levels, changes only the phase |
| **Peaking EQ** | Boosts or cuts a band by Gain |
| **Low Shelf** | Boosts or cuts everything below by Gain |
| **High Shelf** | Boosts or cuts everything above by Gain |
| **Lowpass (1st order)** | A gentler Lowpass |
| **Highpass (1st order)** | A gentler Highpass |
| **All-pass (1st order)** | A simpler All-pass |

Gain only matters for Peaking EQ, Low Shelf and High Shelf; its slider is dimmed for the other types. The three 1st order types don't use Q.

### Pitch Shift, Tempo Shift and Rate Shift

| Effect | Setting | Range |
|--------|---------|-------|
| **Pitch Shift** | Pitch (semitones) | -12 to 12 |
| **Tempo Shift** | Tempo (%) | -50 to 100 |
| **Rate Shift** | Rate (%) | -50 to 100 |

The default is 0, which leaves the sound as it is. 12 semitones are one octave. For Tempo and Rate, -50% is half the speed and 100% is double.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_effects_dsp_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_effects_dsp_mac/README.md)
- [foo_dsp_effect for Windows](https://github.com/mudlord/foo_dsp_effect) by mudlord
