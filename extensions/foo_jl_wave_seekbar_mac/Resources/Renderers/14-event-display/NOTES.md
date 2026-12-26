# 14 Event Display

**Idea.** The track is a particle beam crossing a bubble chamber in a magnetic field. Hits are collisions that throw out curling tracks of bubbles; the played part is a developed plate, the unplayed part only a latent image. Light mode is an ink-on-paper plate, dark mode its negative.

**Data mapping**
- Vapour body: a continuous fill to the rms envelope (left channel up, right down) with a thinner haze to the peaks, blue for dark sound, teal for bright. This is the readable waveform, strong when played, about a third of that when not. It glows warm just behind the particle, where it is still condensing.
- Beam core and stray bubbles: density around the centre line, every third bubble settles near the peak envelope (`track` rows 0/1, normalised to the track, soft knee).
- Collisions: strongest onset (`fineFeat.w`) in each 7 pt cell (12 pt on a 60 pt strip), at its exact time. An event is large only if it beats everything within about 50 pt; small ones next to a stronger hit are dropped, the rest stay faint.
- Tracks: up to 7 per collision, one per band group of `fineSpec`. Bass = wide arcs, highs = tight spirals. Reach follows the peak envelope. Colour and curl direction = charge: left louder = warm, curls up; right louder = blue, curls down; dithered when balanced.
- Green pair: a section change (`segs`), a neutral particle decaying off the beam into a heavy, nearly straight track and a light one that curls. Above the beam when the section gets louder, below when quieter; bigger change (novelty, energy step) = wider and longer.
- Plate marks: crosses every minute on two glass planes, ticks every 10 s.
- Pointer: hairline, and the latent tracks near it develop as a preview; tracks shift slightly by depth.

**Cursor.** Exact line and bright beam particle. Every onset of the last 1.8 s (up to 12) grows a shower of hot tracks in real time, also ahead of the cursor; its size and number of tracks follow the loudness at that moment. Each kick sends light and extra field strength outward at 1400 pt/s, so the plate brightens and its spirals tighten in a travelling wave. Settled tracks end exactly at the cursor.

**Seek.** Bubbles are recompressed to a third for 0.1 s, which leaves the bare vapour body, then a flash front runs out from the new position at 3.2 strip widths a second and regrows them. Done in about 0.6 s.

**Technique.** Each track is a logarithmic spiral in closed form (radius falls linearly with arc length), so any bubble is placed directly: no simulation, no integration, state is only the pause ease. Collisions and track shapes are worked out once per change (`findHits`, `shapeTracks`), and `listTracks` lists the tracks that exist, so only those are drawn (`counts`); each frame `bendTracks` puts the field's present strength on them. Bubbles are point sprites, added up as scattered light (dark) or absorption (light, Beer-Lambert), with mip levels as halo. Some tracks are out of focus.

The vapour body is averaged once per frame over all track columns under a 5 pt bell (`condense`), so it does not comb or shimmer at any width.

**Changes from the concept.** No one-off bake or cached plate (not needed at this cost). Reach is solved so the arcs follow the envelope, instead of length from band energy alone. Section pairs are open Vs, not double spirals, which looked like the digit 3. Live showers were added. Bass changes arrive as a wave rather than everywhere at once.

**Limits.** Where several large events of a dense track overlap, single tracks are still hard to follow. At 60 pt only about one large event per 50 pt remains, so detail there is coarse. The curl direction says little on near-mono music. Collisions regroup when the strip is resized. Above about 3600 pt the cells get wider. Pausing and the HDR range were not tested (offline renders always play and clip at 1).

**Sources.** Background on reading bubble chamber pictures: https://scienceinschool.web.cern.ch/wp-content/uploads/2019/03/issue46_bubblechamber.pdf (from the concept, not opened while building). No shader code or existing picture was copied.
