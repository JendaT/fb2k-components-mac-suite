# 17 Ringing the Changes

**Idea.** The twelve pitch classes are twelve strands of dyed silk laid side by side into one rope along the whole track.
The rope's thickness is the loudness (the outline is the waveform), each strand's thickness is its share of the harmony,
and the strands may only change order by swapping with a neighbour, the rule of change ringing. A chord change is one
or two crossings, a modulation a long plait.

**Data mapping**
- Bake once per track, 1024 columns, in two compute passes: `smooth` (one thread per column: chroma averaged to the
  column, squared, Gaussian over `smoothing` seconds) and `prep` (one thread: the sequential ordering). Normalised per column. Width share = (e - 0.75 min)^0.95, soft-clipped v/(1+3v), minimum thread 1.2%.
- Order: sorted at column 0 with the strongest in the middle, then one odd-even transposition pass per column. A pair
  swaps only if it is out of order by the `hysteresis` margin; a swap takes 7-30 columns (longer for fat strands),
  eased with a smoothstep, and its two places are locked until it ends. The strand moving towards the middle passes in front.
- Plain-hunt changes on static harmony: if a pair and its neighbours have not swapped for 28 columns (about 55 pt at
  2000 pt), the next strong onset or section border (or 42 columns at the latest) rings one change: every other pair
  changes places, the parity alternating from change to change. A rung change stands for 16 columns, after which the
  sort may undo it, so a track in one key shows two-strand twists and short hunts instead of parallel stripes.
  Not rung where the rope is thinner than 22% (silence stays calm) or on threads too thin to see.
- Rope width = 0.08 + 0.92 * loudness(1 s)^0.8, scaled so the track's 95th percentile fills 88% of the height, with a
  soft limit at 96%. Peak minus rms gives short stray fibres outside.
- Colour: pitch class -> position on the circle of fifths -> 12 muted dyes (madder ... rose).
- Gold thread wound around the strand that leads for the longest (loudness-weighted) time: the tonic.
- Section boundaries (`segs`): a fine whipping of three gold wraps (dark wax in light mode), 2.4 pt wide, half
  transparent, and a slight pinch. Unplayed spans sag between whippings.
- Key hue (row 4), accumulated and weighted by tonal strength, moves the rope's broad highlight band up and down.
- Flatness * (1 - tonal strength) frays the strands (pale tow, loose edges, less twist).

**Cursor.** A steel ring (2 pt wire) the rope is drawn through at `u.pos * u.w` (near half in front of the rope, far
half behind), a 2 pt line to both strip edges (near-black in light mode), and twelve beads on the strands, each lit by
its pitch class in `liveSpec` and flaring with an additive halo in its dye colour.
Just ahead of the ring (peak 15 pt, gone by about 90 pt) the strands thin, fan apart as far as the strip allows and
weave over and under each other once per beat: the ring is where the braid is being made.
Kicks: a 128-entry table (rebuilt each frame from `fineFeat` onset x bass) holds, for the last 1.6 s, the kick strength
and the pitch class that stood out over its usual share at that moment. The strand of that pitch class carries a bump
of up to 5.5 pt with an HDR glint, travelling away from the ring at the pluck-wave speed.
Played side: tight, glossy, full dye. Unplayed: slack, matte, greyer, gaps between strands, sag.
Each onset plucks the rope at the ring: the displacement at distance d is the (band-passed) onset envelope d/c seconds
ago, c = 1 strip width/s on the played side and 0.7 on the slack side, where it is larger and opens the gaps.
Stateless except one eased play/pause value, so paused waves fade in 0.3 s.

**Seek.** The ring slides to the new place in 0.35 s as a stretched ghost; the rope tightens (or slackens) behind it;
the first three string modes ring between the old and new positions for about 0.6 s. Closed form from `sinceSeek`, `seekFrom`.

**Technique.** Per frame: `prep` (one thread: bead levels, play ease; once per track the bake, about 50 ms), `tables` (64
threads: the wave and kick tables), `strands` (every strand's centre, half width, depth and slope for each pixel column,
`lay`), then one fragment pass. The weave ahead of the ring is added in the fragment: strands of one width lie equally
deep, and only the last bit of its cosine says which is in front. Per pixel: 12 strands x 2 buffer reads, distance to each centre line corrected by slope,
the two front-most kept and composited. Over/under: the strand in front at a crossing is 14% wider and 30% brighter, the one behind 45% darker, under a wider contact shadow; a soft shoulder above 0.72 keeps highlights from clipping. Shading: cylinder normal, two-ply twist as a normal pattern at a fixed lay angle,
Kajiya-Kay style anisotropic highlight along the fibre direction, fibre noise, contact shadow from any strand in front,
rope-wide body shading, drop shadow on the background. GPU median 0.50 ms at 4000x260 (0.2-0.4 ms at 1800x120),
measured while other renders were running. The bake frame costs 5-13 ms (it was 46-50 ms with the Gaussian on one thread).

**Deviations from the concept**
- Layout is spatial: strongest at the middle, weaker outward on both sides (unimodal), neighbour swaps within each half.
  The concept's rank order with alternating sides would make every swap jump across the rope.
- Crossings take a width-dependent length instead of a fixed 24 px, and lock their places: no zigzag.
- Width power 0.95 with a soft clip instead of 0.6: on ambient music one strand otherwise fills the rope.
- Ply twist has a fixed pitch and lay angle for all strands, not 18 px per strand with its own phase.
- Pluck waves run at 1 strip width/s, not 2: at 2 they were a flicker; and they use the continuous onset envelope
  rather than the last 8 onsets.
- No 2x supersampling (analytic coverage was enough). At 900x60 all 12 strands are still drawn.
- Hover: a thin line at the pointer only.

**Limits**
- Fray never showed on the three test tracks (flatness stays low after the 1 - tonal factor): untested look.
- Chord changes faster than the smoothing are invisible. On a track in one key most crossings are rung changes, which
  are triggered by onsets and borders but are not harmony: a crossing does not always mean a chord change.
- The rope fills the strip in loud parts, so whole-rope pluck waves only show in quieter parts; the strand kicks replace them.
- The kick's pitch class comes from the chroma (0.1 s columns), not from the bass note itself.
- Paused state and the live window were not tested (render only).
- Bake costs 5-13 ms on the first frame and when `smoothing` or `hysteresis` change.

**Credits.** Method ringing (plain hunting, place notation) as the ordering rule: https://en.wikipedia.org/wiki/Method_ringing ,
https://ringbell.co.uk/methods/umd.htm . Odd-even transposition sort. Kajiya and Kay (1989) hair highlight model.
