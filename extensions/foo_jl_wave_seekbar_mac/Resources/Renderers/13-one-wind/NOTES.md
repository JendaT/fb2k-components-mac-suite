# 13 One Wind

A meadow seen from the side. Every blade is one moment of the track. Each onset raises a gust at the cursor,
and the same gust bows every other passage of the song that sounds like now.

## Data mapping
- **Skyline = loudness, shaded by the peaks.** Four depth rows of 6144 blades. Front rows: height =
  `(loudness / p95)^gamma * (0.72 + 0.28 * peak)`, loudness = 85% the 1 s mean + 15% the column, peak = left (row 0) or
  right (row 1). Back rows mix in the 4 s loudness and are no taller than the front (they used to follow the 16 s
  loudness and filled every valley). `gamma` is set per track in `stepState` so the median loudness lands at half
  height (clamped 0.7..1.9): about 1.2 on track a, 0.83 on b, 1.8 on c. Transients (crest, or a column well above its
  1 s mean) send up single tall stalks, 5% of the front blades.
- **Blade build:** width and stiffness from the bass share, tip colour from the centroid (straw to fresh green),
  static lean from the stereo balance of the RMS.
- **Played / unplayed:** played is green and in flower; unplayed is the same grass by moonlight with closed buds:
  each section kind (track row 4.w) has its own slight hue between teal and blue-violet, and the tips carry a cold
  rim light. It stays darker and far less saturated than the played side.
- **Flowers** (played, tonal strength > 0.35): colour = strongest chroma row (smoothed over 3 taps), mapped through
  the circle of fifths onto 12 fixed meadow pigments; a quarter carry the second strongest note. Petal heads and
  umbels. Non-tonal passages carry pale awns instead.
- **Wind:** `stepState` scans the last ~2 s of `fineFeat` for onset peaks (stateless) and keeps up to 11 gusts.
  A gust front runs outward from the cursor at 1.5 strip widths per second. Its amplitude at x is gated by
  `ssm(now, x)` against a threshold taken from that ssm row (mean + 0.4 sd, so about a third of the strip at most),
  blurred over 3 taps. Unrelated passages only tremble. Bent blades show a pale underside.
- **Calm music:** "busy" = how isolated the onset peaks are (onset 5 frames either side against the peak; about
  0.98 on track a, 0.55-0.65 on c, where onsets are swells). When it is low, matching passages bow half as far, the
  attack is 0.24 s instead of 0.06 s and the total bend is capped at 0.28 rad instead of 0.62.
- **Drop = gale.** A drop is where the 1 s loudness rises by more than 0.62 of the p95 within 2 s and is the steepest
  such rise within 3 s either side (tested on a fixed 0.25 s grid, so it is stateless), timed to the strongest onset
  nearby. About 10 on track a, 8 on b, none on c. The whole meadow bows away from the cursor (front at 1.2 strip
  widths per second, 0.65 s decay with flutter) and up to 640 petals are torn off as the front passes and blown
  along the strip, tumbling: flower pigments of their own place on the played side, pale fluff on the unplayed side.
- **Light:** the same similarity value, eased, brightens the blades: places that sound like now are lit, even when still.
- **Cursor:** the grass is parted in a V exactly at `u.pos*u.w` (computed in the vertex shader, not sprung, so it is
  exact from the first frame), with a 1.5 pt line of warm light in the gap (1.4 at the base) that lights the
  blades next to it. Onsets throw seeds from the gap (closed-form arcs, 0.8 s).
- **Seek:** for 0.4 s the played border runs from `seekFrom` to `pos`; the stretch it crosses in each step is
  pressed flat in the travel direction and springs back; flowers open or close as it passes; the landing is a
  gust of its own with a puff of seeds. Gusts from before the seek are dropped.
- **Hover:** the grass parts gently at the mouse, with a hairline.
- **Paused:** gust forcing eases to zero (state[0].w), the breeze stays at half, seeds fade.

## Technique
- `bend` rgba16f 2048x4 ping-pong: angle, angular velocity, eased similarity. `spring` integrates a damped
  oscillator with the exact solution for the step (frame-rate independent), clamped, NaN-guarded.
- `stepState` reads the height and loudness percentiles of the track once (`state[15].x`). `choose` lists the blades that
  grow at this density and width, once per change; only those are drawn (`counts`).
- `bladeV`: up to 24576 instances x 14 vertices, back row first, premultiplied alpha. A blade is a circular arc
  (start angle + constant curvature), so its length never changes when it bends. Width tapers; fragment alpha is
  analytic coverage, with a fold along the midrib (left half lit, right half shaded).
- `flowerV` 4096 quads at the tips of real blades (same blade function), `seedV` 104 quads.
- `compose`: theme background + faint horizon haze + a mip of the grass as mist, shoulder-only tone curve so the
  theme background is unchanged, cursor line last. Light mode: ink-and-wash on the paper colour, hot-colour cursor;
  roots are dark, back rows fade half as much into the paper as before, blade alpha 0.95.
- Roots start 2.5 px below the bottom edge and `compose` draws a 2 pt band of soil, so no background shows between
  sparse roots at small sizes.
- `petalV`: 640 quads, closed-form flight from the gale slot `state[14]`; `state[1]` = (gamma, loudness p95, busy).
- Blade count scales with the width in pixels, so the density per pixel is constant.

## Deviations from the concept
- The trodden path down the middle of the depth is not drawn: in a side view it did not read.
- The parting is static (exact) instead of sprung; only wind and the furrow use the spring.
- Added: similarity as light on the blades; hover parting.
- Gust bend is capped at about 0.6 rad of target, since deeper bows flattened the skyline and hid the waveform.
- No contact shadow pass; roots are simply dark. Flowers are drawn after all blades, not per row.

## Limits
- A grass skyline is fuzzy by nature; track a now shows rolling hills that follow the 1 s loudness, not the peaks,
  so single peaks are only hinted at by the stalks.
- Gusts temporarily lower the skyline where they bow, and a gale flattens the whole meadow for about a second.
- The drop detector knows loudness only: a drop that changes texture but not level raises no gale, and tracks with
  many loud entries (track b) get one every 20-30 s.
- "Busy" is a heuristic tuned on three tracks.
- Tall stalks sometimes lean at odd angles and cross their neighbours.
- Paused state could not be rendered offline; the code path is untested (petals and seeds fade with `state[0].w`).
- GPU: see the end of this file.

## Sources (techniques only)
- Procedural grass blades as curves with preserved length: https://gpuopen.com/learn/mesh_shaders/mesh_shaders-procedural_grass_rendering/
- Wind as travelling gusts over foliage: https://www.gamedeveloper.com/design/using-vorticles-to-simulate-wind-in-i-ghost-of-tsushima-i-

## Second round (after the judge's notes)
Height contrast from loudness with a per-track exponent and lower back rows; tall stalks on transients; moonlit,
section-tinted unplayed side; calm-music gust limit; darker light mode with less haze; roots below the edge plus a
soil band; the gale with petals at drops. Outputs in `out/13/`: look, gale (stills 0.2 s apart through a drop on
track a at 46.3%), b, c, light, small, small-light, seek, mouse, clip (the gale is at about 1.5 s, the seek at 4 s).
GPU at 4000x260 on track a, other renders running alongside: median 0.68-0.73 ms on the quietest runs, 1.0-1.55 ms on busy ones (first version: 0.55-0.62); p95 about 2 ms, single frames 5-9 ms. 900x60: 0.4-0.5 ms.
