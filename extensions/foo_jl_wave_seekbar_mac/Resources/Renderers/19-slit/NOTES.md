# 19 Slit

**Idea.** Every pixel column is one straight cut through a Julia set, and every column has its own set: the track walks a path through their parameter plane and the strip is a slit-scan of that walk. Played: fired enamel (a red, a blue-green, mother-of-pearl) between gold wires. Unplayed: the same cut as silverpoint / copperplate linework. The cursor is the slit, inside a round lens that shows the whole set of this moment face-on, left half fired, right half still engraved.

**Data mapping**
- c = cardioid(key hue angle, smoothed) * (1 + delta). Harmony picks the species. delta rises with flatness and loudness, with a small bump at onsets: solid when calm and tonal, dust when noisy and loud.
- The cut turns with cumulative energy (5 turns per track), so loud passages have denser ribs.
- Silhouette: left channel up, right down, local peak smoothed over about 7 columns; hairs show each pixel's exact peak where it is above the skin. Full scale = the peak that 0.4% of the columns exceed, with a long soft knee from 0.7 of it. Near the ceiling the RMS level bends the outline a little, so a clipped finale keeps a shape.
- Depth of a cell = iteration at which its points come closest to the trap = pitch. Low cells are red, middle ones blue-green, deep filigree pearl; the thresholds follow the column's bass, mid and high shares. Each depth glows with its own band of the live spectrum.
- Palette: the track's mean key (weighted by tonal strength and loudness) and mean spectral centroid turn the red between plum and oxblood and the blue-green between teal and ultramarine. Constant over the track.
- Kicks leave the slit as pulses of light that run outwards on both sides: a delay line read directly from `fineFeat`, so there is no state to rebuild. They cross 27% of the width per second and fade over the same distance; the wires carry them brightest.
- The bass and onset integrator moves the trap: cells and wires drift, the silhouette does not.

**Seek.** The lens runs through all sets between the two places in 0.45 s while the enamel floods (or drains) along the centre line first.

**Technique.** Bake once per track in the first frame (4096 columns: smoothing, scale fit on a potential level, extent for the lens). Then one screen pass, 4 samples per pixel, up to 36 iterations of z^2+c. The derivatives along both screen axes, including the change of c, rotation and scale with x, are carried through the iteration, so wires, skin and slopes are known in pixels analytically: constant line widths, no fwidth. They count only at the two closest visits, so the orbit runs alone first and with them only up to the later of the two. Cells are the nearest and second nearest approach to the trap (F2 - F1, as in cellular noise); cells too small to resolve fade to dark glass with gold hairlines, earlier on a low strip. Wire and engraving width follow the cell size. Pixels outside the body are skipped. Later visits count as slightly farther, otherwise ties near a fixed point flicker between frames.

**Sources** (techniques, no code copied): Inigo Quilez, "Distance to fractals" and "Geometric orbit traps"; atom domains (Robert Munafo, Mu-Ency); slit-scan photography.

**Limits.** The lens (84 pt, 52 pt on a 60 pt strip) shows the set, not the strip's detail: the strip goes on behind it as a ghost of its body and outline. The set is scaled to fill the glass, so on the slit it matches the strip in form, not in size. The silhouette is a smoothed peak: single beats show only as hairs. Two tracks with a similar key and brightness get a similar palette. When the GPU runs at a low clock (seen while encoding video) a frame takes several times longer than in the stills. Paused state eases out through `playing`, but the lab cannot render it, so that is untested.
