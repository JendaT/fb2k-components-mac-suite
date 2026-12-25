# GPU designs

Every category but Classic draws the whole track, its cursor and its background as one Metal design. The idea, data mapping, sources and limits of each are in `Resources/Renderers/NN-slug/NOTES.md`; the plan they were built from is `PLAN-gpu-renderers.md`.

## How it fits together

| Part | Role |
|------|------|
| `Core/TrackFeatureAnalyzer`, `TrackFeatureCodec` | Tables a design reads (`TrackFeatures.h`), made in the waveform's own scan, or a separate one when the waveform is cached. Cached beside the waveform, about 1-2 MB a track |
| `UI/GpuEngine` | Compiles a design (off the main thread) and draws frames. The shaders are embedded as source by `Scripts/embed_renderers.py`, run by `build.sh` |
| `UI/GpuWaveView` | Metal layer below the seekbar's own view; draws at the screen's rate while playing, stops when settled, paused or hidden |
| `Integration/GpuLiveData` | Spectrum and samples being played, for designs that use them |
| `UI/DesignSettings` | Categories, the chosen design per category, and its settings |
| `WaveformSeekbarController`, section "GPU Design" | Picks the design, asks for features, passes on position, seeks and mouse |

The seekbar's own view stays on top: overlays, markers, clicks and seeking are the same for all categories. A design shows the whole track only, is opaque (no glass), and the played part, level scale and zoom settings are Classic's.

Classic is drawn instead when a track can't be analysed (live streams), when there is no Metal, or when a design fails to compile or draw.

`u.pos` comes from the track length the seekbar uses for clicks, not from the decoded length, which can differ in damaged files; `u.t` indexes the 1/60 s tables.

## Adding or changing a design

`Resources/Renderers/NN-slug/`: `approach.json`, `shader.metal`, `NOTES.md`. `common.metal` is put before each shader. Metal language 2.4 (macOS 12). `NN` is stored in the settings: never renumber.

`approach.json`: `title`, `tagline`, `category` (Light, Signal, Matter, Structure, Arcade, Craft), `params` (at most 8: `name`, `label`, `min`, `max`, `default`; read as `u.p0`..`u.p7`; `name` is stored in the settings), `textures`, `buffers`, `passes`.

- **Texture**: `name`, `scale` (of the target) or `size`, `format` (rgba16f rgba32f r16f r32f rg16f rg32f rgba8 r32u), `pingpong`, `mip`. Starts at zero, keeps its contents between frames, cleared when the size or track changes.
- **Buffer**: `name`, `count`, `stride`. Starts at zero.
- **Passes**, in order, each with an optional `repeat` (iteration in buffer 7):
  - `{"type":"compute","fn","threads":[w,h] | "tex:name" | "buffer:name","tex":[],"buf":[]}`
  - `{"type":"fragment","fn","target":"name"|"screen","tex":[],"buf":[]}`: full screen, `VOut in [[stage_in]]`, uv 0,0 top left
  - `{"type":"draw","vs","fs","prim","count","instances","target","blend":"add|alpha|premul|none","clear","depth","tex":[],"buf":[]}`
  - `{"type":"mipmaps","tex":"name"}`
  - `name` is the current contents, `name.next` the other half of a ping-pong pair, which becomes `name` after the pass. The last pass targets `screen`. Never sample and write one texture in the same pass.

Buffers: 0 `constant U& u`; 1 `float liveSpec[512]` (log bands 30 Hz-16 kHz, 0..1); 2 `float2 liveWave[2048]`; 3 `float fineSpec[fineCount*64]`; 4 `float4 fineFeat[fineCount]` (bass, mid, high, onset per 1/60 s); 5 `float4 segs[64]` (start, end, kind, energy); 7 `constant uint& iteration`; 8+ the pass's `buf`. Textures: 0 track, 1 spec, 2 ssm, 3 chroma; 8+ the pass's `tex`.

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

`Scripts/render_designs.sh check|view|time` runs the shipped engine and view over synthetic tracks with Metal validation (`--only SLUG`, `--png FOLDER`). It needs a GPU and a screen, so `run_tests.sh` leaves it out: run it after any change to a shader, the engine or the view.

Not measured: Intel and base M1 Macs, the timer used instead of the display link before macOS 14, real live streams.
