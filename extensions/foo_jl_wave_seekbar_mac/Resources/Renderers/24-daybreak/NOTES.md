# 24 Daybreak

Category: Cosmos. A Mandelbox city on a planet, seen from low orbit; the cursor is the sunrise.

## Picture
- **Skyline**: spires on a straight baseline, their tops the loudness. In front of them two terraces of large carved blocks, a quay, and open water that takes the long shadows by day and mirrors the lights by night.
- **Played**: day. Stone in raking sunlight with blue shadows, golden near the sun, pale further back.
- **Unplayed**: night. Dark blocks, windows and glowing streets, beacons on the highest spires, traffic. Only the tips near the cursor catch the light.
- **Behind**: the planet's own curve with a bright line of air on it, its districts and avenues, stars, a ringed neighbour world whose lit side looks at the sun, shafts of sunlight over the roofs.
- **Light mode**: pale haze, the played city white with blue shadows, the coming one grey in mist with amber windows, cursor in the theme's hot colour.

## Data mapping
| what | from |
|---|---|
| spire height | peak of both channels over the spire's own lot (6 pt or less at 130 pt), scaled so the 98.5th percentile reaches 93 %, at most 3 times; soft limit above 85 % |
| terrace height | the peak envelope smoothed over about a third of a strip height, times 0.62 or 0.36 and a random factor; some front lots are open squares |
| the fractal, per district (0.87 of the city's height wide) | turn from the key, fold from the kind of section, position from the brightness, each read once at the district's centre |
| plots, neighbour world, the rest of the chance | the track's own number, made from its length and energy: no two tracks get the same city |
| windows | `spec` at that moment; the storey is the band, lows in the streets (orange), highs at the top (blue). Near the cursor they glow with the eased live spectrum, each by its own amount |
| street glow, lights in the water | the same bands |
| stone tint | kind of section |
| sun height | smoothed loudness at the cursor, so it stands about on the roofs |
| sun corona, beacons | bass, beat |

## Cursor and seek
- Line of 1 pt at exactly `u.pos * u.w`, with a dark (light mode: white) edge.
- The sun's elevation grows with the distance behind it: shadows are long at the cursor and shorten as it moves on.
- Seek: the line jumps, the sun runs after it in 0.6 s. The light is a function of `pos`, `seekFrom` and `sinceSeek` only.
- Paused: traffic, corona and beacons come to rest, windows go back to the stored spectrum.

## Technique
1. `ctl` counts the bake and makes the track's number, `easePass` smooths the live spectrum in 64 bands (70 ms up, 0.5 s down).
2. `cellsPass`, `rawPass`, `rowsPass`: districts, envelope per column, then lots of random width in three rows (stateless hashes). Wide lots are read in at most 257 strides.
3. `pyrPass`: the highest building in the next 2^n columns, 11 levels, per row.
4. `coarse`, `bake`: sphere tracing. Rays have no x component, so a pixel's x is its time and a building's cut is exact on the ray.
   The solid is the Mandelbox cut by the building's bounds, joined with a core inside them. 96 steps; 4, 6 or 8 iterations by the city's height; 4 samples a pixel up to 1.9 M pixels, 1 above.
   Every building is moved a little in the fractal, or its planes of symmetry cut grooves through the whole city.
   Stored: mean normal (a short one is a rough surface) and coverage, two horizon angles and occlusion averaged over the samples of the first hit's surface, orbit trap, depth of the first hit (20 bytes a pixel).
5. Horizon angles: a walk along x with steps of about a fifth of the distance (a twentieth from the water), each reading the highest building in the step. Shadows are then one comparison a pixel.
6. `airF` (quarter size): 28 steps from each pixel to the sun over the skyline. `image`: light from the stored values.

The bake is 320 blocks of 16x16 a frame with 4 samples, 512 with one, column by column: 13 frames at 4000x260, 46 at 8192x732, 113 at 5120x2880. The first frame draws only the coarse picture. The light pass knows from the counter which blocks are done and takes the coarse picture for the rest.
`settles` is 300; `ctl` stops counting after 290 frames, so a target too big even for that keeps its coarse picture there and shows no holes.
Signature: track, size, scale, Orbit height, Fractal size, Fractal fold. The other settings do not bake again.

A narrow panel compresses the light's distances, so that it also shows day and night. A tall one keeps the city low and gets more sky.

## Limits
- One height for both channels.
- The skyline is exact per lot, not per pixel: shorter dips disappear between spires, and a spire steps down from its peak to the edge of its lot.
- Shadows come from the buildings' bounds, not from holes in the fractal; on the water their edges are slightly stepped. Upward faces get the sun from behind and walls from the front, which is not physical but lights both.
- On loud tracks the spires hide most of the planet's edge.
- GPU at 4000x260: median 0.2-0.4 ms with other work on the GPU; the slowest frame while baking 3-9 ms, lowest of several runs 3-5 ms. 8192x732: median about 1.4 ms, slowest 7-14 ms. 5000x2600: about 3 ms.

## Sources
Techniques: Mandelbox and its distance estimate (Tom Lowe; the running derivative as discussed on fractalforums), sphere tracing (J. C. Hart), horizon mapping for shadows (N. Max), sliding maxima by doubling, screen-space light shafts,
ambient occlusion from a distance field (I. Quilez describes it). Written from memory; no page was opened and no code copied.
