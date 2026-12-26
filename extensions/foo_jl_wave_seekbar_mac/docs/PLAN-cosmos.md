# Plan: four fractal designs, category Cosmos

## What will be done

A seventh render category, **Cosmos**, with four designs in which the track is a piece of cosmic architecture made of a 3D fractal (Mandelbulb and its relatives). As in every design, waveform, cursor and background are one picture, and it stays a precise seekbar.

| Nr | Name | Fractal | Track is | Cursor is | Unplayed / played |
|----|------|---------|----------|-----------|-------------------|
| 21 | Basilica | Mandelbulb | One long temple in open space, domes and buttresses grown from bulbs, its outline the envelope (L up, R down) | A white star inside the temple, inside a living Mandelbulb whose power and phase follow bass and harmony, seen through the building's openings, without a round frame | Cold moonlit stone, thin rim light / warm light from inside, through every pore and window |
| 22 | Hollow Moon | Pseudo-Kleinian (box fold + sphere inversion) | A hollowed moon cut open: the open space is the envelope, a window through ribbed vaults out into space, with a rim line on its edge | The line where the nebula ignites; kicks light the ribs in depth, away from the viewer | A field of stars behind dark ribs / a glowing nebula coloured by harmony, ribs in teal and brass |
| 23 | Shipyard | Folded Menger sponge (kaleidoscopic IFS) | A megastructure under construction, its hull the envelope | The assembly gantry: a bright welding line, sparks on hits | Bare truss, drawn from the stored fold edges / plated hull, lit ports that show the spectrum (one geometry, two ways of lighting it) |
| 24 | Daybreak | Mandelbox | A city that covers a planet, seen from low orbit; the skyline is the envelope over a straight baseline | Sunrise: the line between night and day, with the sun on it | Night: dark blocks, city lights by spectral band / day: long moving shadows, haze, warm stone |

Each has its own camera, light, palette and movement: nobody should take one for a variant of another.

## Steps

1. Lab reads the shipped contract (done: `LAB_RENDERERS`).
2. This plan gets one review by a fresh reader, then is corrected.
3. Four agents, one design each, each only in its own folder `Resources/Renderers/NN-slug/`. First version, look at stills and clips on all three tracks, second version.
4. The orchestrator judges all four side by side, sends corrections back.
5. Build, `check`, `settle`, `time`, memory and thread checks, self-test in a separate foobar2000.
6. Docs, README, changelog, website texts, stills and clips. Install. Not on main before the user has seen it.

## Implementation

**Cost.** Marching a fractal for every pixel of every frame does not fit in 2 ms at 4000x260. The architecture does not move, so it is marched once and lit every frame.

*Bake* (compute passes that settle):

- Writes plain textures (`access::write`, no ping-pong, no `read_write`, no fragment target): a ping-pong pair swaps after each pass, so tiles would land in alternate halves. All samples of a pixel in one visit. A small coarse texture is filled in the first frame; the full one has a "refined" flag per texel, and the light pass takes the coarse value until it is set.
- Fixed dispatch: `"threads": [512,256]` or less, mapped to compact blocks of 16x16 pixels. Never the whole target at once: on a slow GPU that is a hang. 4 samples a pixel up to 1.9 M pixels, 1 above; at most 96 steps, 12 iterations.
- Done within 60 frames at every size up to 8192x732, `settles` about 75.
- Progress is counted in the design's own buffer. Its signature holds `u.w`, `u.h`, `u.scale` and the settings that change geometry (two or three at most). The engine restarts its count on theme and tempo too, but does not clear the buffer: with the same signature nothing is baked again. A new signature redraws the coarse picture and clears all flags in the same frame. A settled pass may not read `frame`, `pos` or any value of the moment.
- Stores materials, not colours: depth in r32f (half floats band), normal, orbit traps, occlusion, coverage, and for lights that move along x two horizon angles (towards -x and +x) instead of marched shadows. At most 24 bytes a pixel.

*Light* (every frame): from the stored values only, no fractal evaluation. Cheaper while the bake runs, if possible: a quality switch draws 90 frames at once.

*Live part*: a true march of a moving fractal only in a texture of at most 256x256 at the cursor, 5 iterations, its bass and harmony eased in a buffer.

**Camera.** Rays have no x component: whatever the depth, a pixel's x is its time. Perspective only in y and z. The envelope is then an exact interval on each ray.

**Architecture out of a fractal.** The strip is about 15:1, a fractal is round. The fractal is tiled, folded or rolled along x and scaled by a smoothed envelope; repeats must not be recognisable as copies: rotation, power, fold and scale vary with the track's harmony, spectrum and sections. 

- A porous fractal does not reach its bounds: a solid core up to about 85 % of the envelope, relief above it, and a thin crest at the exact peak.
- Scaling by the envelope e(x): distance times e / (1 + |q| |e'|), q the scaled y, z. Smooth e over about one strip height with a floor of some pixels; the raw envelope only for the cut.
- Cells with their own rotation, power or fold: constant within a cell, each step limited to the cell's border plus a little, or the neighbour tested.
- Mandelbulb: guard r = 0 and log(r) <= 0. Mandelbox: |scale| in the derivative. Pseudo-Kleinian: no strict bound, step factor 0.5-0.7.
- Aliasing: stop at the pixel's cone radius, limit iterations by footprint, never average depth or normals over a silhouette, spread of normals becomes roughness. Module size follows the strip's height, so 300x40 shows a few large forms.

**Light mode.** 21: white marble in daylight. 22: a section drawing, the void in ink. 23: a blueprint. 24: pale haze, the city in grey.

**Seekbar rules** as in `GPU-RENDERERS.md`: exact cursor line at `u.pos * u.w`, played and unplayed apart at a glance, the track's real shape, 300x40 to 2000x130 points and tall panels, light mode, seek within a second, calm on quiet music, settles when paused, no NaN, no copied code.

**Budget.** 2 ms median at 4000x260 on this Mac after the bake, at most 6 ms a frame while baking.

**Checks to add.** `time` logs the slowest of the first 90 frames; one run at 8192x732.

Reviewed once by a fresh reader on 2026-12-25; its 14 findings are worked in above.
