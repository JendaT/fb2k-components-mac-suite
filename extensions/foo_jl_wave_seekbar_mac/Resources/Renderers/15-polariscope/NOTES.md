# 15 Polariscope

**Idea.** A bar of clear resin between crossed polarisers. The track presses on it; the picture is the stress inside, as photoelastic fringes. Played: white light, interference colours. Ahead: the same bar in sodium light, amber and black. The cursor is a needle pressing into the bar.

**Data mapping**
- Pins under the bar: peak envelope weighted by the RMS around it (a limited track would be flat otherwise), one pin per 2 pt, up to about 42 % of the height, with a bright cap. The bar's lower edge rests on the tallest pins, so its outline is the waveform.
- Bottom point loads: local envelope maxima, force from loudness (70 %) and bass, scaled by the 4 s loudness squared. More level = more rings and larger loops.
- Top point loads: local maxima of onset x loudness (`sharp`), times the 4 s loudness squared (relative to the track's loudest 4 s): few or no loops in quiet passages, loops from edge to edge in drops.
- Evenly spread pressure through the bar: 4 s loudness squared, so the colour of the middle of the bar is itself a level scale. Quiet passages stay nearly black glass; the lamp is also dimmer there and goes out in silence.
- Small ticks in the top edge: segment boundaries, plus a load that grows with the change of energy. Direction of the dark brushes: mean key of the section.
- Stereo balance tilts the loads (`stereo`).
- Live: bass leaves the needle as a stress wave at 7 bar heights a second in both directions (read back from `fineFeat` at t - distance/speed, no stored state). It bends the bar and swells the rings; the fringe shift is limited to about 1.1 orders at the needle, 0.22 from 150 pt on, fading over 420 pt, times the loudness at the playhead. Mean luma change per frame on track a: 1.2 of 255 (was 8.1); b 0.15, c 1.2. The needle's force follows loudness.
- Seek: old needle's rings relax, the new one strikes and rings, its shock runs along the bar, a bright front carries white light from the old place to the new in 0.42 s.
- Hover: the pointer presses lightly on the top edge.

**Technique**
- Stress of a finite strip under edge loads: the half-plane (Flamant) solution in closed form plus a smooth remainder, integrated over wavenumber from the exact strip solution (Airy stress function) into a 128x64 table. The lowest bending wavenumbers are damped, as if the bar lay on an elastic bed.
- 2048x128 stress texture, superposition of all loads within 1.5 bar heights (mirrored past the ends of the bar), 128 columns a frame: ready 16 frames (0.27 s at 60 fps) after opening, a resize or a load parameter change.
- Per pixel: bicubic stress, needle/pointer/old needle added analytically, fringe order N = difference of principal stresses, colour from a 1024x2 table (crossed and parallel polarisers; 40 wavelengths mixed with a three-band lamp). Fringes fade to their mean where they get finer than about 2 px.

**Not physical, on purpose**
- Field coordinates are bent to follow the pins and notches; notches are not solved.
- Most of the local mean pressure is removed so loops stand on dark glass.
- First-order grey is dimmed; high orders get extra dark lines and a warm gain near the contacts.

**Light mode.** Bright field: unloaded glass is white, colours are complementary, the unplayed side is sepia line work on cream. The cursor is a 2 pt black line between white hairlines, with a small bead instead of the star.

**Limits**
- The windows of the bake are lengths in bar heights, held between one column and the whole table: on a panel taller than 1.25 x its width the balance window ends at the bar's length.
- Pin height is not a pure peak meter, see above. On track a single pins jump between neighbours, because a column is shorter than a beat.
- Single hits are not resolved: one load is the strongest hit within about a quarter of a bar height.
- Pause behaviour is written (waves and force ease out in about 0.5 s) but untested: the offline renderer cannot pause.

**Sources.** Flamant and Filon solutions of plane elasticity; stress-optic law; Michel-Levy interference colours; CIE curve fits by Wyman, Sloan and Shirley (2013). https://en.wikipedia.org/wiki/Photoelasticity, https://www.doitpoms.ac.uk/tlplib/photoelasticity/intro.php, https://en.wikipedia.org/wiki/Flamant_solution. No shader code was copied.
