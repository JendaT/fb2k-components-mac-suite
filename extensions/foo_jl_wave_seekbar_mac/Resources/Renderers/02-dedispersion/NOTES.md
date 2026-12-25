# 02 Dedispersion (Signal)

**Idea.** The unplayed track is a radio signal that crossed a galaxy: low frequencies arrive late, so every
hit is smeared into a curved sweep, like a pulsar's dynamic spectrum. The playhead is the receiver. In the
zone before it the sweeps swing upright; behind it the signal is dedispersed, clean and in colour.

**Picture.** Upper lane (70 %): spectrogram, high frequencies on top. Unplayed: cold silver arcs on a dark
sky with a faint receiver noise floor. Played: the detections on a mostly dark sky: one gold hairline per
6 pt at the strongest broadband column, brightness by strength, plus key-coloured tonal threads above a threshold.
Lower lane: the stereo RMS profile (L up, R down) as a filled glowing body, never displaced, bright when played,
dim when not, with a faint crest line for the peaks.
Ticks on the divider mark section boundaries. Light mode: blue-black ink on paper, played pulses in the accent colour.

**Data mapping.**
- Pixel (x, y) reads the spectrogram at (x - D(x) g(y), f(y)); f = rows 4..124, g = cold-plasma delay
  (f^-2, normalised) over a frequency ratio `curve`. D = 0 at and behind the cursor, rises with a smoothstep
  over R = max(2.2 Dmax, 3 Dmax reach, 150 pt reach) to Dmax = dispersion x 6 % of the width. The map never folds.
- A compute pass (once per track, guarded by a signature texel) splits `spec` into a percussive part
  (broadband energy above its 17-column mean) and a harmonic part (ridges above their 15-row mean).
  Arcs are the percussive part; threads are the harmonic part, which a time shift hardly moves.
- Brightness x (0.35 + loudness at the source time). Arc tint: cold when tilted, warm when upright.
  Played threads: key hue (track row 4) folded into a cyan-violet band; pulses gold, whiter with onset strength.
- Noise floor: 2 px hash, amplitude from spectral flatness, re-rolled at 12 Hz (2 Hz paused), 3 looks averaged.
- Hairlines: a second once-per-track compute pass writes each column's broadband strength (mean percussive
  energy x share of the band it covers) to a 4096x1 texture. Per 6 pt cell the fragment pass takes the strongest
  of 8 samples, draws a 1 pt line there, gated and squared by strength / (1.25 x 95th percentile), lit along
  its height by that column's percussive spectrum.
- Profile lane: height = 0.8 x (rms / 95th percentile of rms)^0.7, so it fills the lane on any track; the crest
  line adds the peak above the rms. The percentiles come from a 1x1 pass (bisection, once per track).

**Cursor.** The coincidence line: 1.5 pt line through both lanes, brightest at the divider; along it each
frequency row glows with `liveSpec` (a live vertical spectrum). `u.onset` flashes the full height. Each recent
onset (found in `fineFeat`) drops a dot from the divider onto the profile's centre line. A triangle marks the
position at the bottom edge.

**Not in the concept, added because it looked better.**
- Arrivals: the onset envelope of the next ~0.7 s (held for about 4 fine frames, with its own additive warm light,
  so it also shows on dark sky) runs in from the unplayed side as bands of light, curved
  like the arcs, and reaches the line at the instant the hit sounds (one `fineFeat` read per pixel, stateless).
  A short echo leaves on the played side. This is the main beat-synchronous motion; the arcs themselves move
  only as fast as the cursor.
- Hover is a second, small receiver: the sky straightens around the mouse, previewing the signal there.
- Dmax breathes 2 % with the bass.
- Percussive/harmonic split instead of the raw spectrogram: the raw one is nearly saturated and the arcs drowned.
- Dropped: the separate glow pass. Bloom comes from a higher mip of the prepared spectrogram (one extra read).
- The 7-tap tangent streak became 4 extra reads at the same source time on neighbouring rows, which is the
  same thing (the arc's tangent is a line of constant source time).

**Seek.** D gets a damped term 0.5 Dmax exp(-t/0.14) cos(11t), signed by the seek direction, limited to
about 1.2 R around the new cursor: the sky there tilts and is upright again in about 0.4 s. A calibration pulse
leaves the new cursor at the same moment: a thin warm line that runs into the unplayed side and bends into the
local arc shape as it goes (it is drawn in source coordinates), gone in about 1 s. The source coordinate is
clamped to the track, so no blank wedge shows at the edges. Stateless apart from the prepared textures.

**Technique.** compute `prep` and `prepCol` (early-out unless the track changed) -> mipmaps -> 1x1 `mark`
(signature + percentiles, kept while the signature matches) -> one fragment pass. LOD from the map's Jacobian,
the arc slope and the rows per pixel, so compressed, steep or low regions do not alias. About 13 texture reads
per pixel in the upper lane on the unplayed side, 17 on the played one: each side skips the reads of the other. On strips lower than 130 pt the weaker arcs are thresholded away and the section
ticks and cursor glow shrink.
GPU at 4000x260: median 0.25-0.27 ms on tracks a, b, c (three runs); 0.13 ms at 1800x120.
(The first version measured 0.7 ms because the image pass was bound in a way that kept `prep` running each frame.)

**Credit.** Incoherent dedispersion as a per-channel time shift (Barsdell et al., https://arxiv.org/pdf/1109.0416).
Harmonic/percussive separation by comparing time and frequency averages follows the idea of median-filter HPSS (Fitzgerald 2010).

**Limits.**
- `spec` has 4096 columns for the whole track: on a 7-minute track one column is 0.1 s, so single kicks at
  140 bpm are 4 columns apart. Arcs are groups of hits, not always single hits.
- Ambient track c has almost no arcs; unplayed is dim threads plus noise. Calm, but the idea is nearly invisible there.
- Dense tracks: the played side has a hairline in nearly every 6 pt cell (a kick track has a hit in each), so it is
  a regular comb of varying brightness; calm, but less varied than on track b. The lane is close to a flat band on
  a loud track, because the 0.7 curve compresses it; breaks still show.
- The arrival bands are clear within about 100 pt of the cursor and fade beyond.
- The arcs move only with the cursor (about 10 px/s on a 7-minute track); beat motion comes from the cursor, the arrivals and the noise.
- Paused state could not be rendered offline (no option in the lab): untested. By code: arrivals and flash stop, noise slows.
- Track change in live mode is detected by duration + bpm; two tracks equal in both would keep the old prepared spectrogram.
- At 900x60 the far unplayed sky is sparse and a little hazy.
- Light-mode played profile is pale; the cursor flash and stamps in light mode were not looked at closely.
