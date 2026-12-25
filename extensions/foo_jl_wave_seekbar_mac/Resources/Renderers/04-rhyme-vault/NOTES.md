# 04 Rhyme Vault

Every arch joins two moments of the track that sound the same. Height grows with the distance between them, so bar repeats form a low arcade and returning sections sweep to the top. The waveform is a skyline of stone in front: bone where played, slate where not. Sky without arches means music that does not come back.

## Data

- `ssm` -> rhymes. The matrix is re-sheared to (moment, lag), where a repeat is a horizontal ridge. Contrast against lags 2..4 cells away, then a Gaussian (sigma about 10 cells) along the ridge, then local maxima over lag.
- A histogram sets the threshold so that about 4200 ridge cells survive. A track that hardly repeats (c) lowers it until about 1500 do; those arches are drawn fainter, so a weak vault still looks weaker than a real one.
- Arches spanning more than about a quarter of the track fade, to a tenth from half the track on: they are nearly flat and would pile up as a ceiling of parallel lines. The cursor's own long arches do not fade.
- Two arches per ridge cell. Colour: key (`track` row 4) averaged at both feet, turned by the segment kind. Strength: ridge height times loudness at the feet.
- Skyline: peak and rms from rows 0 and 1, scaled by the track's own block peaks.
- Cursor fan: the same ridge test on the one matrix line through `u.pos`, every frame, so feet glide with the music. Light on an arc at distance s from the cursor is `fineFeat` onset and bass from s * 0.7 s ago: beats run along the arches and make the flame at the far foot flare on arrival. Each flame stands on the skyline and drops a shaft of light to the floor, which marks the exact place. No stored state, so it is exact after a seek.
- Mouse: a blue fan shows what the hovered moment rhymes with.
- Seek: one arc from the old place to the new one, the played light sweeps under its bead, while the new fan grows at once (0.5 s) and its flames light (0.6 s). The old fan is gone in 0.1 s.

## Technique

- Differs from the concept: arches are drawn as anti-aliased ribbons into a persistent HDR texture, 512 a frame, once per track, size or setting, instead of a per-pixel gather. Hairlines stay sharp and a settled frame costs far less. The lens-identity gather was not built.
- Tone: ribs are divided by their own blurred neighbourhood (local adaptation), so crowded places show structure instead of white. Bright bands at the crowns are real pile-up of nested ellipses.
- Profile: each half of an arch is a circle arc centred beyond the crown (a Gothic arch), stretched to the strip. Crowns get a ridge, and nested arches cross as a net. The height exponent (0.62) is above the profile's 0.5 at the foot, so arches from one foot separate instead of sharing a curve. Where many share the cursor, their roots are dimmed.
- The skyline is in front of the vault and mirrors it. The cursor is its lamp: faces turned towards the cursor are lit, the others shaded. Glow is a cubic tap into mips.
- Light mode: the same texture read as ink absorption: sepia ribs and dark stone where played, blue-grey where not.

Ideas used: arc diagrams (Wattenberg, The Shape of Song), time-lag matrices and path enhancement (Goto; Mueller, FMP), local tone mapping. No shader code copied.

## Limits

- The matrix has 512 cells, so rhymes shorter than about 1.5% of the track are ignored and feet are accurate to about half a cell.
- Track, size, or setting changes rebuild the vault: about 20 heavier frames in which arches appear in batches.
- L and R are merged in the skyline; section borders are not drawn.
- Pause easing and switching tracks or themes in the live window are untested (the offline lab cannot pause).
