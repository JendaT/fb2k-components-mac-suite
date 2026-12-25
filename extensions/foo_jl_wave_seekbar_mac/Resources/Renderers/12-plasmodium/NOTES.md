# 12 Plasmodium

**Idea.** The track is food strewn on an agar plate; the cursor is the growth front of a slime mould. Unplayed: pale flecks where the spectrogram has energy, inside the stereo envelope. Played: a pale film cut at the exact envelope, and on it a waxy vein network. Just behind the cursor it is a fine capillary lace; with age it prunes itself down to what the organism keeps for good: one ochre trunk along the centre line and, where the music was loud, a lime vein along each envelope edge, with a few bridges. Kicks travel leftwards through the body as a brightness wave.

**Data mapping.**
- Envelope: top half from the left channel, bottom from the right. `0.12*peak + 2*rms` of `track` rows 0/1, averaged over 5 columns, compressed with `pow(4e, 0.6)`. Baked once into a 4096x1 texture (`envt`); a second, smoother copy (7 columns, never outside the first) is the line the edge veins follow. The envelope confines flecks, agents and the film, so the played silhouette is the waveform at any age.
- Film: drawn analytically at the envelope with a 1 pt brighter rim (darker in light mode). It covers the whole played side, so loudness stays readable in the far past.
- Flecks: jittered grid (about 5 pt); a fleck exists where `spec(x, band)` times loudness beats a hashed threshold; distance from the centre line = frequency (bass in the middle, large; highs at the edge, small).
- Age = seconds since heard, normalised by `clamp(0.45*dur, 30, 600)` s. Age drives sensor reach (0.6x to 2.6x), trail memory, the y leash (10 to 50 px), how many agents stay active (`0.9 / (1 + age/40 s)`), the mip level the body is drawn at and the settle time.
- Loudness: the share of active agents per column is `0.35..1` by envelope height, so quiet passages carry less vein mass. Edge veins exist only where the envelope side is above about 0.3-0.55.
- Minimum network: the diffuse pass adds a weak source along each (smoothed) envelope edge once age is above 0.08-0.4, and along a wandering centre line above 0.35-0.8. It is part of the trail, so agents join it and the tubes merge with the real network.
- Tonal strength (row 4.z) widens the sensor angle 22 to 45 degrees.
- Colour: by band share of the column (row 2) plus height in the envelope: ochre where bass rules and on the centre line, sulphur in between, lime where highs rule and at the edges. The film is tinted the same way, weaker.
- Kick wave: `bulge(d)` = high-passed bass + onset from `fineFeat` at time `t - d/420 pt/s`, 3 taps wide, with `d` = distance behind the cursor + 1.3 x distance from the centre line: the wave is a chevron that runs down the trunk first. It brightens the veins (strongest on old trunks) and swells them a little. Stateless, exact after a seek; a drone gives no wave. Paused: a slow 0.2 Hz sine breath.

**Cursor.** Agents cannot pass `u.pos*u.w`; a 1.5 px HDR line with a warm halo sits on it. Flecks within 40 pt ahead glisten. Agents that hit the front turn back into the body and new agents spawn spread over their leash, so no ladder of vertical veins forms at the front. Hover: pale hairline at the mouse.

**Seek.** Forward: the front runs from `seekFrom` to `pos` in 0.5 s, agents wake behind it, and "now" for ageing (agent share, reach, leash, mip, sources) eases over 1.5 s instead of jumping, so the old body does not swell. The settle filter is fast (0.07 s) during that time. Backward: agents right of the cursor die at once, their trail decays with a 0.2 s half-life, flecks reappear. Opening mid-track is the same as any still: all state is zero, network formed in 1-2 s (every still in out/12 is 3 s after zero).

**Technique.** Agent simulation after Jeff Jones, "Characteristics of pattern formation and evolution in approximations of Physarum transport networks" (2010); popularised by Sage Jenson's write-up. Buffer `agents` 200k x (x, y, heading, alive); home column from the golden ratio sequence, home band hashed; leashed to home (80 px in x). Passes: once, `bakeEnv` (4096x1), `bakeCells` (at most one fleck per grid cell, 2048x32), `bakeFood` (half resolution), `bakeBands` (band sums per track column) and `bakeGrain` (agar and film mottling, full size, 4 bytes a pixel); then every frame two substeps of compute `move` (3 sensor reads of trail + food), `deposit` (additive points), `diffuse` (3x3 blur, age-dependent decay, edge/trunk sources, clamp at 1.2); `settle` (body = exponential average of the trail, time constant 0.1 s fresh to 0.5 s old: removes the grain of sparse old agents); mipmaps of `body`; `compose`. Compose: B-spline bicubic of `body` at a continuous mip level 0.45 + 1.2 x age, threshold relative to the local mean (level 4.5+) with a floor that rises with age (0.04 to 0.10) so faint halos never become blobs, skipped where the mean is zero (ahead of the front, outside the envelope), hemispherical tube height, normal from forward differences one mip texel wide, wrapped diffuse + transmission + a small broad highlight (waxy, not metallic), dark rim, shadow, flecks solid ahead / rings behind, ACES.

**Changes in the second round (after the judge's notes).**
1. Loudness in the past: analytic film at the envelope with a rim; edge veins and trunk are kept for good. Old regions are no longer a "trunk with thorns".
2. Lumps: settled `body` texture, trail cap 6 -> 1.2, lower mip slope (2.3 -> 1.2 per age), threshold floor, wider normal step. Old trunks are smooth tubes about 10 px thick.
3. Seek: agent share uses the eased age too; settle is fast during catch-up. At 1.0 s after a forward seek the old body shows no blobs.
4. Colour: ochre / sulphur / lime by band and height; gloss default 0.6 -> 0.35 with a broader, weaker highlight.
5. Kick wave: brightness wave, chevron shaped, 3-tap soft front.
6. Ladder behind the cursor: front reflection, spread spawns, onset cross-stripes removed.
7. Envelope: rms-weighted instead of peak-weighted (the thorns are gone), baked into a 1D texture (it was sampled several times per agent and per pixel).

**Limits / known weak spots.**
- The edge veins and the trunk are seeded by a source, not found by the agents alone. On calm, long tracks (c) the oldest part is close to "three lines with a few droplets": readable, but the least alive part of the picture.
- The film edge has a fine fringe on beat-heavy music (track a): per-beat rms steps. It is data, but busy.
- Short isolated droplets appear in old, quiet regions where a fragment just passes the threshold.
- The kick wave is modest at the default (0.3). At `pump` 0.6 it is clear but restless on 140 bpm material.
- Paused state (`simRate` 0.2, sine breath) is untested: the CLI has no pause.
- Substeps are per frame; `simRate` scales step, deposit and decay with dt, clamped to 0.25-2, so below 30 fps the organism slows down. Not tested at other frame rates.
- At 900x60 the network is coarse: trunk, edge veins and a few loops. The age gradient is still visible but short.
- Light mode: the film is pale; the veins carry the picture.
- The technique is well known; the originality is the food layout, the envelope-bound pruning to trunk and edge veins, and the kick wave.

**Cost.** 4000x260: median 1.02-1.17 ms in stills, lowest 1.02 (M5 Pro, other renders running; video runs under load showed 1.6-1.7). 1800x120: 0.42-0.52 ms. Warm-ups of 150 s (a) and 240 s (c) stayed stable.
