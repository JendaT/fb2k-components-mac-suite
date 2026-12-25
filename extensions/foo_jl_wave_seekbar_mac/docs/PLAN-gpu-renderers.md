# Plan: GPU renderers in the seekbar

## What will be done

Settings get a first choice, **Category**: Classic, Light, Signal, Matter, Structure, Arcade, Craft.
Classic is today's seekbar with all its settings, unchanged and the default. Every other category
offers its designs (20 in all), each with its own up to 8 sliders and a reset button. A design draws
the waveform, the played part and the cursor. Time chip, readout, loops, phrase markers, clip marks,
mixer bar, ruler and level scale stay on top as they are now. Clicking and dragging seek as before.

Limits in this version:
- GPU designs always show the whole track. Zoom belongs to Classic (the stored zoom setting is kept).
- Style, tint, bands, channels, dimming and cursor effects apply to Classic only, and are hidden for
  the other categories. Colours apply to both.
- Glass: designs draw their own background, so they are opaque.
- No Metal device, or a design that fails to compile: Classic is drawn and the console says why.

## Steps

1. **Features.** `src/Core/TrackFeatures.{h,cpp}`: the lab's analysis (`Track.analyse` in
   dev/wave-lab `lab/waveform/lab.swift`) in C++ with Accelerate, no SDK, unit-tested, and compared
   with the lab's numbers on synthetic audio. Streams: no whole-track PCM in memory.
2. **Engine.** `src/UI/GpuEngine.{h,mm}`: loads a design (approach.json + shader source), makes its
   pipelines, encodes a frame. Port of the lab's `Approach`, but every `die` becomes an error.
3. **View.** `src/UI/GpuWaveView.{h,mm}`: CAMetalLayer view under WaveformSeekbarView, display link,
   playback clock, live spectrum and samples.
4. **Feature scan.** `src/Core/FeatureScanner.{h,cpp}`: decodes the current track in parallel
   segments, as WaveformScanner does, after the waveform is there; result to the main thread.
5. **Seekbar.** WaveformSeekbarView skips its background, waveform, dimming and cursor line when a
   design is active; the controller owns the GPU view and feeds it.
6. **Settings.** Category popup, design popup with its tagline, sliders built from approach.json.
7. **Checks, install, docs, changelogs.**

## Details

- **Shaders** ship as source, embedded in the binary: `Resources/Renderers/<NN-slug>/` plus
  `common.metal` are turned into one generated .cpp by a script that `build.sh` runs. Compiled at run
  time off the main thread, cached per process. No Metal toolchain is needed to build.
- **Shader language 2.4** (macOS 12). GPU needs: Apple4+ or Mac2 family, 32-bit float filtering, read-write
  textures; else Classic.
- **Data contract** is the lab's README: same bindings, uniforms and tables.
- **Long tracks:** 60 fine frames a second is 16 B x 432,000 = 7 MB for 2 h. The fine spectrum (64 bands)
  would be 110 MB, so it is kept as bytes and expanded only for designs that bind it (14); analysis is always at 60 a second. Above 108,000 frames (30 minutes) frames are
  max-pooled in pairs, fours..., so no hit is lost. Designs with fixed frame windows (03, 13, 14, 20) scale
  them by `u.fineRate`.
- **Unknown length, under 2 s, live streams, failed scan:** no features, Classic is drawn.
- **While features are on their way:** the background and "Analyzing...", not a flash of Classic.
- **Remote files:** features are gathered in the waveform's own scan, so nothing downloads twice; a track
  whose waveform is cached without features is read once more, as the fine detail does.
- **Features are cached on disk** beside the waveform (8-bit where that is enough), under the same size
  limit, retention and Clear buttons.
- **Live data:** `visualisation_stream_v2` (4096 FFT to 512 log bands, 2048 samples), as Spectrum does.
- **Clock:** playback position, advanced by the display link's dt between reads, corrected smoothly;
  seeks are raised explicitly (clicks, deck seeks, foobar2000's). A loop's wrap moves the
  position without the seek moment.
- **Place:** the GPU view has the waveform rect's left and right edges, so cursor, clicks and markers agree.
  With a design active the seekbar view is not opaque, draws no guides, no dB scale, no dimming and no cursor
  line (the chip stays), its own animation redraws stop, the blur view is removed and the zoom is reset.
- **Shutdown:** on_quit cancels the scan, stops rendering and releases the visualisation stream.
- **Frame rate and power:** 60 fps at most; stops when hidden, occluded or stopped; when paused it
  runs 3 s to settle and then stops until something changes (mouse, size, settings, seek).
- **Drawing:** rgba16f extended linear layer. Frames are encoded on a serial render queue, so neither
  `nextDrawable` nor a full pipeline blocks the main thread; a busy queue skips the frame. New textures are
  cleared in the frame's own command buffer. A live resize stretches the last frame and rebuilds at the end.
  All design state is cleared when the track changes. A command buffer error falls back to Classic. Metal device and pipelines shared by all seekbars.
- **Colours:** each design keeps its own palette; those that read the theme get the current pair, converted
  to linear sRGB, with `u.dark` from the background's luminance. The page says which do.
- **Stored:** `render_category`, `render_design` (slug), `render_param.<slug>.<name>` (micro-units).
- **Beat grid:** BPM Analyzer's tempo and anchor when there is one, else the scan's own.
- **Base:** origin/main plus the two suite popover commits the installed build has. dev/cpp-core moves
  the seekbar's Core files; new code is in new files and the changes to old files are kept small.

## Checks

- Unit tests: features on synthetic audio (tempo, onsets, bands, segments), parameter storage, JSON.
- A test program renders all 20 through the shipped engine at 2000x130, 900x60 and 300x40 pt, light
  and dark, playing, paused, just after a seek with a 5 s, a mono and a 2 h track, features at 8 to 192 kHz: no Metal error, no NaN, not blank,
  and close to the lab's picture. Metal validation on.
- Leaks and GPU time per design; cost while paused and hidden is zero.
- In foobar2000, after the user agrees to a restart: each category, switching while playing.
