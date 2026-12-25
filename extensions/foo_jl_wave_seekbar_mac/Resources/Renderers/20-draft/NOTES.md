# 20 Draft

Category: Matter. The track as sea ice in cross-section.

## Idea
Unplayed: an intact sheet, dark water under it. The cursor is the cut, with the sun standing above it. Played: the
same ice broken into blocks that tumble, ride the swell and let real shafts of light into the water.
The light of the cut is polarised, so near it the ice looks like a geologist's thin section between crossed polarisers:
every crystal lights up in its own interference colour, and the shafts below carry that colour down.

## Data mapping
- Draft (depth under the waterline): peak of both channels per 4.6 pt facet, scaled so the 95th percentile reaches about 61 %
  of the strip height below the waterline (soft limit above). The facet vertices are jittered; between them it is linear.
- Freeboard: a ninth of the smoothed draft (buoyancy), plus small ridges at strong onsets.
- Strata: each column's spectrum read upwards (lows at the keel, highs under the snow), averaged over about
  27 track columns, plus thin growth layers whose phase is bent by the same spectrum. Bubble chains at onsets.
- Block size: jumps of the peak envelope between neighbouring columns, relative to its level. Percussive = rubble,
  sustained = long slabs. The analysis `onset` row is normalised per track, so it cannot tell ambient from psytrance.
- Crystal colour: the retardation of each grain (240 nm up to about 1.8 um) follows the spectral centroid where the grain lies, plus
  a fixed offset per grain. Dark sound gives greys and straw, bright sound magenta, blue and green.
- The right channel's draft, smoothed, is a faint silhouette of more distant ice in the water.

## Cursor
- White line at exactly `u.pos*u.w`, widening into a beam under water. It lights the ice from inside on both sides.
- Blocks loosen over about 60 pt behind it. Every hit shakes the fresh ones and throws ice chips.
- Each onset sends two wave trains, closed form from the last 8 onsets: a swell through the rubble at 0.9 strip widths
  per second (blocks heave and rock, light focuses under crests), and a flexural wave through the sheet at 2.0 widths
  per second, which lights up hairline cracks. Those are the real future fracture lines. Strength follows how
  percussive the music is, so ambient stays calm.
- Paused: all of that eases out in about a second. The light in the water keeps drifting slowly.
- Polarised light: full at the cut, fading over about 230 pt behind it to a trace and over 55 pt ahead. A grain's brightness is
  sin^2 of twice the angle between its axis and the polariser. The polariser turns slowly with playback time (it stops when
  paused) and the axis turns with the block, so rocking blocks flash.
- The played part keeps a thin line where the keel was, with slightly brighter water inside, so the exact envelope still reads.
- Hover: a thin line at the pointer.

## Seek
Forward: a fracture front runs from the old position in 0.45 s and the blocks behind it tip and settle; the crystal colours travel with the front. Backward: the
blocks turn back into place, seams flash with frost, the light goes out, the sheet is whole after 0.8 s.
A function of x, pos, seekFrom and sinceSeek only.

## Technique
- Setup, only when track, size or a shape parameter changes: `profile` (4096x1), `layers` (blurred spectrogram),
  `fracture` (one thread walks along the track and places up to 1022 crack lines).
- Neighbouring blocks share their crack curves, so at rest they tile the sheet without a seam. The swap between sheet
  and blocks is therefore invisible. A block is one instanced quad, and `fracture` leaves their number (`counts`); its fragment shader tests the crack lines and the
  sheet profile in rest space, so any rotation is allowed. This replaces the per-pixel search over 81 Voronoi seeds.
- Blocks and sheet go to an `ice` layer (milkiness, edge light, spark, coverage), with mipmaps.
- `sunlight`, half resolution: 22 steps from each pixel towards the sun through the coverage of that layer. The shafts
  are the shadows of the actual blocks in that frame, and the same value lights the ice.
- `grain`: the blocks drawn a second time with only the crystal colour. The sheet computes the same function of rest space in
  `compose`. The light march averages this texture along each ray, which stains the shafts; under the unbroken sheet it is empty and not read.
- Blocks are up to 1.4 times larger, relative to the strip height, on low strips.
- GPU at 4000x260: median about 1.4 ms.

## Light mode
A section drawing: paper sky, blue washes, ink outlines, white shafts, cursor in the theme's hot colour.

## Limits
- Tilted blocks do not fill the original outline exactly; the thin keel line shows where it was.
- Crystal colours are per grain, so they show the brightness of the sound only roughly. They are an accent, not a scale.
- Peaks narrower than a facet share its maximum. This is a faceted envelope, not a sample-exact one.
- In the live app the swell crosses the strip in about a second; on narrow strips it is mostly felt as rocking.
- Pause behaviour and the HDR range were not seen (the lab has no paused render, PNGs clip at 1).

## Sources
Techniques: interference colours of birefringent crystals (textbook optics, three wavelengths), screen-space light shafts (radial occlusion marching), rigid pieces from a shared cut pattern
(https://gmtk.substack.com/p/how-games-do-destruction), waves in floating ice (https://arxiv.org/pdf/1309.6751). Neither page was
opened while building; they come from the concept. No code copied.
