# 08 Assay

**Idea.** The unplayed track is raw ore hanging in the air: a mirrored waveform of grey-violet rock with bass, mids and
highs mixed inside it as veins. The cursor is a cutting beam. Behind it the rock comes apart into grains that fall, sort
themselves by density and settle on the floor as a mountain range in three strata: gunmetal (bass) at the bottom, raw-sienna
sand (mids), a pale glass dust cap (highs). The pile's height at each column is the height of the wave that stood
there (times a swell factor, smoothed as poured material is), and the thickness of each stratum is that moment's spectrum.

## What you see

- **Unplayed**: rock, L above the centre line and R below, lit from the upper left, with a soft shadow on the back wall.
  Metal sits in the core, sand in bands, dust in the shell, with noisy vein boundaries, so the mix ahead can be guessed.
- **Played**: the poured pile on the floor in three strata: gunmetal nuggets (about 3 cells, with a specular facet),
  raw-sienna coarse sand (about 2 cells), and a pale translucent glass-dust cap of single cells. Glass grains glint; the
  glint phase is advanced by the highs, so the cap scintillates with the hi-hats and is nearly still without them.
  Tonal passages fuse some metal into cyan crystals.
- **Cursor**: a white beam over the full height at exactly `u.pos * u.w`, with a bright point where it enters and leaves
  the rock. Behind it, for about 80 pt, is the falling zone: the cut rock glows like embers and lets go from its
  underside upward, so it thins to a wedge; the grains fall as sparks with heat tails; the pile below grows as a second
  wedge and sorts itself. Both fronts are slopes, with the same angle on every track.
- **Kicks / onsets**: the onset history (weighted by bass) runs left through the played pile at 1.2 strip widths per
  second, lifts the top three grain rows by up to about 3 px and lights the crest. Near the beam, hot grains are thrown up.
- **Section boundaries**: no gaps. Each kind of section has a slightly different cast (+-7 % brightness) and where two
  kinds meet there is a slanted hairline fault through rock and strata.
- **Seek forward**: the whole skipped stretch lets go at once and comes down as an avalanche of embers, sorted in about
  0.5 s; the falling zone behind the new position stays. **Seek backward**: for 0.95 s the abandoned pile drains from the
  top down while the rock re-forms, glowing, from the core outward; the columns just behind the new position become a
  falling zone again.
- **Open mid-track / resize / new track / grain size change**: columns further back than the falling zone are written
  directly in their settled state; the zone is seeded as rock and starts to fall.
- **Hover**: a hairline, and within about 50 px of the pointer the rock shows its hidden materials at full colour.
- **Light mode**: a geological section on paper: flat mineral colours with dark outlines, the rock as pencil hatching.
- **Paused**: beam at 50 %, no blasts, no wave, no glint motion; grains in the air land, the rock wedge holds.

## Data mapping

| Data | Use |
|---|---|
| rows 0/1 peak and rms | rock extent per channel: `0.3 peak + 1.8 rms`, 1-2-1 over neighbouring cells, normalised to the track's 95th percentile, curve 0.75, times "Ore height" |
| the same, over 5 cells | pile height: smoothed, then an angle of repose over 2 cells each side, times a swell factor 1.24, soft-clipped at about 0.9 of the strip |
| row 2 bass/mid/high | strata thickness: shares relative to the track's own mean per band, averaged over +-8 cells, times the pile height smoothed over 11 cells; the dust cap takes the remainder, so the skyline's detail lives in the cap |
| row 4.z tonal strength | share of metal that becomes crystals |
| row 3.z flatness | more jitter in the rock's material boundaries |
| row 4.w segment kind | cast per section, faults where the kind changes |
| u.high | speed and brightness of the glass glints |
| u.onset | blast (lift) of hot grains within 14 columns of the beam; flare of the contact points |
| fineFeat onset and bass history | tamping wave: `onset(t - distance / 1.2)` |
| u.bass (eased) | beam intensity |
| u.pos, sinceSeek, seekFrom | cut position, avalanche, reverse |

## Technique

- `sand` r32u at half resolution, one cell per grain: bits 0-1 material, 2 rock, 3-8 heat, 9-12 lift, 13 twin,
  14 crystal, 15-31 identity. Row 0 of each column is a marker (valid, rock, zone, settled, reversing).
- `bake` (1 thread): percentile and band means once per track, reset detection, beam contact heights, eased state,
  glint phase.
