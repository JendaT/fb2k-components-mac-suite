# 07 Towfish

Category: Signal. A side-scan sonar survey of the track.

## Idea
The played part is a sonar record: bone-white returns, steel-blue ground, indigo shadows. The waveform is the
black water column along the centre (left channel up, right channel down), outlined by a continuous 2 px
bone-white first-bottom-return line.
Outside it lies the seabed, built from the spectrogram: lows next to the water column, highs at the strip
edges. Onsets that stand out of their surroundings are boulders: a bright face towards the fish and a long
indigo shadow away from it. The unplayed part is no image, only a sepia chart of the same ground: depth
contours, a dotted planned track line, the water-column outline and a ring-and-dot symbol where each boulder
will be found. The future is a drawing, the past is a photograph.

## Data mapping
- Water column half-width: `0.035 + 0.60*(1 - exp(-7*rms))` of the half-height, capped at 0.5, per channel.
  The first-return line sits a little further out by the peak-rms gap (cap 0.58); the gap is a grey haze.
  The line is joined to the neighbouring columns, so it is one unbroken trace.
- Boulders (`rocksK`): a column whose onset is the maximum within 18 columns and stands above the mean of
  the 40 columns around it. Strength = that excess; radius 2-8.5 columns, height 0.34-0.74 of the fish altitude.
  Ground range from the spectral centroid plus a hash; the louder channel's side gets it, a few get both sides
  (at different ranges, which also breaks the top/bottom mirror). The scan kernel adds them to the relief, so
  the shadow comes out of the same horizon march and is longer at far range, as on a real record.
- Ground range g (0 at the first return, 1 at the strip edge) -> spectrogram rows 2..126.
- Reflectivity (how bright flat ground is) = spectral energy^1.5, times 0.6..1 by flatness (roughness).
- Relief (what casts shadows) = prominence of a band over its local average (5x5 blur), not the raw energy.
  Raw energy as height does not work: the always-loud bass rows next to the fish shadow everything behind them.
- Fish altitude grows with rms: quiet passages have a low fish and long shadows, loud ones short.
- Shadow: a running maximum of the elevation angle seen from the fish, marched outward; echo: terrain normal
  dot direction to the fish, divided by what flat ground returns at that range (range gain).
- Speckle: 3 looks of exponential noise per point-sized cell, frozen, re-rolled at 8 Hz within 60 pt of the
  fish while playing. Each scan line (column) has its own small receiver gain.
- Section kind shifts the mid-tone hue slightly; section boundaries are short ticks on the centre line.
- Chart: isolines of the spectrogram blurred with sigma 14 columns and 4 rows (taps tiled so that no column is
  skipped: otherwise the beat aliases into the lines), cubic B-spline lookup. Line width is constant: distance
  to the level divided by the gradient (two more B-spline lookups). Every 4th level heavier, faint layer tint,
  fewer levels on a thin strip. Its ground range uses the rms smoothed over about 50 columns, kept in the chart
  texture.

## Cursor
- A 1 px ping line at exactly `u.pos*u.w` and a small bright fish body on the centre line, nose at the line.
- A-scope: the live spectrum is drawn as a raw return trace standing on the beam, towards the unsurveyed side
  (range outward from the centre, mirrored). It moves every frame.
- On each onset two pulses run outward along the ping line (0.12 s) and a thin wavefront leaves along the
  track in both directions (0.9 strip widths per second). Where it passes, ground that sounds like the current
  position flares and decays over 0.35 s: `1 + flare * M(x) * exp(-age/0.35)`, M from the self-similarity
  matrix row of the current position, blurred over 3 cells, with the local mean taken out. Works on the record
  and on the chart. The wavefronts are kept faint (about a tenth of the cursor) and stay out of the water column.
- Fronts are closed form: the control kernel reads the last onsets back from `fineFeat` (up to 7 within 7 s,
  none from before a seek), so there is no state to drift.
- Hover: a dashed range marker at the pointer, and the ground that sounds like the hovered position lights up.
- Paused: no pings, no A-scope, line at 60 %, speckle frozen.

