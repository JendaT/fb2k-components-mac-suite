# 03 Hysteresis

Black ferrofluid poured in the shape of the track. The cursor is a magnet: where it has passed, the fluid stands as a
forest of liquid spikes that stay. Unplayed: a calm black mirror that reflects two long strip lights.

Second version. The first one (a Swift-Hohenberg solver that grew a phase-locked hexagonal lattice) was judged as
"one stamped spike repeated, knurled metal, the stillest clip in the set". The solver is gone; see Deviations.

## What you see

- **Unplayed**: a dark liquid mirror in the waveform's silhouette (L up, R down). A dim overhead softbox gives it a
  steel-grey body; two strip lights (cool white, accent) lie across it as two thin lines. The meniscus at the outline
  bends them, so the outline is drawn by bent reflections, not by a white line. Near the cursor each kick sends a ring
  through the mirror and the live bass makes the lines wobble.
- **Played**: the same puddle erupted into glossy cones, seen at a tilt from the near edge. Loud places have wide, tall
  spikes several rows deep; quiet places a single row of small ones; near silence none. Bright music makes slender
  needles, dull music squat cones. Every spike has its own size, height and slight lean. The pool between them is
  agitated and breaks the strip lights into glints. Spikes carry a white streak, accent streaks and an accent rim, so
  played is the brighter side.
- **Section boundaries**: a lane with no spikes.
- **Cursor**: a 1.5 px white line (accent in light mode) at exactly `u.pos * u.w`. Within about 60 pt behind it the
  spikes form a crown: taller, leaning towards the magnet, lit in the theme's hot colour, pumping with the live bass.
- **Kick wave**: every bass kick starts a wave at the cursor that runs back through the whole played forest at
  520 pt/s: spikes rise up to 40 %, lean and light up as it passes.
- **Seek forward**: a front runs from the old position to the new one in 0.4 s and the skipped range springs up behind
  it, first as flat dimples, then overshooting. **Seek backward**: the abandoned spikes slump into the mirror.
  Settled in about 0.7 s.
- **Hover**: a faint line and a swell of the fluid under the pointer.
- **Light mode**: the same black fluid on the light tray with a soft contact shadow.

## Data mapping

| Data | Use |
|---|---|
| rows 0/1 peaks | fluid outline. Normalised to the track's own peak, curve 0.62, Gaussian convolution in a 4-norm |
| the same envelope at the spike's place | base radius (0.27..0.57 of the pitch) and with it the height; whether a spike fits at all |
| row 3.y centroid | slenderness: aspect 2.5..3.7, base 8 % wider to 14 % narrower |
| row 0.w crest | extra height |
| segs[] starts | spike-free lanes |
| row 4 key | hue of the accent light, low saturation, averaged over 1.6 % of the track |
| u.pos, sinceSeek, seekFrom | magnet position and the seek front |
| fineFeat bass (last 1.9 s) | kicks: peaks of the bass band that stand out of the 0.13 s before them; each one is a wave |
| u.bass (eased) | crown height and lean, magnet glow, wobble of the mirror |
| u.playing (eased) | crown, waves, ripples, ridge at the cursor |

## Technique

1. `bake` (one compute thread): peak normalisation once per track; every frame the eased play/bass state and the list
   of recent kicks (age, strength), up to 12.
2. `envPass`: the smoothed outline at display resolution (Nx1 texture).
3. `sitePass` (compute, 1024x16): one texel per site of a jittered hexagonal lattice (pitch 0.135 of the height, at
   least 8 pt). Decides from the track whether a spike stands there (its whole base circle must fit inside the outline,
   shrinking to half size at most, otherwise it is dropped), and its radius and aspect. State is one damped spring per
   site (amplitude, velocity) towards 1 behind the seek front and 0 ahead of it; that gives the eruption, the overshoot
   and the slump, and it settles by itself when paused. A fresh texture (open, resize) starts settled. The crown and
   the kick waves are closed form on top. Output: height, radius and apex lean per site.
4. `heightPass`: a height field in device pixels: meniscus dome + mirror ripples + for the 9 nearest sites an oblique
   cone (exact: the largest level whose shrunken, shifted circle still holds the pixel, a quadratic) with a flared
   foot and rounded tip + agitation of the played pool + hover swell. Mips are built for occlusion and the tray shadow.
5. `image`: marches the height field along a tilted view ray (28 steps + 4 bisections, soft silhouettes from the
   closest near miss), normals from the height field, Fresnel reflection of an analytic studio: overhead softbox, two
   strip lights, low far box, near accent wall, three upright tubes that draw the streaks down each cone. On erupted
   fluid only: accent rim, the light of the kick wave, the magnet's hot glow. Below the outline nothing is marched (the
   ray only leads further away from the fluid), and beside the fluid only the tray is shaded.

## Deviations from the concept

- **No pattern-forming solver any more.** The Swift-Hohenberg lattice was phase-locked, so it produced identical spikes
  that never moved, and it could not make spikes of different sizes. Positions are now a jittered lattice and the
  hysteresis is the per-site spring state: a spike stays up once the magnet has passed, and falls only when a seek
  takes the magnet back.
- **Puddle instead of a full tray**: the fluid exists only inside the waveform silhouette.
- **Tilted camera with a ray march**: from straight above glossy cones read as holes.
- Waves are triggered by bass peaks, not by the onset feature or the beat grid: onsets above 0.3 were rare on the
  psytrance track and the beat grid did not line up with the bass peaks.
- Spikes shrink to fit near the outline (down to half size) before they are dropped.

## Params

spikeHeight, wavelength (lattice pitch), field (spike size, +-30 %), gloss (F0), tilt (camera, default 0.5),
magnetPulse (crown, waves, ripples), accentLight, meniscus.

## Limits and known weak points

- Paused state (springs settle, crown and waves fade with the eased play state) could not be rendered offline; untested.
- Spikes in the far rows stand above the outline, so the played side looks a few points taller than the unplayed side.
  Tall crown spikes in the top row can be cut by the top of the strip.
- On the quiet orchestral track most of the fluid is thin, so there are few, small spikes; the shape is carried by the
  outline.
- The strip lights only show where the puddle is tall enough to reach them (about 20 % of full height); in thin
  passages the mirror is plain dark steel.
- Some speckle where the strip reflections meet the meniscus and in the kick rings on the mirror.
- A kick wave is clear within about 300 pt of the cursor and faint beyond.
- The hover swell is a simple lens bump.
- Changing `wavelength` re-seeds the lattice: all spikes move at once.
- Not rendered at scale 1.
- GPU at 4000x260: 0.42-0.55 ms median on still renders at the lowest, 0.7-0.9 with other renders running; the clip
  render reported 2.0-2.1 ms in three of five runs (0.9 and 1.1 in the others), while other agents were rendering; cause not isolated.

## Sources

- Rosensweig instability (normal-field instability of ferrofluids): https://en.wikipedia.org/wiki/Ferrofluid
- Richter and Barashenkov, two-dimensional solitons on the surface of magnetic fluids (the hysteretic spike):
  https://arxiv.org/pdf/nlin/0504009
- Height-field ray marching and Schlick's Fresnel approximation: standard techniques.

No shader code was copied.
