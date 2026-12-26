# 06 Reference Beam

**Idea.** The waveform is a luminous slit lit from behind by a laser. The strip shows the light diffracted above and below it, computed for real (Fresnel propagation, three wavelengths). Every section of the track sits behind its own prism, so its light leans left or right and neighbouring sections cross or part. The played side is laser-lit: sharp caustic filaments in amber and white on violet. The unplayed side is the same field under a lamp (an extended source): a soft violet shadowgram that is sharp at the slit and blurs with height. The cursor is a point source; its ripples interfere with the field and run out over the strip.

## Second pass (after the judge's review)

- **Waveform.** The thin plate is gone. The waveform itself is the slit: L up, R down from a line at 58% of the height, peak shell plus rms core, up to 0.16 h each side (0.32 h in all), normalised to the 95th percentile of the track's peaks (rms core to the 95th percentile of rms).
- **Loudness shapes the light.** How far the light reaches is limited by the 1 s loudness (also normalised to its 95th percentile): reach = waveform half-height x (0.7 + 3.2 x loudness), cut-off exp(-(y/reach)^3). The light field is a large soft silhouette of the track. Aperture intensity is (rms/p95)^0.64, so quiet tracks are lifted. The lens phase is now relative to local loudness, so quiet passages get caustics too.
- **Unplayed side.** Partially coherent: the average of |U + R|^2 over 9 source angles (+-0.11 rad, Gaussian weights). Under a tilted source the Fresnel field shifts sideways by z x angle, so this is 9 shifted reads of the baked field. Level 0.5 by default. The spread is (1 - coherence) x 0.11, so at the cursor (and under the mouse) the shadowgram pulls into focus continuously.
- **Lean.** Each section adds a linear phase ramp (a prism): sign alternates with the section index, size 0.55..1 by section kind, up to about 30 degrees on screen (0.42 rad at most in field units). Sections show as chevrons; at boundaries the beams cross (fine fringes) or part (dark wedge). The baked field is stored with the local prism carrier removed, so it interpolates smoothly and the reference rings stay centred on the cursor.
- **Colour.** Amber / white / violet on near black (theme background x 0.4). The three wavelengths map to amber, a little green, and violet, which sum to warm white; the luminance ramp goes violet, amber, white. Unplayed is desaturated violet to lavender. Dispersion is now +-12%. The theme accent is no longer used.
- **Cursor.** Bright line about 1.5 pt wide over the full height with a short amber glow, HDR node and streak on the slit. Rings: reference amplitude 0.22-0.36 against a field of about 1, falling with exp(-r / 0.42 w); the ring pitch grows with distance (phase is r0 log(1 + r/r0), r0 = 150 px), so far rings are broad bands that travel fast instead of a fine picket that aliases.
- **Motion in the carpet.** Onsets push the caustics outwards from the cursor (a sideways shift of the field read by onset(t - r/v), v = 0.35 w/s), plus a very small slow sway. Both ease to zero when paused.

## Data mapping

- Aperture per device column, complex: amplitude = min(rms_c / p95, 1.6)^0.32, slightly dipped between onsets; phase = lens (42 x (g6 - g22) / (g22 + 0.12), g = Gaussian-smoothed loudness row 2.w over 6 and 22 px, clamped to +-7 rad) + onset (1 rad) + prism ramp (sum over `segs`). L feeds the upper field, R the lower.
- Field U(x,z) = (lambda z)^-1/2 sum a(x') exp(i pi (x-x')^2 / (lambda z)), Gaussian window, |x-x'| <= 0.5 lambda z + 2, z = 3/lambda_blue .. 200 px mapped over the available height on each side.
- Played: |U + R|^2 per wavelength + 10% incoherent bed. Unplayed: the 9-angle average of the same.
- Section boundaries: small ticks on the slit line.
- Seek: old source decays (0.3 s) while the new rises, both boosted briefly; the coherence front travels from seekFrom to pos in 0.45 s, turning lamp light into laser light (or back). The field does not depend on pos; nothing rebuilds.
- Hover: within about 100 px of the mouse the lamp light becomes laser light, plus a hairline.
- Pause: ring phase speed, reference amplitude, onset push and sway ease (0.15 s); 30% of the reference stays.
- Light mode: the same intensity as ink density on paper, sepia played, grey-violet unplayed, waveform dark brown / grey.
- Params: Wavelength, Reference strength, Fringe pitch, Dispersion, Unplayed level, Lens depth, Lean (was Onset ripple), Ring speed.

## Technique

Passes: `ctl` (1 thread: signature, 64-bin histograms for the three 95th percentiles, block order nearest-cursor-first, pause easing, ring phase) -> `aperF` (complex aperture, w x 1) -> `tiltF` (prism carrier cos/sin and angle, w x 1) -> `bake` (compute, 128 columns per frame, symmetric tap pairs, up to 230 pairs) -> `image` (9 bilinear reads of each of the two field textures under the lamp, one where the light is coherent).
Textures: fieldRG rgba16f (re, im of red and green), fieldB rgba16f (re, im of blue, incoherent intensity, baked flag), aper, tilt.

GPU at 4000x260: settled median 0.24-0.58 ms in stills depending on what else was rendering (lowest seen 0.22); 0.93 ms median in the video run, which includes the seek. 1800x120: 0.10-0.18 ms. Bake frames spike to 5-10 ms for the first 32 frames (about 0.5 s) after a track, size or bake-param change; not measured on an idle GPU.

## Limits, honest

- No Talbot lattice. What you see is caustic filigree from the lens phase and the prisms; the regular weave on track a is its bars.
- Far from the cursor the played side moves only by the broad travelling ring bands and the onset push; it is calm, not busy.
- The lean is decoration in the sense that its direction is arbitrary (alternating); only where it changes is data (section boundaries). With few sections (track c has 20 over a long track) the chevrons are wide.
- The reach limit and the colour ramp are display-side, not physics.
- On track a the rms core is thin against the peak shell (it is a high-crest track); the peak shell carries the shape.
- At 900x60 the unplayed side blurs into vertical haze above the waveform; structure is visible mainly near the slit.
- Ring bands near the cursor are strong on the played side and can read as the dominant texture within about 200 px of it; "Reference strength" turns them down.
- The 9 source angles can show as faint repeated copies of a strong filament on the unplayed side.
- Light mode: unplayed is still pale, the cursor is a plain line.
- Pause and live resize not tested (no lab switch for pause; each resize step restarts the 0.5 s bake).
- Memory: two full-size rgba16f textures (about 17 MB at 4000x260).

## Credits

Fresnel (paraxial) diffraction integral, caustics of a phase screen, partial coherence by source-angle averaging (van Cittert-Zernike picture), inline (Gabor) holography with a point reference. No shader code taken from anywhere.
Sources: https://physicsworld.com/a/quantum-carpets-carpets-of-light/ , https://arxiv.org/html/2603.27569 , https://en.wikipedia.org/wiki/Talbot_effect
