# 09 Raked Ink (Craft)

**Idea.** The strip is a marbling bath. Unplayed: calm ribbons of ink, a striped agate. Played: the same ribbons,
combed by the music; every hit the stylus passed has dragged a tine through them. All of it is a closed-form
inverse map, so there is no simulation and no history: the picture is right on the first frame, at any position.

**Data mapping.**
- Ribbons: `spec` rows 3-122 pooled into 8 groups, bass at the centre, highs outside. Widths follow the energy share.
  Stack half-height = 0.05 + 0.87 * (RMS / loudest RMS)^0.8, left channel up, right channel down.
- The outline is pinned: comb displacement falls to zero at the envelope (`hold`), so the played ink is marbled inside
  its true shape. A thin bone (light mode: black) line marks the undisplaced envelope.
- Tines: local maxima of `fineFeat.w`, thinned, up to 1023. Pull = local ink height * bite / (1 + 0.16 * crowd).
  Bite is how much the level really jumps at the hit. A wide counter-bell keeps every tine zero-mean, so nothing drifts.
- Plumes: only the hit that leads its 90 px neighbourhood throws ink through the outline.
- `drive` = mean level jump over all hits of the track. Onsets are normalised per track, so ambient music has as many as
  techno; drive tells them apart. Low drive: broad sine-like swells, wide spacing, faint waves. High drive: sharp comb.
- Comb rule by segment kind % 3: alternating, one-way (nonpareil), pairs (bouquet). Section kind also picks two tints,
  eased over about 60 px. Horizontal comb travel is capped at 6 px.
- Stones: at most one ringed drop per 64 px, on the strongest tonal/onset moment, colour from the key hue. They fall
  after the combing, so they stay round and push the ink aside.
- Live: each ribbon brightens with the current level of its own frequency band, over the whole strip.
- Ground: 12 low-contrast ribbons continue outside the stack to the edges.

**Cursor.** A steel (light mode: madder) pin on a hairline at `u.pos * u.w`, dark meniscus, a thread of ink behind it.
The pin rides on bass and onset. A hit springs into place with overshoot in about 0.6 s. Every kick sends a ring wave
from the pin along the bath (strip width in 2.4 s): it lifts the ink, swings the comb it passes and carries a gloss band.

**Seek.** Forward: one stroke combs the skipped part in 0.45 s, stones popping up behind it. Backward: the tines are pulled
out again and the ribbons are clean. A ring from the touch-down point lenses the ink. Hover: a soft fingertip bends the
ink towards the mouse, with a dashed preview line.

**Technique.**
- Passes: hits collected in parallel, 256 fine frames a thread, serial choice of tines and stones among them, spectrum
  pooling, stacking (all baked once per size and parameter set, guarded by a signature), how far each stone has spread,
  per-column sums (tines, wave, section weights), one full-screen pass.
- Inverse order per sample: wave, touch-down ring, stones, horizontal comb, hover, tines and plumes, band lookup.
- The limits of comb and plume together keep the vertical map monotonic (no folds).
- Antialiasing: 4 rotated-grid samples through the full map; the map's gradient comes from the same 4 samples, and
  each sample is an exact box filter over the ribbons, so thin sheared ribbons fade to their mean.
- Light: every ribbon is a domed film; the normal is the map's gradient at the nearest border. Glints go to HDR.

**Limits.** Details inside the played ink are displaced (sideways up to 6 px); the outline, the unplayed part and the cursor
are column-exact, except where a plume or stone crosses the outline line. Pause settling is untested offline. More than
1023 tines (panels above roughly 9000 px) would leave the end uncombed.

**Credit.** Closed-form marbling maps: Aubrey Jaffer, "The Mathematics of Marbling" and "Dropping Paint";
Lu, Jaffer, Jin, Zhao, Mao, "Mathematical Marbling". Formulas only, no code copied.
