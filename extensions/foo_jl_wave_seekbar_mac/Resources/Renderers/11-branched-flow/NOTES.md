# 11 Branched Flow

**Idea.** The cursor is a slit. It fires a sheet of up to 1024 rays into the music that has not been played yet. The medium is weak
and smooth, made from the coming spectrogram, so the sheet does not blur: it folds into caustic filaments that fork again and
again (branched flow, the way tsunami energy or electrons in a 2D gas split into branches). Left of the cursor is the
"exposure": the same beam launched from 92 stations along the track and summed once, shown as a warm silver print.
Past = monochrome photograph, future = coloured moving light, far future = dim frosted relief of the medium.

**Data mapping.**
- Medium V(x, y): y = log frequency mirrored about the centre (bass at the centre), V = spec^0.8 minus 0.85 x that band's
  mean over the track (so the constant bass hill does not push everything outwards), upper half weighted by rmsL, lower by
  rmsR, times (0.3 + loudness), blurred 6 columns x mix(10, 4, centroid) rows. Stored with dV/dy in `pot` (2048x256).
- Waveguide: a smooth peak-hold envelope (power mean, sigma 30 columns), L up, R down, scaled so the 95th percentile of the
  peaks is 0.9 of the half height. Rays feel a soft wall there. The exact envelope is a mask on top: light is fully visible
  inside the waveform, 22% outside, so the real spiky shape stays readable while rays stay smooth.
- Ray map per step: p += (-eps dV/dy - wall) dX; p *= exp(-0.12 dX); y += p dX (kick and drift, units of half heights).
- Brightness: ribbons between neighbouring rays carry constant flux, so intensity = flux / separation; folds light up.
  A 1 px anti-aliasing skirt with exact energy normalisation bounds the peak without a clamp.
- Launch power per ray: live spectrum at the ray's band (floor 0.25) times a fixed per-ray "fibre" factor.
  Launch colour: warm (bass, centre) to cool (highs, edges); folds mix to white.
- Launch tilt: Hann-weighted mean of the live waveform + stereo balance, eased (state buffer).
- Onset packets: brightness at distance d is multiplied by the onset strength d / (0.6 strip widths per second) ago, read
  directly from fineFeat, so every onset runs outwards along the branches.
- Plate: per station, 384 rays x 384 steps with that moment's spectrum, weight fade-in * exp(-d / 0.1w) * smoothed loudness.
- Paused: tilt eases to 0 and power to a flat 0.4. Seek: old tree kept in `ghost` and faded in 0.15 s, new tree grows in
  0.45 s (step limit), plate develops / bleaches along a front at 3 widths per second. Hover: hairline + a lens that shows
  the print waiting there.

**Technique.** State buffer (signature, stations done, envelope scale, tilt, play, 128 band means). Bake when the signature
changes: `bandMean`, `potH`, `envBake`, `potV` (all early-out otherwise). Plate: 2 stations a frame, `plateRays` compute ->
`ppath`, additive ribbons into `plate` (46 frames, nearest to the cursor first). Every frame: `rays` compute (up to 1024 x
448 steps) -> `path` r32f; `beam` instanced triangle strips, additive into `live`, only as many rays and steps as the
width uses and none past the end of the track (`counts`; 511 strips x 640 vertices up to 2000 px, 1023 x 896 at 4000).
What is the same for all rays at a step, and for all steps of a ray, comes from two small tables; mipmaps for glow;
`compose`. Light mode: cyanotype (prussian blue absorption) for the plate, subtractive inks for the beam.

**Changed from the concept, and why.**
- Rainbow ramp replaced by warm-to-cool (ember, gold, cyan, blue): the full spectrum read as a pastel flag.
- Waveguide is a smooth peak-hold envelope and the exact envelope is only a visibility mask. Confining the rays to the
  exact envelope (first try, in envelope-normalised coordinates) made every ray a copy of the waveform outline.
- Per-band mean removed from V; kick strength is about 10x the concept's (EPS0 0.5), tuned on tracks a and c.
- A contrast curve (lum / (0.7 + lum)) before the glow keeps the unfolded sheet dim so only the folds carry light.
- Packets are a delayed read of the onset track (same result as the closed form over 8 onsets, no loop), speed 0.6 w/s.
- Plate: 384 rays, 92 stations (8 before x = 0), each fades in over 0.03 w so no station seams; base tint inside the
  envelope so the played waveform reads as a body. Plate weight uses the 1 s loudness.
- `path` is r32f (half floats quantise ray separation).

**Second round (after the judge's notes).**
- Ray count and steps follow the target width: 1024 rays x 448 steps at 4000 px, 512 x 320 at 1800 px (`nRays`, `nSteps`).
  The beam draw (vertices) was the cost, not the ray compute; 448 steps look the same as 768. Stills now 1.25-1.4 ms at
  4000x260 and 0.6-0.9 ms at 1800x120.
- Phase screen at the slit (`screenStep`, buffer `scr`): every ray leaves with a small sideways push. Two parts: the live
  waveform across the slit, band-passed (L above, R below), and six ripples, one per spectrum band (bass long, highs fine),
  drifting slowly. Soft-limited to 0.2, eased at 16/s, zero when paused. The sheet now folds from the slit on c and b and
  earlier on a, and the tree is no longer mirror-symmetric. Scaled by the Whip parameter together with the tilt.
- Onset packets travel in the alpha channel of `live` and brighten only the filaments in `compose`; a hue-preserving cap
  follows. The white column blobs on track c are gone.
- Envelope has a soft knee above 0.7 with a ceiling of 0.96: loud peaks keep their shape and 4% headroom.
- The beam fades with the 1 s loudness and stops at the end of the track.
- Cursor line is 1.7 pt over the full height; in light mode it is a dark core. Light-mode ink is 1.25x, 1.4x more again at 900x60.
- Glow octaves slightly lower (0.32 / 0.22).

**Limits / weak points.** See the report. Paused state is untested in the lab (no flag for it offline).

**Credits.** Branched flow: E. J. Heller et al.; Patsyk, Sivan, Segev, Bandres, Nature 583 (2020); kick-and-drift ray maps
(Metzger, Fleischmann, Geisel). ACES fit from common.metal. No code copied.
