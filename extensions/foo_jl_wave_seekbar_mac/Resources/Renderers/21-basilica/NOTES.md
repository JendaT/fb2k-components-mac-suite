# 21 Basilica

Category: Cosmos. The track as one long temple hanging in open space, grown from Mandelbulbs.

## Idea
Unplayed: cold stone under a moon that stands high on the right. Played: the same stone lit from inside, warm light in every window and pore.
The cursor is a star inside a living Mandelbulb inside the temple. Around it the wall opens, pores first and ridges last, so the opening has
the temple's own outline and no frame.

## Data mapping
- Outline: left channel up, right channel down. The body follows peak and RMS (65 : 35), smoothed over about 0.06 of the strip's height (root mean square), so
  dips reach the nave. The 95th percentile is the reference, with a soft limit above it.
- Pinnacles: one where a peak stands above its neighbours, at the place and height of the exact peak. A cable hangs through the exact peak of every 6.5 pt, so
  it draws the true outline.
- Bays: about 1.2 to 4.4 local heights long. A bay ends at the quietest place near its nominal end and its dome stands on the loudest place near its middle. The dome is
  tall (1.0) where that place stands out and low (0.72, the nave is 0.62) where the music is even.
- Window light: strength from the spectrum at that time (low bands near the axis, high bands towards the outline) and the smoothed loudness.
- Colour of the light: the harmony, smoothed, between gold, ember and rose.
- Beats run away from the cursor through the played windows, 7 strip heights a second, and fade in about a second.
- Living bulb: its power follows the bass, its phase and turn the harmony and loudness.

## Cursor, seek, pause
- White line at exactly `u.pos*u.w`; dark red in light mode.
- Seek: the star is at the new place at once, the light in the windows runs after it in 0.7 s.
- Pause: bass and beats fade, the bulb stops turning, all within about a second.
- Hover: a thin line at the pointer.

## Technique
- Rays have no x component: whatever the depth, a pixel's x is its time. Perspective is in y and z only. A ray never leaves its bay, so
  neighbouring bays may differ in power, phase and form without a tested neighbour.
- Temple (`temple`): the union of a nave (bulbs with their pole along x, mirrored so that they grow into one another), a dome in each bay (pole up, powers
  7 to 9, turned by a random angle; or, where the bay is wide enough, a "rose" with its pole towards the viewer, powers 5 to 8, whose windows count as many as the bulb's own symmetry), and slender stretched
  bulbs as towers where bays meet. A solid core stands behind the openings: no sky shows through, and it glows once played.
- What makes a bulb a building: the height is terraced before the iteration (held through a storey, caught up at its cornice), which turns lobes into
  walls and ledges; round-headed openings are sunk into the walls, a number of whole windows around each dome, on two of three storeys, with ribs between them.
- Bake: the engine's `settles` runs it for 160 frames, the shader's own counter ends it after about 57 (up to 7.4 M pixels). The first frame fills a coarse
  picture of 1024x128, then blocks of 16x16 pixels replace it. 4 samples a pixel up to 1.9 M pixels, 1 above. At most 96 steps, 7 iterations. A sample
  behind a silhouette is left out of the normal and the occlusion.
- Stored, 16 bytes a pixel: normal, depth, distance from the axis (rgba16f); occlusion, moonlight, two shadows for a light on the left and on the
  right (rgba8); window, orbit trap, window number, coverage (rgba8). A distance of 1.5 marks a pinnacle or cable.
- The bake reads the size, the scale, the length, the track, `relief` and `domes`; all are in its signature.
- Light, every frame, from the stored values. `lum` at half size holds windows, star and shafts; its mipmaps are the glow. Shafts: 16 steps from each pixel
  towards the star through the walls as they stand open now, only near the cursor.
- `heart`, 256x256: the living bulb, marched every frame, at most 56 steps, 4 iterations (3 when it is small on screen), a near miss counted in part, mipmaps: smooth edges at every size.
- Tall panel: sizes follow the smaller of the height and 0.35 of the width; the temple is stretched into towers and leaves sky above and below.

## Cost
4000x260 on the M5 Pro, with other work on the GPU: median about 0.4 to 0.6 ms after the bake. While baking mostly 4 to 7 ms a frame, single frames 9 to 17 ms;
not measured on an idle GPU.

## Light mode
Daylight: white marble under a pale sky, unplayed in cool shade, played slightly warm with amber glass in dark reveals. The opened wall is dark inside, the living bulb
is bronze around a glowing core.

## Limits
- The body is smoothed; exact peaks are at the pinnacles and the cable, one per 6.5 pt.
- Below about 50 pt height the domes keep two or three storeys and few windows.
- A panel above 7.4 M pixels bakes for longer than 57 frames, above about 20 M pixels parts stay coarse.
- The moon does not move, and the star's shadows on the stone come from two stored directions, not from its true place.

## Sources
Techniques: the Mandelbulb (Daniel White, Paul Nylander) and its distance estimate; sphere tracing, soft shadows and occlusion from distance fields as described by John Hart and
Inigo Quilez; octahedral normals; screen-space light shafts by radial marching; cubic Hermite curves with limited slopes (Fritsch, Carlson). Written from general knowledge, no page opened, no code copied.