- `stepCols` (compute, **one thread per column**, in place). Unplayed columns are written once (analytic ore) and
  skipped. A played column keeps its rock cells until `distance behind the beam > zone * (0.04 + 0.74 * height in the
  rock from its underside + 0.22 * hash)`; then the cell becomes a loose hot grain. Because the rule is in distance, not
  time, the two wedges have the same shape on any track length. Swell: `pile count - rock count` grains per column are
  added (a released grain marked "twin" leaves a second grain behind when it first moves) or removed, chosen evenly
  along the column, so the count is exact. Then 4 sub-steps a frame of a 1D falling-sand rule: free fall with a steady
  per-grain rate (phase accumulator on the identity; metal 2, sand 1.3, dust 0.75 strip heights per second), heavier
  grains sink through lighter ones. When a column is at rest it is rewritten in closed form (a few grains at the strata
  boundaries change material), marked settled and skipped from then on. Active set: about 90 columns.
- `prep` + mipmaps: occupancy, heat, airborne and rock at grid resolution. One offset mip sample gives directional
  occlusion (key light and wall shadow); other mip samples give bloom and dust haze.
- `image`: the cell, its 4 neighbours, 3 mip samples. Settled metal and sand are shaded through a jittered Voronoi
  (pebbles with a lit side, a dark gap and a specular dot), dust as single beads blended 60-85 % over the wall. Empty
  cells up to 3 above a falling grain draw its heat tail. Rock in the zone: ember glow plus a bright underside.

GPU at 4000x260 (M5 Pro, other agents rendering at the same time): median 0.31-0.58 ms in `--at` renders, **1.3-1.36 ms
in `--video` renders** (all three tracks, also over the clip with the seek), 0.30 ms at 1800x120 in video. The compute
kernel is the cost: about 90 serial column loops; with 10 sub-steps it was 1.8-2.0 ms, hence 4.

## Changes after the first review

1. Poured pile: 5-cell skyline, angle of repose, strata from an 11-cell height so their boundaries are smooth curves,
   pebbles of three sizes with lit sides. 2. Swell factor: the pile now reaches about as high as the ore's peaks.
3. Raw sienna, gunmetal with specular facets, translucent glass with glints driven by the highs. 4. Falling grains have
   heat tails; white clipping reduced to the beam itself and the freshest sparks. 5. Tamping wave lifts the top three rows
   up to 3 px. 6. Section gaps replaced by casts and slanted faults. 7. The falling zone is two slopes on every track.

## Deviations from the concept (and why)

- **No 2D Margolus automaton, no sideways motion.** Grains only move within their own column, so the time axis is never
  smeared. The angle of repose is applied to the pile's target height (closed form), not simulated.
- **Mass is not conserved 1:1**: broken rock swells by 1.24 and the skyline is smoothed, so columns gain or lose grains
  when they are cut. The dust cap absorbs the difference.
- **Settled columns are snapped to the closed form.** A few grains change material at that moment; it happens behind the
  falling zone and I could not see it in the clip.
- **Shares are relative to the track's mean spectrum**, so every track shows all three strata.
- **Bass overhang** ahead of the beam is dropped; the beam lights the rock face ahead instead.

## Limits, honest

- On dense, spiky music (track a) the skyline is still busy; the data is spiky at 0.2 s per cell.
- The tamping wave's 3 px lift is hard to see in stills; the bright crest is what reads. Not judged in a live window.
- Glints with the highs were checked in clip frames only, not by eye against the sound.
- Right after a backward seek the columns behind the new position jump from full pile to wedge in one frame.
- Paused state, live resize, track change in the live window and `u.scale = 1` are untested (no lab switch, `lab live`
  not allowed). Grain size 4 renders.
- Light mode is flat; the falling zone there has pale gaps and plain orange grains.
- Strips taller than 500 device px get a larger grain automatically (the column array holds 256 cells).
- `u.frame` is a float: after about 77 hours at 60 fps the fall clock stops advancing.
- Track b's last 1 % shows vertical bars: the decoded file ends in garbage (lab reports FLAC errors).

## Credits

Falling-sand automata as a genre (per-cell materials with density ordering); Voronoi/Worley cells for the pebbles.
No code taken from anywhere. Sources read for the concept:
https://80.lv/articles/noita-a-game-based-on-falling-sand-simulation/ ,
https://futhark-lang.org/blog/2016-12-04-diving-beet.html
