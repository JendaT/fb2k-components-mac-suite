# GPU designs

Every category but Classic draws the whole track, its cursor and its background as one Metal design. The idea, data mapping, sources and limits of each are in `Resources/Renderers/NN-slug/NOTES.md`; the plan they were built from is `PLAN-gpu-renderers.md`.

## How it fits together

| Part | Role |
|------|------|
| core's `TrackFeatureAnalyzer`, `TrackFeatureCodec` | Tables a design reads (`TrackFeatures.h`), made in the waveform's own scan, or a separate one when the waveform is cached. Cached beside the waveform, about 1-2 MB a track |
| core's `DesignTable`, `DesignProgram` | The list of the designs and `approach.json` read into textures, buffers and passes, with its errors. `DesignTable.cpp` is written by `Scripts/embed_renderers.py`; unlike the shaders' file it is in git: commit it with a changed `approach.json` or with a changed set of buffers and textures a shader reads or writes. A kernel's `device` without `const` and `access::write` mark what a pass writes |
| core's `ShaderLayout`, `DesignFrame` | What the shaders are given: `struct U`, the slots, the half floats of the tables; the values of a frame, and which passes have settled. Also the registers these slots become in Direct3D 11 |
| core's `DesignViewModel`, `RenderGate` | When a frame is drawn, at which size and rate, the clock between two positions, and when a design is given up over errors |
| `UI/GpuEngine` | Compiles a design for Metal (off the main thread) and draws frames. The shaders are embedded as source by `Scripts/embed_renderers.py`, run by `build.sh` |
| `UI/GpuWaveView` | Metal layer below the seekbar's own view, its display link and its queue |
| core's `LiveSpectrum`, `fb2k/LiveData` | Spectrum and samples being played, for designs that use them |
| core's `DesignChoice`, `UI/DesignPanelMac` | Categories, the chosen design per category, and its settings |
| `WaveformSeekbarController`, section "GPU Design" | Picks the design, asks for features, passes on position, seeks and mouse |

The seekbar's own view stays on top: overlays, markers, clicks and seeking are the same for all categories. A design shows the whole track only, is opaque (no glass), and the played part, level scale and zoom settings are Classic's.

Classic is drawn instead when a track can't be analysed (live streams), when there is no Metal, or when a design fails to compile or draw.

**Frame rate:** a whole share of the screen's rate, the nearest to 60: 60 frames a second at 60 and 120 Hz, 75 at 75 Hz, 72 at 144 Hz. The cost of a design rises with it.

**Reduced quality** (`GpuWaveView.reducedQuality`, off by default): half that rate, and at most 1.5 drawable pixels a point, which the layer stretches. `u.scale` is then 1.5. When the switch is changed, the design is built up in frames nobody sees, so the picture stands still for a tenth of a second or so instead of starting from nothing.

**GPU errors:** the design starts again from zero; Classic takes over after three such starts without 150 good frames in between, or at once after a timeout, a page fault or a lost right to use the GPU.

`u.pos` comes from the track length the seekbar uses for clicks, not from the decoded length, which can differ in damaged files; `u.t` indexes the 1/60 s tables.

## Adding or changing a design

`Resources/Renderers/NN-slug/`: `approach.json`, `shader.metal`, `NOTES.md`. `common.metal` is put before each shader. Metal language 2.4 (macOS 12). `NN` is stored in the settings: never renumber.

`approach.json`: `title`, `tagline`, `category` (Light, Signal, Matter, Structure, Arcade, Craft, Cosmos), `params` (at most 8: `name`, `label`, `min`, `max`, `default`; read as `u.p0`..`u.p7`; `name` is stored in the settings), `textures`, `buffers`, `passes`. Optional: `"nativeResolution": true` for a design laid out in device pixels (06, 08, 16) or whose fine lines are lost below that (18), which keeps all pixels at reduced quality.

- **Texture**: `name`, `scale` (of the target) or `size`, `format` (rgba16f rgba32f r16f r32f rg16f rg32f rgba8 r32u), `pingpong`, `mip`. Starts at zero, keeps its contents between frames, cleared when the size or track changes.
- **Buffer**: `name`, `count`, `stride`. Starts at zero.
- **Passes**, in order, each with an optional `repeat` (iteration in buffer 7) and `settles` (below):
  - `{"type":"compute","fn","threads":[w,h] | "tex:name" | "buffer:name","tex":[],"buf":[]}`
  - `{"type":"fragment","fn","target":"name"|"screen","tex":[],"buf":[]}`: full screen, `VOut in [[stage_in]]`, uv 0,0 top left
  - `{"type":"draw","vs","fs","prim","count","instances","target","blend":"add|alpha|premul|none","clear","depth","tex":[],"buf":[]}`
  - `{"type":"mipmaps","tex":"name"}`
  - `name` is the current contents, `name.next` the other half of a ping-pong pair, which becomes `name` after the pass. The last pass targets `screen`. Never sample and write one texture in the same pass.

