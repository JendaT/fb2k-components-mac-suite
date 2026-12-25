# 01 Canyon Sun

The waveform is translucent matter in a flat 2D world; the cursor is the only sun in it, a filament as tall as
the strip. What you see is decided by light transport, and light has a speed: the haze shows the last two
seconds of the music running outwards from the cursor.

## Picture

- **Core** (smoothed rms, L up, R down): dense matter. **Glass shell** (peak envelope): 7 % of the core's density, thin bright edge.
- **Unplayed**: neutral graphite. It has no colour of its own; only the skin that the sun can see is lit, gold, on the side facing the cursor.
- **Played**: ember. Bass burns in the middle, highs at the skin (three smooth bands from row 2, no texture grain). It cools with distance behind the cursor (to 42 %).
- **Air**: haze lit by the filament, white-gold near the sun, copper and red far away, with soft shadow behind every hill.
- **Light fronts**: the sun's power is the bass/onset of the music. A point r away shows what the sun did `r / 850 pt/s` ago, so each kick is a bow-shaped front that travels down the strip and lights cliffs as it passes.
- **Sun**: a 2 px filament exactly at `u.pos * u.w`, HDR 1.6, drawn after tone mapping.
- **Light mode**: paper. The filament whitens the paper it can see; the waveform throws soft grey shadows (17-38 %) away from the cursor; matter graphite, the past red chalk, lit skins get a light outline.

## Data mapping

| what | from |
|---|---|
| shell height | row 0/1 min/max, lightly smoothed, normalised to 2.3 x mean peak with a soft knee |
| core height | row 0/1 rms, Gaussian over 21 columns, x1.7, at most 85 % of the shell |
| absorption rgb | row 2: `0.042 * density * (0.6 + loud) * mix((0.4,1,1.6), (1.4,1,0.5), high/(bass+high))` per point |
| albedo, ember tint | row 4 key hue, tonal strength (weak: 18 % saturation) |
| ember heat | `loud^1.4 * band(depth)`, breathing with `u.bass` within about 110 pt of the cursor |
| light power at distance r | `fineFeat` at time `t - r/850`: `0.55 + 1.7 * (bass^2 * 1.6 + onset * 0.5)`, 3 taps |
| light colour at distance r | `u.centroid`, shifted by high/(bass+high) at that same past time |

## Technique

1. `prep` (compute, 1 thread): play/pause ease; picks, for a quarter of the 16 lights, a new random height inside the light's own
   stratum of the filament and stores where it stands. Peak normalisation is scanned 128 columns a frame (all on the first frame).
2. `buildH`, `buildS` -> two 4096x1 mipped textures: heights and absorption. Same data for light and for drawing.
3. `march` (compute): **one thread per ray**. For the 4 lights of this frame and each side a pencil of 1024 rays over the far perimeter,
   160 steps each, writing the running transmittance (rgb, sqrt-encoded, rgba8) into `rays` (5120x1024).
4. `fluPass`, quarter resolution, ping-pong: every pixel finds its own ray for each of the 16 lights (1 bilinear fetch each), and the sum
   is blended over about 75 ms. Jitter + blend turn 16 points into a continuous filament: penumbrae are smooth fans, not steps.
   Alpha keeps what would arrive with nothing in the way, so visibility = g / a.
5. `litPass` quarter resolution + mips: what the lit skin scatters and the ember emits; four mip taps give the bounce glow.
6. `compose`: fluence x retarded light (`lightAt`) x haze; visibility raises the contrast of the shafts; a second-order scatter term
   (16 % of the unoccluded light, redder) reaches round corners. Matter: capped fluence x albedo, ember, lit skin (`n . l`), analytic silhouettes.
   Air and bounce are each soft-capped before tone mapping, so the sun's neighbourhood keeps its colour.

Seek: one group of four lights stays at `u.seekFrom` for 0.6 s and dies (`3.5 * exp(-t/0.22)`), the other twelve are re-marched at the new
position within 4 frames; a shell of light runs out from the new sun at 1700 pt/s; the ember front runs through the skipped range at
1.2 strip widths per second. Stored state: where each light stood when marched, a frame counter, the fluence blend. All rebuild from zero in 4 frames.

Paused: the light power eases to a constant and the fronts stop; drift of the haze continues slowly.

## Changes in this revision (after the judge's notes)

- 7 fixed lights -> 16 jittered lights with temporal blend: no stepped wedges.
- Falloff `(R0/(R0+r))^0.36`, lower air extinction, scatter term: light reaches 600-900 pt on dense track a, the whole strip on b and c.
- Unplayed matter is graphite with a sun-facing lit rim, not blue slate.
- Fluence in matter, haze and bounce are capped before tone mapping.
- The mirrored spectrogram grain is gone.
- Kick light fronts (finite speed of light) are new; so is the light shell after a seek.
- Light mode draws real shadows and a lit halo.
- Standing stones were removed: with a tall filament their shadows were flat black boxes. Param 5 is now the filament length.
- Param 8 "Spectrum in sun" became "Light fronts".
- The ray texture refresh is per light (4 of 16 per frame), not per row; a light and its rays always agree, so there is no ignition lag.

## Limits, honest

- Paused state (`u.playing = 0`) is implemented but **untested**: the offline renderer has no pause switch.
- GPU at 4000x260: stills read 0.42-0.6 ms median, video renders 1.7 ms (the same shader; the two modes consistently differ, and other
  agents were rendering). Before the peak scan in `prep` was amortised, video read 2.4-2.8 ms: a long single-thread loop is expensive here.
- On dense loud music (track a) the sun is buried in matter and direct light reaches 300-500 pt; the rest is the scatter term, which casts no shadows.
- Shadows in the air are soft and low in contrast; the strongest ones hug the body. `vis` is used to raise contrast, which is not physical.
- Fronts are a function of |x - cursor| only (plus a small bow and wobble); they do not bend around obstacles.
- At 900x60 the air next to the cursor is bright and the body there is pale, though still readable.
- Light mode is clean and shows shadow and halo, but it is much quieter than dark mode; fronts are barely visible there.
- The played side far from the cursor is still an ember-coloured waveform with vertical loudness strata.
- `rays` is 5120x1024 rgba8 = 21 MB, fixed size whatever the strip size.
- No run longer than 9 s: "stable for hours" is unverified (state: a saturating counter, a mod-4 counter, eased values, a blended texture).

## Sources

- Radiance cascades (A. Sannikov), read for the problem statement; not used. https://arxiv.org/abs/2505.02041
- Epipolar sampling for light shafts (Engelhardt, Dachsbacher 2010): storing scattering along rays through the light; no code used.
- Retarded time / light echoes (physics textbook idea): what you see at distance r left the source r/c ago.
- Stratified jitter with temporal accumulation for area lights: standard.
- Beer-Lambert absorption; the reddening with distance is a hand-set approximation.
