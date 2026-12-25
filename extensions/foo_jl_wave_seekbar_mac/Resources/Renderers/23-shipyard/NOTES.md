# 23 Shipyard

Category: Cosmos. The track is a ship as long as the song, still in its dock.

## Idea
Ahead of the cursor there is only truss. At the cursor stands the gantry with two welding heads. Behind it the hull is plated,
powered and lit. Truss and hull are the same blocks and the same fold; only the depth of the shafts differs.

## Data mapping
- Outline: three rows. Towers at the back carry the peak of each column (left up, right down), about 4.7 pt wide on
  a 130 pt strip. In front of them a middle deck at about 77 % and the hull at 60 % of the smoothed peak. A piece grows along x
  for as long as a straight line follows the envelope, so swells are slanted shoulders and hull sections up to 2.2 strip heights
  long meet at shared knots. Every block is solved so that its silhouette on the screen, not its height in space, has the value.
- Level: scaled so that the 96th percentile of the peaks nearly fills the strip, but never by more than 4, so a quiet track
  stays a small ship and silence is a bare keel. Width of the ship in depth follows the level too.
- Section kind: colour of the painted band and of single panels. The up to eight strongest section changes, at least
  1.6 strip heights apart: a clamp arm of the dock from either edge, where the music leaves room for it.
- Windows: the spectrum of their place, lows in the lower half in amber, highs in the upper half in cyan. Near the cursor also the spectrum now.
- Conduit on the centre line: lit where played; bass and onsets run back along it at 1.6 strip heights a second.

## Cursor
- White line at exactly `u.pos*u.w`, two slim posts beside it. The arc lights the hull behind it and the truss ahead of it, with
  shadows that get longer with the distance.
- Panels within about 0.28 strip heights behind the cursor arrive one after another. Until then the truss shows, glowing; new seams cool down.
- Sparks: spark i is the i-th youngest tick of a clock that runs with the playback time, 1000 at most. Whether it was struck,
  where from and which way are functions of its birth time (onset, bass and mids of that moment). Nothing is stored. A pause lets those in the air
  fall and die; none are born before the last start or seek.

## Seek
Line and welders jump at once, the edge of the plating follows from the old place in 0.5 s, in either direction. Function of
`seekFrom` and `sinceSeek` only.

## Technique
- Fold: a generalised Menger sponge. A point is folded into a cell, square shafts about three fifths of the cell wide are cut
  along the three axes, the frame that is left is one layer of cells five times smaller, and so on, at most three times and only while a
  bar is wide enough to be seen. A hash per block sets cell size, shaft size, corner shape and bracing (zigzag through the block,
  cell by cell, or none); a hash per cell folds it in tall or wide slots, leaves it open, or leaves the plate plain. Slanted blocks are straightened before the fold.
- Around the hull's fold: bulkheads at the knots, lighter frames between, two longerons, chamfered edges.
- Camera: no x component, so a pixel's x is its time at any depth. Rays are level on the centre line and lean in from above over it
  and from below under it (an inverse perspective): both halves show their outer faces, and each has its own key lamp, so left and right
  are equally readable. A ray's way through each block is an exact interval.
- Bake: four samples a pixel up to 1.1 million pixels, two up to 2.4 million, one above. Stored are not normals but light
  responses: key light with its shadow, sky with occlusion, and the arc from a steep (occlusion only) and a grazing direction (with shadow). They
  are linear, so averaging samples is correct, and the moving arc needs no marching. A sample on the same face as the one before
  takes over its shadows. Six rgba8 textures, 12.75 bytes a pixel, plus the small glow.
  Different from the plan: no depth, normals or horizon angles, and hull and truss are marched separately.
- The first frame fills a quarter-size version; then 72, 144 or 360 tiles of 16x16 pixels a frame, at most about 65 frames. `state.done` counts them and tells the
  light pass which texels are ready. The signature holds sizes, scale, `module`, `openings` and a hash of the track.
- Light pass: about ten texture reads, no fractal. Behind the ship stars, a planet's edge (a parabola with two exponentials of air) and one lattice girder that moves slowly with the position.

## Light mode
A drawing on squared paper: the truss in pale blue ink, the hull washed in blue, windows amber, arc and sparks in the theme's hot colour.

## Limits
- Peaks inside a tower share its maximum. On many towers a thin mast carries the peak and the shoulder stands lower.
- Middle deck and hull follow the smoothed peaks, not the RMS.
- Clamp arms, girder and the gantry's lattice fade out below about 60 pt; arms and girder also on tall panels.
- On tall panels the fold is dense and looks busy.
- Of a bake frame the best runs took 4 to 7 ms, most took longer on a shared GPU; the limit of 6 ms is not proven.
- While the picture is baked (about 1 s) frames cost several times more. A new size or `module` bakes again.
- In quiet tracks scaled by less than full, windows are few because the hull is low.
- Real time in the app, HDR and the 90 frames drawn at once by the quality switch are untested.

## Sources
Menger sponge as repeated folds and shafts in a distance field, and soft shadows and occlusion from distance fields (Inigo Quilez, articles);
kaleidoscopic iterated function systems (Knighty, fractalforums); sphere tracing (Hart 1996); storing light responses per
point is the idea of precomputed radiance transfer (Sloan et al. 2002). From memory, pages not opened. No code copied.
