# Light Cone

**Idea.** A scape plot: every pixel is one excerpt of the track. Across = where its centre is, up = how long it is (a beat above the foothills, 72 % of the track at the top edge). "Now" is therefore not a line: the excerpts that contain this moment form a horn that stands on the cursor and flares upward.

**Mapping**
- Colour: the excerpt's harmony. Its chroma's 12-point DFT coefficient (3, 4 or 5, whichever is strongest in the track; 6 by hand). Phase relative to the whole track = hue (amber = home), magnitude = saturation, loudness = lightness. Noise and drums fall back to a rock tint from the bass/mid/high shares.
- Relief: the excerpt's mean loudness, half scaled by the spread at that length (contrast), half absolute (breaks sink, drops rise). Absolute level also sets the brightness. Sun shadows, sky occlusion, contour steps.
- Foothills: the real peak envelope, filtered over about 3 px, scaled to the 95th percentile of the track's peaks (louder is compressed, not cut), to the power 0.8. Lit as an eroded ridge: the deeper below the crest, the broader the slope it is lit by, so small spurs run into large ones.
- Heard: full colour. Not heard: no colour at all, a graphite relief with engraved contours, bright towards the sun and dark away from it (Tanaka's method); in light mode pencil lines and hatching on paper.
- Horn: contains the harmony of the part heard so far. Its colour ebbs to graphite within 0.24 strip widths right of the cursor, although those long excerpts do contain "now": colour must mean "played". The bass of the last 0.35 s climbs inside it.
- Horn edges: live spectrum along the height (bass at the apex), onsets run up them in 0.25 s. Cursor: a 1.5 pt line with a glow over the full height.
- Light echo: the cursor is a lamp whose light travels at 1100 pt/s. What lights the terrain at distance d is the kick from d/1100 s ago, read from `fineFeat`, so it is stateless.
- Seek: the old horn collapses to its apex (0.22 s), the new one opens (0.55 s), and the heard area grows or shrinks as a dome from the new apex.
- Opening (new track, new size): the terrain grows as a dome from the cursor, short excerpts first.
- Hover: the horn a click would open.

**Technique.** Built when the track, size or a setting changes, over 42 frames: running sums of the harmony, bands, loudness and envelope (`prefix`) in 16 slices, their tent-filtered pyramid, two measuring steps, then `paint` (pigment, height) and `form` (gradient, shadow, sky, level, film phase) in 20 rings outward from the cursor; `form` trails by 3 rings because it reads its neighbours. A setting repaints over the old terrain. An excerpt of any length with soft ends costs a fixed number of reads. The foothills' outline and colour are kept per pixel column (`ridge`). After the build there is one fragment pass, which re-evaluates harmony only inside the horn.

**Changed from the concept.** Excerpt ends are soft (18 % of the length): hard ends turned into combs of streaks. Yellow-green is bleached to bone because it read as olive mud. The top edge is 72 % of the track, so that it is not one flat band.

**Limits.** A size change restarts the build, so the strip is dark for about 0.4 s: stretch the old picture during a live resize. The build is counted in frames (0.7 s at 60 Hz, half that at 120 Hz). Coefficient magnitude is rough on percussive music. What height means needs a sentence of explanation.

**Credit.** Scape plots (C. S. Sapp; M. Mueller, FMP notebooks C4S3), wavescapes (Viaccoz, Harasim, Moss, Rohrmeier 2022). Illuminated contours (K. Tanaka, 1950). Oklab (B. Ottosson). No code copied.