**`"settles": N`** (1 to 600) runs a pass only in the first N frames after a change, because its result then stands. Use it for tables, bakes and their mipmaps; it is what keeps constant textures from being stored and loaded 60 times a second. The count starts again with the design, the track, the size, a setting, the theme, the tempo or a GPU error. It does not start again for the values of the moment, so a settled pass may not depend on them, neither directly nor through a buffer: `time`, `dt`, `frame`, `t`, `pos`, `playing`, `beat`, `mouseX`, `mouseY`, `hover`, `sinceSeek`, `seekFrom`, `bass`, `mid`, `high`, `onset`, `loud`, `centroid`, `correlation`, `liveSpec`, `liveWave`. N counts frames, not seconds: take the longest bake at 8192 pixels, begun a second time by a setting changed in the middle of the first, and add some. A pass to the screen cannot settle. After changing a bake, run the `settle` check.

A signature that a shader compares to know when to bake again must hold every setting the bake reads, and `u.w`, `u.h`, `u.scale` if it reads them.

**`"counts": "buffer"`** on a draw: how much of it to draw this frame. A kernel before the draw writes two uints at the buffer's start, vertices and instances. `count` and `instances` stay the most that is ever drawn: the engine takes the smaller numbers over into a buffer of its own, right after the last kernel that has the buffer in its `buf`. Worth it where most of a fixed count is thrown away in the vertex function.

Compute passes in a row share an encoder, and so do draws without `clear` into one target that they do not sample: put them next to each other.

Buffers: 0 `constant U& u`; 1 `float liveSpec[512]` (log bands 30 Hz-16 kHz, 0..1); 2 `float2 liveWave[2048]`; 3 `uchar fineSpec[fineCount*64]` (0..255); 4 `float4 fineFeat[fineCount]` (bass, mid, high, onset per 1/60 s); 5 `float4 segs[64]` (start, end, kind, energy); 7 `constant uint& iteration`; 8+ the pass's `buf`. Textures: 0 track, 1 spec, 2 ssm, 3 chroma; 8+ the pass's `tex`.

- `track` 4096x8, x = whole track. Rows: 0 minL maxL rmsL crestL; 1 minR maxR rmsR correlation; 2 bass mid high loudness; 3 onset centroid flatness novelty; 4 key hue cos, sin, tonal strength, segment kind/64; 5 loudness smoothed 1 s, 4 s, 16 s, cumulative energy; 6-7 zero.
- `spec` 4096x128, row 0 = lowest. `ssm` 512x512, 0.5 = unrelated, 1 = same. `chroma` 4096x12, row 0 = A.

Output linear light, sRGB primaries, 1.0 = white.

A design must:

1. Show the exact position at `u.pos * u.w`, played and unplayed apart, and the track's real shape from its own data.
2. Work from 300x40 to 2000x130 points, in light mode, and on quiet, very short and very long tracks.
3. Build its state from zero (the seekbar can open mid-track), recover from a seek within about a second (`u.sinceSeek`, `u.seekFrom`) and settle when paused (`u.playing` 0).
4. Be independent of the frame rate (`u.dt`), with bounded loops and no NaN. An unbounded loop can hang the GPU for the whole system.
5. Take 2 ms or less at 4000x260 pixels (median, M5 Pro), 4 ms at most.
6. Copy no one's shader code and recreate no existing work; credit techniques in `NOTES.md`.

## Checks

`Scripts/render_designs.sh` runs the shipped engine and view over synthetic tracks (`--only SLUG`, `--png FOLDER`). It needs a GPU and a screen, so `run_tests.sh` leaves it out: run it after any change to a shader, the engine or the view.

- `check`: every design, size, theme and kind of track, a tall panel and very wide, low ones, with Metal validation; errors, NaN, blank or still pictures.
- `settle`: the picture with `settles` against the one with all passes run; every setting changed while running against a start with it.
- `view`: pausing, hiding, resizing, quality, quick switches, leaks.
- `time`: GPU time a frame, and the slowest frame while a design builds its picture, also at 8192x732 pixels.
- `frames FOLDER`, then `compare FOLDER`: a fixed sequence of pictures before and after a change that must not be seen. All designs repeat to the bit but Rhyme Vault, which is only compared roughly. About 1 GB.
- `quality FOLDER`: PNGs at high and reduced quality.

Not measured: Intel and base M1 Macs, the timer used instead of the display link before macOS 14, screens at other rates than the one at hand, real GPU errors, real live streams.
