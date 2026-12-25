# 16 Bar Loom

**Idea.** The track is folded at its own bar length and woven. Across is the whole track, down is one bar. A steady kick is four copper bands along the cloth, a fill is a flaw in one stripe, a new section is a new pattern, a tempo that drifts is a slanted weave (track c shows it). Ahead of the cursor there is no cloth yet, only the bare warp with the pattern to come tied on as dots. The cloth itself is the waveform: a ribbon centred in the strip whose width is the smoothed loudness, with the warp ends running out past both edges as a fringe as long as the exact peak. Breaks are a thin cinched waist, drops are wide.

**Data mapping**
- Bar period: starts from `240 / u.bpm`, then refined by epoch folding (below). The strongest hit of the bar is put one eighth from the top, so four-on-the-floor gives four evenly spaced bands.
- Cloth width: half-height = 72 % of the half strip x (14 % + 86 % x L), L = (0.6 x loudness 1 s + 0.4 x loudness 4 s) / the track's 95th percentile, power 0.62.
- Cloth area: x = time, y = phase in the bar of the stripe under x, stretched over the cloth's width at that x, so the bands converge where the music thins. Threads keep their pixel pitch (one warp x one pick, 5x4 device px; 4x3 below 200 px height); only the pattern is squeezed. Each cell reads `folded` at its stripe and phase.
- Three weft colours, one per pick, chosen by the strongest band: copper = bass rise x onset (held 0.1 s so a kick is a few picks thick), bone silk = mid rise (takes 35 % of the section's key hue), silver = high rise.
- A weft floats (lies on top, raised, glossy) where its value passes a 4x4 twill-ordered threshold: strong = long satin floats, medium = twill diagonals, weak = plain ground weave.
- Loudness also sets thread thickness (quiet is open gauze), relief, float brightness and gloss.
- Periodicity R (autocorrelation at 1 and 2 bars, 16 s windows): scales the folded pattern. Where it is low (track b) the loom weaves the spectrum instead: up is pitch, a float is a partial that stands out of its neighbours in frequency (`spec`, 3 reads), copper low, silk mid, silver high, with a lower float threshold. The ground is dyed by key hue.
- Fringe (28 % of the half height, both edges): warp ends as long as the exact peak envelope, copper as far as the RMS, both scaled to the 95th percentile of the peak. A cord marks the cloth edge.
- Unplayed: taut warps tinted by the key hue inside the same silhouette, a dot wherever a float will be, a dim fringe; a very faint full-height warp sheet behind.

**Cursor**
- Reed line at exactly `u.pos * u.w`, full height.
- Shuttle: a boat with a bobbin on the reed at y = phase in the bar, trailing a glowing weft; halo follows onset and bass. The picks woven in the last 0.5 s glow and cool. The current stripe is woven only down to the shuttle; below it the rest of the bar's wefts lie slack and wavy in the shed, not yet beaten up.
- Shed: right of the reed, alternate warps lift; how far, at each height, is the live spectrum (low at the bottom).
- Sheen: once a bar a soft slanted band of light travels across the woven cloth from the start to the reed, and the row at the shuttle's phase glows softly; floats and a few metal-thread sparkles flash as they pass. 15 % when paused.
- Each kick sends a 2 px compression ripple left through the cloth and a pulse of light right along the bare warp, at 1.5 strip widths a second (read back from `fineFeat` once per pixel column by `ripple`, no state).
- Seek forward: a front weaves the gap in 0.45 s, each column top to bottom in 0.15 s, the shuttle streaks, the bare warp twangs. Backward: unpicked from the right, bottom to top. The fringe turns with the same front. All a function of x, y, pos, seekFrom, sinceSeek.
- Hover: a pick glass, 3x, with a hairline at the pointer.

**Technique**
- Bake, 9 frames after opening (0.15 s), then idle: `accum` folds one eighth of the track a frame at 1024 candidate periods (+-3 % around the lab's tempo, 32 phase bins each); `ctl` picks the least flat profile (sum of squares, parabolic refinement) and the phase; `windows` measures R; `fold` writes `folded` (1024x128 rgba16f: bass, mid, high hits, R). A stripe holds its own bars at 75/50 % and the mean of its neighbours at 25/50 %, so what repeats stays and noise drops. Stripes are at least 6 px wide; narrower panels or tracks over 1024 bars get more bars per stripe (max over them), and `fold` runs again when that changes.
- Per frame: one fragment pass, 5 reads of `folded` (cell, left, right, above, below) for float ends, ridge shading and cast shadow; weft and warp as lit cylinders, floats dive under at their ends; a slow noise sheen over the whole cloth.
- `ctl` also takes the 95th percentiles of peak and loudness (64-bin histograms) during the bake.
- GPU: median 0.26-0.65 ms at 4000x260 with other renders running (lowest 0.26); 0.09-0.22 ms at 1800x120. The 9 bake frames cost up to about 6 ms each, once per track.

**Deviations from the concept**
- One weft per pick coloured by the strongest band, not three interleaved systems: bands are bolder.
- No per-window phase track: with one bar per stripe drift shows as slope by itself; only R is kept per window.
- Thread pitch 5x4 px at full height (relief reads better).
- Second round: the bottom selvedge strip was dropped. The cloth became a centred ribbon shaped by the envelope, with the exact envelope as fringe on both edges, instead of a taller selvedge under a rectangular cloth.
- Low R weaves the spectrum (brocade) instead of plain dyed cloth.
- Light mode: silk becomes indigo and silver slate, since pale threads vanish on linen.
- `u.bpm` on track c is not meaningless: its pulse folds into 16 slanted bands.

**Limits**
- Short tracks give wide stripes (40 px on track a, about 100 bars) and the cloth looks blocky; long tracks are finer. Tracks over 1024 bars and the 2-bars-per-column path were only tested through the `bars` parameter and a 300 pt width.
- Squeezing the bar into the cloth's width bends the kick bands; on a track whose loudness wobbles (a) they are wavy, not ruled lines. Top 5 % of loudness clips to full width.
- In very quiet passages the cloth is only a few picks wide and the bar pattern is not readable there.
- The unplayed fringe changes tint in blocks where the key estimate changes.
- Which beat is "one" is a guess (the strongest hit). Half/double tempo is whatever the lab's tempo says.
- Track b's brocade is the spectrum, not the fold: it is texture more than motif.
- Light mode: indigo fringe and salmon copper; usable, less rich than dark.
- Pause was not tested (the offline renderer cannot pause).
- Texture and buffers are assumed zeroed on a track change; a key in `st` restarts the bake if not.

**Sources.** Epoch folding (pulsar timing): https://sites.astro.caltech.edu/~srk/Ay3/Lecture5/Folding.pdf; cyclic tempogram (Grosche, Mueller, Kurth 2010); twill and satin lift plans, Jacquard logic: https://en.wikipedia.org/wiki/Satin_weave; ordered dithering. No shader code was copied.
