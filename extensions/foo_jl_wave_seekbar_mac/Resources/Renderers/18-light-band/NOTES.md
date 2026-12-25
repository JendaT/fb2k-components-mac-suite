# 18 Light Band

**Idea.** A lacquer disc cut from the track and lit by one lamp that sits on the cutting stylus. No waveform is drawn on the played side: it is the band of light the cut grooves reflect, and its height at each x is the level there. The lamp is the show: a white-gold specular core at the stylus, and away from it the groove stack works as a diffraction grating, so the band turns into rainbow rings centred on the lamp. Ahead of the stylus the lacquer is uncut: black, smooth, one soft reflection of the lamp, and the cutting plan as one thin line. The cursor is the lamp and the cutting point in one.

**Data mapping**
- Band half-width per column and channel (upper half L, lower half R): `0.76 * gain * (rms / p95 rms)^0.8` of the half height; a silent groove is one thin line.
- Sparse glints beyond the band reach out to the peak (`0.95 * (peak / p95 peak)^0.8`), more of them where the crest factor is high.
- Inside the band: the spectrogram, bass at the centre line and treble at the band's edge, as a 0.62-1.37 brightness factor, so loud passages keep structure.
- Groove pitch: 2.2-5.5 device px at scale 2, from the 4 s loudness looked ahead (the preview head) and smoothed.
- Diffraction: `g = 0.30 + (0.5 + 0.5 * pitch / 3.2) * theta * 1.5`, orders 1-6 of an analytic spectrum summed; `theta` grows with the log of the distance to the lamp (x mostly, y a little, hence rings). Wider pitch (louder music) = more orders per distance, so section changes shift the hue. Between orders and beyond order 6 the light is neutral.
- Lamp light: core `exp(-dist / 3 % of the width)`, widened up to 70 % by the bass envelope; skirt `1 / (1 + (dist / 11 %)^2)`; floor 0.24 so the whole played part stays readable. The band's own light goes through a shoulder (`x / (1 + 0.55 max)`), so grooves stay visible in the core.
- Live: each onset is sent out from the lamp along the grooves at 0.42 strip widths per second (read back from `fineFeat` at `t - dist / speed`, no state): a white front with a short tail that also pushes the rings outward. Lamp height follows the bass envelope and shifts all rings. Lamp intensity follows loudness.
- Unplayed: lacquer 0.004, lamp reflection near the stylus, plan line exactly on the band edge of the coming music (joined across steep steps), a 1.6 % fill inside it. The line is brighter near the lamp.
- Cursor: hairline over the full height; white-hot point on the centre line with a horizontal flare; a coil of swarf (16 px radius at scale 2, 150-340 px long by the high band, longer after a forward seek) that spins while playing, white at the point, orange, then copper.
- Seek: the lamp swings from the old place to the new in 0.5 s and lifts on the way; the hairline is at the new place at once. Forward: the skipped range is cut behind a wedge-shaped front (3 strip widths/s, centre outward). Backward: the lacquer closes over it behind a mirrored wedge (edges first).
- Hover: a hairline and a brighter plan line around the pointer.
- Light mode: silver disc. The band is saturated iridescence (same rings), white near the stylus; the unplayed part is plain silver with a dark plan line; swarf and hairline are dark.

**Technique**
- `prep` (1 thread): 95th percentiles of rms and peak from 64-bin histograms; bass envelope from `fineFeat`; eased high band and loudness; seek swing. `bake`: `stat` 4096x2 rgba16f. Both heavy parts run only when a fingerprint of the track and the gain changes or the texture was cleared.
- `windCoil`: the 110 steps of the swarf coil, once a frame, for the pixels around it.
- `surface`: one fragment pass into rgba16f with mips; alpha carries glint, point and swarf light for bloom. Groove lines are two cosine harmonics of the stack coordinate, each attenuated by a Gaussian prefilter of the full gradient, so they fade to the mean before they can beat with the pixel grid. Band = super-Gaussian (power 3) of height / half-width, its edge broken per groove by two octaves of hashed 1D noise. Glints: one candidate per groove and 9 px cell. Swarf: a 110-segment polyline of a helix projected with a tilt (so it shows loops), only inside its bounding box.
- `image`: scene + three mip levels of bloom.
- About 9 texture reads and 10 `fineFeat` reads per pixel. GPU median 0.33-0.45 ms at 4000x260.

**Changed in the second round (after the judge's notes)**
- Even gold band replaced by core + skirt + floor; the separate rainbow rails are gone, diffraction covers the band.
- Green-magenta plan film, scribed groove lines and locked grooves removed. Lean parameter replaced by lamp reach.
- Red heated zone removed; point, flare and a larger coil instead.
- Backward seek is a wedge like the forward one.
- Mean luma of the played part on track c at 65 %: about 0.25 (8-bit, was 0.30); the band itself is no longer uniform.

**Sources**
- Buchmann and Meyer, light-band method for measuring recorded velocity on discs (1930): width of the reflected band is proportional to the recorded velocity amplitude. Taken from secondary summaries; not checked against the original paper.
- Variable-pitch cutting with a preview head: https://microgroove.jp/2024/04/vinyl-all-analog-cutting-vs-digital-delay-line-en/
- Grating equation for the orders; glints as samples of a slope distribution (microfacet / glint rendering literature). No code taken from anywhere.

**Limits**
- Keeps all device pixels at reduced quality (`nativeResolution`): at 1.5 pixels a point the grooves fall under the prefilter and are gone.
- The grating angle is a design choice (log of distance), not a traced geometry; dispersion is compressed.
- Far from the lamp the hue is nearly constant over long stretches (red or green blocks on a long played part), and hue steps at section changes are fairly abrupt.
- On dense tracks (a) the band is combed by the per-column level, so the rings are less clean than on b and c.
- The travelling onset fronts are soft; on a steady four-on-the-floor they read as a shimmer more than as separate pulses.
- The plan line on the unplayed side is an ordinary outline; it is the least original part.
- Light mode is loud: pastel-to-neon rings on silver. Its cutting point is a small orange dot.
- Swarf partly covers the band just behind the stylus.
- After a seek the core is away from the stylus for up to 0.5 s (lamp in transit).
- Paused state is written (lamp steady, no fronts, swarf still) but not rendered: the lab has no pause flag for stills.
