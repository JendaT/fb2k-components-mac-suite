# 05 Formation

**Idea.** The waveform is a docked fleet of small bullets. Unplayed bullets are cold steel and point right. Every hit makes the cursor fire a volley that opens into a turning 3D figure above and below the wave. Its squadrons then drop back in line astern, each bullet into its own dock, and light it: the bloom builds the played wave.

**Data**
- Docks lie on streamlines, up to 12 above and 12 below the centre, that follow the smoothed envelope (rows 0/1); the outer ones follow the true peak. Inner bullets are thick, outer ones fine; tilt = slope of the envelope.
- Each streamline stands for a band of `spec`, bass inside, treble outside: brightness and size of its bullets.
- Colour = pitch classes (circle of fifths) on a ring of warm colours, averaged over about 3 s and at least 80 px; calm passages (row 5) drift to violet, bright timbre to gold. Blue is kept for the unplayed fleet and the needles.
- Volleys fire on real onsets (`fineFeat`), the strongest in each half-beat cell, so a small tempo error does not matter. On regular, noisy music: a figure per beat, needles between. Otherwise one slow petal per 1.5 to 3.8 s, on the strongest onset of that time, or without one if there is none. Regular = autocorrelation of the onsets at one and two bars, weighted by the flatness of the whole track.
- Figures: hoop, horns, wings, crown; chosen by section kind, a new one every 16 beats. Size = loudness over 4 s. Each volley kicks and lights the fleet.

**Cursor.** Hairline and dot at exactly `u.pos * u.w`, bullets are pushed out of a ring around the dot. The figure is at most about 12% of the width with the default size. Behind the cursor, docks still waiting for a bullet show an outline.

**Seek.** A docking front runs from the old to the new position in 0.6 s, turning the bullets and spreading the streamlines; a tapered four-strand comet of separate bullets (at most 3x longer than wide) winds around the wave behind it, then the figure opens at the new place within about 1.3 s. The hairline is there at once. **Pause.** Everything glides home, the wave closes. **Hover.** Bullets part around the mouse, with a thin line.

**Technique.** No simulation: volleys, flights and landings are functions of the playback time, so opening in mid-track is right on the first frame. How regular the hits are is worked out once per track and tempo, for windows of 4 s. Compute passes list the volleys of the last 56 half-beats, prepare colour and hull (2048 columns) and scatter the landings into the docks with an atomic maximum. Three instanced draws (behind, docked, in front), analytic antialiasing, glow from two mip levels with a cubic B-spline. Median 0.3 to 1.2 ms at 4000x260.

**Limits.** In dense loud passages the inner volleys and landing squadrons still tangle next to the dot. One bullet is 4 to 7 pt long, so time detail is coarser than a line waveform. Regular music without noisy drums gets petals, not beats. Light mode has no glow.

**Sources.** Bullet pattern vocabulary (rings, fans, spirals) as described for BulletML, https://www.somebits.com/weblog/culture/games/bulletML.html. Rose curves, capsule distance functions, autocorrelation and B-spline filtering are standard. No shader code copied, no game's attack recreated.