## Seek
Re-survey. The fish jumps, a strong ping leaves. Forward: a thin front runs from the old position to the new
one in 0.45 s and behind it each column's image appears from the water column outward (a wedge). Backward:
the abandoned imagery drains back into the chart, outer range first. All a function of x, pos, seekFrom, sinceSeek.
The catch-up front and the re-survey ping are drawn well under 30 % of the cursor and only on the seabed, so
the only bright vertical is the cursor.

## Technique
- `rocks` buffer, 4096 x float4: filled on the first frame of a rebuild.
- `survey` rgba16f 4096x256 (two sides x 128 range rows): echo, lit/shadow, rock cone (for the chart symbol), built flag. Independent of
  the panel size and of the position. Built 512 columns per frame by the compute kernel `scan` (one thread per
  column and side, 128 steps outward), so a new track or a resize is surveyed within 8 frames, left to right;
  columns not surveyed yet show the chart.
- `chart` rgba16f 1024x64: blurred terrain and the smoothed rms of both channels, built in the same 8 frames by `chartK`.
- `state` buffer: signature (track + the three parameters the survey depends on), build column, pings.
- `columns` buffer, one float4 per pixel column, every frame (`columnsK`): the match with the current position (30 ssm
  reads, only while something flares), flare and wavefront of the pings, and the match with the hovered position.
- One fragment pass: 2-3 survey reads, three envelope lookups, loop over at most 8 pings without reads; then the record
  (speckle) or the chart (13 more reads), both only where a seek is changing one into the other.
- GPU: 0.34-0.40 ms median at 4000x260 on track a when nothing else runs (0.56-0.82 seen while other renders
  ran, on all three tracks), 0.14-0.17 ms at 1800x120. Build frames are heavier (max 3-6 ms seen, once 22 ms
  under contention), 8 frames per track or size.

## Light mode
Cream paper. The chart is blue ink, the survey a thermal print: strong returns print dark (density raised about
1.5x over the first version), shadows are bare paper, the water column is bare paper, cursor and A-scope in
the theme's hot colour.

## Deviations from the concept
- Terrain height is local prominence, not `0.75*spec^0.8 + 0.25*onset` (see above).
- Survey texture is a fixed 4096x256 in ground-range space instead of screen-sized; no mip-mapped spectrogram copy.
  Whole build amortised over 8 frames, left to right instead of nearest the cursor first.
- The live return is an A-scope trace beside the ping line rather than brightness along it (a white line
  cannot show brightness).
- Section marks use section boundaries (segment kind change); the novelty row is high almost everywhere.
- Boulders are chosen by local prominence of the onset row with a minimum spacing, not as "the 300 strongest":
  there is no sort on the GPU, and on dense music the strongest 300 would be a regular row of kicks.
- Hover behaviour added. "Tone warmth" only warms the bone-white.

## Limits / weak points
- Top and bottom seabed are the same spectrum (mono); they differ only by each channel's water column and altitude.
  Boulders differ per side, the ground does not.
- Between the boulders the seabed on dense music is still fine vertical grain (one kick is under 4 px).
- On track a most boulders are small; the big ones with 30+ px shadows are rare there and common on track c.
  Boulder size depends on fixed thresholds on the onset row, not on the track's own distribution.
- At 900x60 the boulders are 2-4 px dots and their chart symbols are dots without a ring.
- Contours fade out where the blurred terrain is nearly flat, so some lines end openly.
- The travelling wavefront is now so faint that in a still it is hardly seen; the flares carry the ping.
- Paused and live-window HDR behaviour were not seen (offline renders only).

## Credits
Side-scan sonar geometry (slant range, water column, first bottom return, acoustic shadows, speckle, A-scope);
pulse compression as correlation with a replica (the similarity flares). Cubic B-spline texture lookup from
four bilinear taps is a standard technique. No shader code copied.
- https://www.slideshare.net/slideshow/delph-sonar-advanced-notes/2179828
- https://au.mathworks.com/help/signal/ug/radar-pulse-compression.html
