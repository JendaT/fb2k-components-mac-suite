# 22 Hollow Moon

Category: Cosmos. The viewer stands inside a moon that the track has hollowed out.

## Idea
A hall of many aisles, side by side along the track. Every aisle is a ribbed vault that runs straight away from the viewer, above and, mirrored, below.
The open space between them is the waveform: L up, R down. Tracery cut from a pseudo-Kleinian set hangs in the arches as rosettes.
Unplayed: stars behind blue-grey stone. The cursor is the line where the gas ignites; behind it a nebula glows, the stone turns to brass,
the vaults to dark teal with gold stars, and small windows light up in the arches.

## Data mapping
- Window: peak envelope of rows 0/1, softened over 2 pt, scaled so that the 95th percentile reaches about two thirds of the half-height, soft limit
  above. Its edge is cut exactly, with a rim line that is weaker in quiet places.
- Aisles: shafts stand at the section borders (`segs`), except where that would leave a bay too narrow, and at uneven distances (0.66 to 1.34 of the mean) between them.
  A vault rises with the loudest place under it; how pointed it is follows a seed and the section's energy.
- Rosettes: one large one, a pair, or none in a bay; louder sections get large ones more often. Turn, size and cell of the fractal differ from bay to bay and between top and bottom.
- Gas colour: key hue (row 4), averaged over about 0.6 half-heights; plain green is passed quickly. Filaments are hydrogen red or oxygen teal, whichever
  contrasts. Density: the spectrogram, bass in the middle of the window, treble at its edge.
- Hits: the last eight onsets, each a shell of light that runs into the depth of the vaults near the cursor. Strength follows how much the peaks
  really jump there, so ambient stays calm.
- Bass: brightness of the gas and of the cursor's light near the cursor.

## Cursor, seek, pause
- White line at exactly `u.pos*u.w`, a line of light along the depth of the hollow: it lights the vaults on both sides, with soft shadows from the baked horizons.
- Seek: the line jumps at once; the ignition runs from the old place to the new one in 0.45 s, brighter while it runs. A function of `seekFrom` and `sinceSeek` only.
- Paused: hits and bass ease out in about a second; the gas drifts on slowly.
- Hover: a thin line at the pointer.

## Technique
- Rays have no x component, so a pixel's x is its time at any depth. A vault H(x) that runs along z is met by the ray at height v where 1 + z = H / v: shafts, arches,
  cross ribs, webs and their normals are exact formulas (`stone`), nothing is marched for them. H is a pointed arch of two circles, flattened where a bay is wide.
- `lace`: only the rosettes are marched, at most 48 steps, step factor 0.7, 5 or 8 iterations of box fold and sphere inversion closed by a plane, in mirrored cells.
  Iteration stops once the detail is finer than a pixel. Where the ray passes through, the vault behind is seen.
- Arches closer than five pixels to each other are lost in haze, cross ribs are left out before that and never get thinner than about two pixels.
- `coarse` (512 x 256, one sample) runs in the first frame and is drawn smoothed, with the exact window, until the fine blocks arrive. `fine` bakes blocks of 16 x 16 pixels from
  the left, at most 131072 pixels a frame: 4 samples a pixel (49152 pixels a frame) up to 1.9 M pixels, else 1. 4000x260: 23 frames, 8192x732: 47.
- No flag per pixel: `light` compares a pixel's block number with the count of finished blocks in `job`, so a new signature falls back to the coarse picture at once.
  The signature holds `u.w`, `u.h`, `u.scale`, p0 and p1. Settled passes read no value of the moment.
- Stored, 16 bytes a pixel: depth as 1 - 1 / (1 + z) (r32f); normal and occlusion; two orbit traps, coverage and lit openings; horizons towards -x and +x, rib (rgba8).
  All are means over the samples that hit, depth too: it only tints and dims, x and y come from the pixel. A short mean normal means a rough place.
- `light`: no fractal, no loops but the eight hits. Gas is a baked 2048x256 texture, periodic in x, sampled twice on a slant so that it does not repeat visibly, at an explicit mip level.
- GPU at 4000x260 (M5 Pro, shared with other programs): median about 0.3 ms after the bake; about 1.2 ms at 8192x732.

## Light mode
A section drawing: plaster and dark teal webs on paper, the played space in ink with its nebula, the unplayed space in slate blue with stars, cursor in the theme's hot colour.

## Limits
- The fractal is ornament: arches and ribs are built from circles, because a pseudo-Kleinian alone does not follow a waveform.
- The picture is rich; at 40 pt height ribs and rosettes are a few pixels wide, and window, rim and colours carry it.
- At 8192 pixels there is one sample a pixel, so thin ribs are stepped.
- For about 0.4 s after opening, the part right of the finished blocks is a blurred stand-in.
- With and without `settles` one lab picture was identical; the component's own `settle` check is still to be run.

## Sources
Techniques: pseudo-Kleinian sets (box fold with sphere inversion, shared on fractalforums.com by Theli-at and Knighty), sphere tracing (J. C. Hart), orbit traps,
horizon angles (N. Max), domain-warped noise, rotated-grid sampling; two-centred arches and quadripartite rib vaults from Gothic building, stars painted on a vault as in many chapels.
Known from general reading; no page was opened while building and no code copied.
