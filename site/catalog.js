// Versioned downloads use the exact tag and asset names published on GitHub.
const github = 'https://github.com/JendaT/fb2k-components-mac-suite';
const categories = ['All components', 'Visualizers', 'Library & playback', 'Audio & services'];
// Only text and filenames vary between the two demo collections.
const musicSets = {
  ultimae: {
    scenes:'ultimae/',
    name: 'Ultimae', artist: 'Scann-Tec', album: 'Unyt', track: 'Scann-Tec · Quantum Evo',
    openAlbum: 'Elsewhere', squareAlbum: '9980', trackTitle: 'Quantum Evo',
    playlist: 'Label collection',
    beatTrack: 'Scann-Tec · Quantum Evo', tempo: '120 BPM', interval: 'eight seconds',
    phrase: 'Phrase 19 starts at bar 76, with an offset of −1 ms.',
    albums: [
      {title:'Unyt', artist:'Scann-Tec', tracks:[
        ['Snova I Snova','6:34'],['Unyt','7:39'],['Quantum Evo','7:00'],['Ne Viden','8:47'],
        ['Svet','6:53'],['Klinostat','6:08'],['Parsec','7:18'],['Delta-V','6:47'],['Nadezhda','9:00'],['Turgenev','3:03']
      ]},
      {title:'Elsewhere', artist:'Miktek', tracks:[
        ['False Dawn','6:29'],['Elephants','5:58'],['Incompressible Flow','5:20'],['Ominous Ride (Album Edit)','6:09'],
        ['Human Theory','6:29'],['Abismo 2.0','5:14'],['Song Of The Burning Mountain','7:03'],['Purity','5:36'],
        ['Elsewhere (The Fade Edit)','6:32'],['Magnificient Desolation','8:06'],['Nascency','6:10'],['Time Or Place','5:43']
      ]}
    ],
    gridTitles: ['9980','Aftermath 2.0','Eyes to the Height','Opia','Digiseeds','Greenosophy','Ephemeris',
      'Perimeters','Hanging Masses','Distances','Memory Shell','Life²','Leylines'],
    history: [
      ['Quantum Evo','Scann-Tec'],['Abismo 2.0','Miktek'],['Snow Park','Connect.Ohm'],['Aftermath # 03','Aes Dana'],
      ['Holloways','James Murray'],['Geosmin','Aes Dana'],['Vertigo','State Azure'],['Emerge','Sesen'],
      ['.Blank','H.U.V.A. Network'],['Snöflinga','Aes Dana']
    ],
    fallback: {
      sidebar: 'Playlists\nUltimae Records<b>Label collection</b>In focus\nUnyt\nElsewhere\nCompilations\n\nOn rotation\nAfter midnight\nFirst light\nLong drives',
      hero: '<strong>Quantum Evo</strong>Scann-Tec\nUnyt',
      queue: 'Queue · 9 tracks\n\nIncompressible Flow\nSong Of The Burning Mountain\n9980\nDelta-V\nFalse Dawn\nMagnificient Desolation\nNe Viden\nHuman Theory\nTime Or Place',
      biography: '<b>Scann-Tec</b>Electronic\nPsychill\nDowntempo\n\nUnyt\nQuantum Evo\nNe Viden\nSvet',
    }
  },
  pinkfloyd: {
    scenes:'scenes/pinkfloyd/',
    name: 'Pink Floyd', artist: 'Pink Floyd', album: 'The Dark Side of the Moon', track: 'Pink Floyd · Time',
    openAlbum: 'Wish You Were Here', squareAlbum: 'Animals', trackTitle: 'Time',
    playlist: 'Studio albums',
    beatTrack: 'Bonobo · Cirrus', tempo: '119 BPM', interval: 'just over eight seconds',
    phrase: 'Phrase 22 starts at bar 85, with an offset of −1 ms.',
    albums: [
      {title:'The Dark Side of the Moon', artist:'Pink Floyd', tracks:[
        ['Speak to Me, Breathe','4:01'],['On the Run','3:33'],['Time','7:06'],['The Great Gig in the Sky','4:44'],
        ['Money','6:32'],['Us and Them','7:41'],['Any Colour You Like','3:24'],['Brain Damage','3:51'],['Eclipse','2:04']
      ]},
      {title:'Wish You Were Here', artist:'Pink Floyd', tracks:[
        ['Shine On You Crazy Diamond (Part One)','13:31'],['Welcome to the Machine','7:27'],['Have a Cigar','5:08'],
        ['Wish You Were Here','5:40'],['Shine On You Crazy Diamond (Part Two)','12:23']
      ]},
      {title:'Animals', artist:'Pink Floyd', tracks:[
        ['Pigs on the Wing 1','1:25'],['Dogs','17:04'],['Pigs (Three Different Ones)','11:22'],['Sheep','10:24'],['Pigs on the Wing 2','1:25']
      ]}
    ],
    gridTitles: ['The Wall','The Division Bell','Meddle','The Piper at the Gates of Dawn','A Saucerful of Secrets',
      'Atom Heart Mother','A Momentary Lapse of Reason','Obscured by Clouds','More','The Final Cut','Pulse','The Endless River'],
    history: ['Time','Wish You Were Here','Dogs','Another Brick in the Wall (Part 2)','High Hopes','Echoes',
      'Astronomy Domine','Set the Controls for the Heart of the Sun','Atom Heart Mother','Learning to Fly'].map(title=>[title,'Pink Floyd']),
    fallback: {
      sidebar: 'Playlists\nPink Floyd<b>Studio albums</b>Early years\nThe Wall\nPulse · Live\nDeep cuts\n\nOn rotation\nAfter midnight\nSunday mornings\nLong drives',
      hero: '<strong>Time</strong>Pink Floyd\nThe Dark Side of the Moon',
      queue: 'Queue · 9 tracks\n\nWish You Were Here\nPigs (Three Different Ones)\nMother\nBrain Damage\nWelcome to the Machine\nIn the Flesh\nThe Great Gig in the Sky\nPigs on the Wing\nAnother Brick in the Wall',
      biography: '<b>Pink Floyd</b>London · 1965\nProgressive rock\nPsychedelic rock\n\nThe Dark Side of the Moon\nWish You Were Here\nAnimals\nThe Wall',
    }
  }
};

function collection(key) {
  return { ...musicSets[key], key, data: `data/${key}/` };
}

function demoCatalog(demo) {
  const shot = file => demo.key + '/' + file;
  const scene = file => demo.scenes + file;
  const tintedList = scene('spl-list-colors.webp');
  const folders = demo.data+'playlist-folders.yaml';
  const example = dataFiles[folders]
    ? ` <a href="${folders}" download>Download the folder tree</a> as a YAML example. It contains playlist names and folders only.`
    : '';
  const components = [
    {
      id:'simplaylist', category:2, name:'SimPlaylist', version:'2.0.1', date:'16 Dec 2026',
      layout:'simplaylist', credit:true,
      summary:'Browse albums as a grouped list, individual tracks, or a grid of covers.',
      shots:[
        [tintedList,'List','List view with Inset spacing and a soft background tint from each album cover.'],
        [scene('spl-grid.webp'),'Grid',`Fifteen ${demo.name} albums in Grid view with large tiles.`],
        [scene('spl-grid-open-colors.webp'),'Open album',`${demo.openAlbum} opens beneath its row, tinted by the cover.`],
        [scene('spl-rows-colors.webp'),'Rows','One cover per track, with the artist below the title and album colors enabled.'],
        [scene('spl-list.webp'),'Album colors','Switch between cover tints and a neutral background. Inset spacing stays the same.',tintedList],
        ['spl-prefs.webp','Preferences','Under Display Style, set Album spacing to Inset and turn on Album colors under Panel.'],
        ['shell-demo','JL Shell','Explore JL Shell with SimPlaylist at the centre.']
      ],
      features:[
        ['Choose a view','Switch from the classic List to experimental Rows or the Grid prototype. Hover over a Display Style option to preview List headings, Rows grouping or Grid tile sizes.'],
        ['Album colors','List uses Inset spacing by default. Turn on Album colors to tint each group from its cover.'],
        ['Sort and undo','Click a column header to sort, click again to reverse, or press ⌘Z to undo.'],
        ['Resume browsing','Long playlists reopen at the saved scroll position. A local cache keeps up to 1 GiB of artwork available.'],
        ['Group by metadata','Use a separate grouping pattern to keep adjacent tracks together even when their album artist tags differ.'],
        ['Try JL Shell','Install the experimental layout in Preferences. Switching saves the current layout so you can restore it later.']
      ]
    },
    {
      id:'scrobble', category:3, name:'Last.fm Scrobbler', version:'1.5.0', date:'25 Dec 2026',
      layout:'lastfm_scrobbler', doc:'docs/scrobbler.md', icon:'M4 20v-6m5 6V4m5 16V9m5 11V6',
      summary:'Scrobble to Last.fm, ListenBrainz, Libre.fm, and more, and see your Last.fm charts in a widget.',
      lead:'Send every play to one service or several at once: Last.fm, Libre.fm, ListenBrainz, Rocksky, teal.fm, Maloja, Koito, or Pleroma. The optional widget puts your Last.fm history next to your playlist.',
      setup:'Click <b>Connect</b> beside a service in <b>Preferences › Tools › Last.fm Scrobbler</b>. Scrobbling works with or without the widget, which shows Last.fm data only. Libre.fm, ListenBrainz, Rocksky, and Pleroma are new and not yet tested with real accounts.',
      shots:[
        [scene('history.webp'),'Recent tracks','Now Playing sits above your listening history. The footer shows your streak and today’s scrobbles.'],
        [scene('charts.webp'),'Charts','Compare your most played albums, artists, or tracks by week, month, or all time.'],
        [scene('bubbles.webp'),'Bubbles','The Playback 2025 view arranges your top albums as bubbles.'],
        ['scrobble-services.webp','Services','Connect services in Preferences, switch each one on or off, and see how many plays were sent.']
      ],
      sample:true, featured:true,
      features:[
        ['Many services','Connect any number of services. Each has its own queue, so an outage at one doesn’t hold up the others.'],
        ['Your own server','Scrobble to Maloja, Koito, or another server that speaks the ListenBrainz or GNU FM protocol.'],
        ['Recent tracks','See the last 10, 30, or 50 tracks with cover art and timestamps. The current track appears as soon as playback starts.'],
        ['Personal charts','Switch between albums, artists, and tracks. Choose a weekly, monthly, or all-time chart and open an entry on Last.fm.'],
        ['Daily listening','See today’s scrobble count and your current listening streak at the bottom of the widget.'],
        ['Slideshow','Cycle through recent tracks and your top albums, artists, and tracks. Right-click the button to set the interval and screens.'],
        ['Two chart styles','Browse a ranked grid of covers or switch to bubbles and hover to see each item’s rank.'],
        ['Offline listening','Scrobbles wait in a local queue when you’re offline. Open Preferences to inspect the queue or remove a pending entry.'],
        ['Now Playing','The widget updates immediately from local playback. The scrobbler submits eligible listens when you change tracks, pause, stop, or quit.']
      ]
    },
    {
      id:'tidal', category:3, name:'TIDAL', version:'0.4.1', date:'16 Nov 2026',
      layout:'tidal-browser', doc:null, icon:'M1 9l4-4 4 4-4 4zM9 9l4-4 4 4-4 4zM17 9l3-3 3 3-3 3zM9 17l4-4 4 4-4 4z',
      summary:'Search TIDAL, stream lossless audio, and sync playlists with your foobar2000 library.',
      lead:'Browse the TIDAL catalog inside foobar2000. Drag an album into a local playlist, queue a favorite, or sync playlists in both directions.',
      setup:'Sign in to TIDAL under <b>Preferences › Tools › Tidal</b>. Streaming quality depends on your subscription and the available release.',
      shots:[
        [scene('tidal.webp'),'Search','Search by track, album, or artist. Quality badges distinguish lossless and high-resolution releases.'],
        [scene('favorites.webp'),'Library','Browse favorites, saved albums, and playlists. Pull and Push sync playlists between TIDAL and foobar2000.']
      ],
      sample:true, featured:true,
      features:[
        ['Search and browse','Open an artist’s discography, explore albums and EPs, then go back to your previous scroll position and selection.'],
        ['Mix local and streamed music','Drag whole albums into a foobar2000 playlist or send individual tracks to the playback queue.'],
        ['Lossless playback','Hear FLAC by default when available. Choose a different quality for a particular playlist entry or switch to AAC to use less bandwidth.'],
        ['Playlist sync','Pull TIDAL playlists into foobar2000 or push playlists back. Playlist Organizer mirrors your TIDAL folder structure on import.'],
        ['Hi-res streaming','Playback begins with the first segment. The component prepares the next queued track while you listen.'],
        ['Track information','See credited artists, version names, and BPM tags. ReplayGain can match playback levels across tracks.']
      ]
    },
    {
      id:'waveform', category:1, name:'Waveform Seekbar', version:'2.3.0', date:'25 Dec 2026',
      tag:'waveform-seekbar', asset:'wave_seekbar', layout:'waveform-seekbar',
      summary:'See the whole track, zoom into a passage, and click to seek.',
      setup:'To match the playback preview, choose <b>Keep the cursor centred</b> under <b>Zoom</b> in Waveform Seekbar preferences. Pinch or scroll up on the waveform to zoom in.',
      shots:[
        [null,'Playback','Silent preview · Click the waveform to seek or drag the slider to explore the whole track.'],
        [shot('bpm-phrase.webp'),'Beat grid',`Phrase markers from BPM Analyzer on ${demo.beatTrack}. This view marks every 16 beats.`],
        ['wave-glow.webp','Glow','A bright RMS core fades out to the peaks.'],
        ['wave.webp','Heat','Color intensity follows the amplitude.'],
        ['waveform-layered-split.png','Layered','The gap between peak and loudness shows the crest factor.'],
        ['waveform-twotone-split.png','Two-tone','The left and right channels sit on opposite sides of the center line.']
      ],
      features:[
        ['Seek by sight','Click a quiet intro, a breakdown, or a peak to jump straight to it. An optional label shows elapsed time at the cursor.'],
        ['Zoom and pan','Pinch or scroll vertically over a passage to zoom. Scroll sideways to pan, or let the waveform follow playback.'],
        ['24 animated designs','Choose from seven categories, from sonar and lasers to woven cloth and fractal cities. Each design has its own settings, and seeking works the same in all of them.'],
        ['Compare channels','Switch between stereo, mono and split views. In split mode the left channel extends up and the right channel down.']
      ]
    },
    {
      id:'spectrum', category:1, name:'Spectrum Analyzer', version:'1.1.2', date:'4 Dec 2026',
      layout:'spectrum', credit:true,
      summary:'Follow frequencies in real time with bars or a continuous curve.',
      shots:[
        [null,'Playback','Silent preview · The amber line traces the level of each frequency from bass to treble.'],
        ['spec-curve.webp','Curve','Line and color bars in the P3 amber theme.'],
        ['spec-bars.webp','Bars','Peak caps and frequency labels for each bar.'],
        ['spec-window.webp','Filled','Filled curve and peak line below Waveform Seekbar.'],
        ['vscope-window.webp','Layout','Spectrum Analyzer alongside Vectorscope.'],
        ['spec-settings.webp','Settings','Preferences hide settings that don’t apply to the current view.']
      ],
      features:[
        ['Frequency analysis','Choose a Blackman-Harris or Hann window with an FFT size from 1,024 to 32,768 points.'],
        ['Curve or bars','Draw four curve styles at full width or up to 2,048 bars with per-bar frequency labels.'],
        ['Fixed dB range','Set the top and range. A given level always sits at the same height, even during a quiet passage.'],
        ['Hover readout','Point at the graph to read frequency, level and the nearest note with its offset in cents.'],
        ['Mid and side','Add the side channel as a second line in a complementary color.'],
        ['Fourteen themes','Pick a phosphor color, follow the system appearance or double-click to go full screen.']
      ]
    },
    {
      id:'spectrogram', category:1, name:'Spectrogram', version:'0.1.1', date:'4 Dec 2026',
      layout:'spectrogram', credit:true,
      summary:'Watch bass lines and transients unfold on a scrolling frequency map.',
      shots:[
        [null,'Playback','Silent preview · Brighter colors show louder sounds. Bass sits at the bottom and treble at the top.'],
        ['sgram.webp','Inferno','Higher levels appear in brighter colors.'],
        ['spectrogram-viridis.png','Viridis','Bass frequencies at the bottom, treble at the top.'],
        ['spectrogram-p3-amber.png','P3 amber','A single-hue display for an amber layout.']
      ],
      features:[
        ['Read the track','Time runs left to right and color shows level. Sustained notes form horizontal lines while sharp attacks appear as vertical streaks.'],
        ['Pause to inspect','Pause or stop playback to hold the image. Seeking resumes the trace from the new playback position.'],
        ['Align the axes','Rotate the plot or reverse the scroll direction to match a neighboring Spectrum Analyzer panel.']
      ]
    },
    {
      id:'vectorscope', category:1, name:'Vectorscope', version:'1.1.2', date:'4 Dec 2026',
      layout:'vectorscope', credit:true,
      summary:'Inspect stereo width and phase correlation with a glowing trace.',
      shots:[
        [null,'Playback','Silent preview · The trace widens as the channels diverge. The three bars show low, mid and high frequency correlation.'],
        ['vscope.webp','Stereo','Stereo trace and correlation meter.'],
        ['vscope-bands.webp','Bands','Three frequency bands with separate correlation readings.'],
        ['vscope-window.webp','Layout','Vectorscope beside Spectrum Analyzer.']
      ],
      features:[
        ['Stereo image','A narrow vertical trace shows a centered image. Wider shapes reveal differences between the left and right channels.'],
        ['Afterglow','Fading traces keep short changes visible as the music plays.'],
        ['Band colors','Separate bass, mids and treble by color and compare the correlation of each band.']
      ]
    },
    {
      id:'levelmeter', category:1, name:'Level Meter', version:'0.1.1', date:'4 Dec 2026',
      layout:'level_meter', credit:true,
      summary:'Monitor peak, RMS, and loudness levels or switch to analog VU meters.',
      shots:[
        [null,'Playback','Silent preview · Separate left and right needles follow the track with the 300 ms response of a VU meter.'],['meter.webp','Analog','Separate VU needles for the left and right channels.'],['levelmeter-digital.png','Digital','Peak and RMS bars beside loudness readings.']],
      features:[
        ['Peak and RMS','A slim peak indicator rises above the wider RMS bar. Show either reading on its own or both together.'],
        ['Catch clipping','A light stays on after a peak crosses 0 dBFS. Reset it to start checking a new passage.'],
        ['Loudness','Use LUFS readings to compare perceived loudness across tracks.']
      ]
    },
    {
      id:'plorg', category:2, name:'Playlist Organizer', version:'1.5.2', date:'15 Nov 2026',
      layout:'plorg', icon:'M3 6V4h7l2 3h9v13H3z M3 10h18',
      summary:'Import playlists from other players and organize them in nested folders.',
      setup:`<a href="#layout">See the full layout</a> with Playlist Organizer beside SimPlaylist.${example}`,
      lead:'Bring playlists over from Strawberry, DeaDBeeF or Vox. Group them by artist, genre or occasion and drag them between folders.',
      shots:[[shot('plorg.webp'),'Folder tree',`The play icon marks ${demo.playlist}. The numbers count tracks in a playlist or entries directly inside a folder.`]],
      features:[
        ['Organize your collection','Keep studio albums and live sets in an artist folder. Drag an entire folder to move its playlists together. Use Export Tree to save the structure as YAML.'],
        ['Import playlists','Right-click in Playlist Organizer and choose Import. Pick Strawberry, DeaDBeeF or Vox, load a YAML tree, or bring over a Windows foo_plorg layout from theme.fth.'],
        ['Traktor playlist sync','In development · Link a foobar2000 playlist to one in Traktor. Review changes made in Traktor before bringing them back into foobar2000.']
      ]
    },
    {
      id:'queuemanager', category:2, name:'Queue Manager', version:'1.2.1', date:'7 Nov 2026',
      asset:'queue_manager', layout:'queue_manager', icon:'M3 5h18M3 11h10M3 17h8m5-4 6 4-6 4z',
      guideOnly:true, split:true,
      shots:[[shot('queue-manager.webp'),'Queue','Nine requests in play order. Drag a row in Queue Manager to move it up or down.']],
      summary:'See what plays next and drag tracks into a new order.',
      features:[['Drop into position','Drag a track from SimPlaylist straight to the place where it should play.'],['Live queue','The panel updates when you add or remove a track elsewhere in foobar2000.']]
    },
    {
      id:'albumart', category:2, name:'Album Art', version:'1.2.0', date:'5 Dec 2026',
      asset:'album_art', layout:'albumart_ext', icon:'M3 3h18v18H3z M3 17l6-6 4 4 3-3 5 5 M15 7h1v1h-1z',
      guideOnly:true, split:true,
      shots:[
        [scene('album-wide.webp'),demo.openAlbum,'In a wide panel, Hero puts the track details to the left of the cover.'],
        [scene('album-square.webp'),demo.squareAlbum,'In a square panel, the text moves below the cover. The background picks up the colors of the artwork.'],
        [scene('album-time.webp'),demo.trackTitle,'The cover stays in proportion, with the title, artist and album underneath.']
      ],
      summary:'Show the artwork of the playing or selected track.',
      features:[['Classic view','Choose which kind of artwork each panel displays. Place multiple panels side by side to see different covers.'],['Hero view','Show the cover against a backdrop derived from it, along with the title, artist and album.']]
    },
    {
      id:'playback-controls', category:2, name:'Playback Controls', version:'0.2.0', date:'5 Dec 2026',
      asset:'playback_controls', layout:'playback_controls', doc:'extensions/foo_jl_playback_controls_ext/README.md',
      icon:'M3 6v12M8 5v14l10-7zM21 6v12',
      guideOnly:true, split:true, thumbnail:shot('controls-stacked.webp'),
      shots:[
        [shot('controls-full.webp'),'Full','Transport and volume sit alongside the playing track and elapsed time.'],
        [shot('controls-compact.webp'),'Compact','Previous, play or pause, next and volume fit in a narrow strip.'],
        [shot('controls-stacked.webp'),'JL Shell','JL Shell gives the track name its own row above the controls.']
      ],
      summary:'Put transport, volume, and track information in one panel.',
      features:[['Arrange the controls','Right-click the standalone panel to change the display mode and button order.'],['Player bar','In JL Shell, the track title sits above the transport buttons, time and volume. Click the title to jump to the playing track.']]
    },
    {
      id:'shell', category:2, name:'JL Shell', version:'0.2.1', date:'8 Dec 2026',
      layout:'jl_shell', doc:'extensions/foo_jl_shell_mac/README.md', icon:'M3 4h18v16H3zM3 15h18M9 4v11',
      thumbnail:scene('shell-overview.webp'),
      summary:'An experimental full-window layout with a sidebar, inspector, and player bar.',
      setup:'Save a copy of your layout first. Use Try JL Shell in SimPlaylist Preferences, or replace the entire layout with <code>jl_shell</code>.',
      features:[['Switch pages','Keep the sidebar and player bar in place while switching between Playlist and Now Playing.'],['Make room','Fold away the visualization pane to see more tracks. Right-click its button to choose the visualizers.'],['Choose your panels','Use the panel switches in JL Shell Preferences with the built-in presets. For a custom sidebar and inspector, select From the layout line.']]
    },
    {
      id:'effects_dsp', category:3, name:'Effects DSP', version:'1.0.0', date:'16 Feb 2026',
      doc:'README.md#effects-dsp', icon:'M5 3v5m0 4v9m7-18v10m0 4v4m7-18v3m0 4v11M2 8h6v4H2zm7 5h6v4H9zm7-7h6v4h-6z',
      guideOnly:true, split:true,
      shots:[
        ['effects/reverb.webp','Reverb','Set the size and damping of the room, then balance the reverb against the original signal.'],
        ['effects/echo.webp','Echo','Choose the delay between repeats, how quickly they fade and the balance with the original sound.'],
        ['effects/chorus.webp','Chorus','Blend the original with a delayed copy. Adjust the modulation rate and depth to change the movement.'],
        ['effects/phaser.webp','Phaser','Choose the number of stages and adjust the rate, depth and feedback of the sweep.'],
        ['effects/wahwah.webp','Wah-wah','Set the center frequency and range of the sweep. Increase resonance for a more pronounced peak.'],
        ['effects/tremolo.webp','Tremolo','Rate controls how fast the volume pulses. Depth sets the size of each pulse.'],
        ['effects/vibrato.webp','Vibrato','Change how fast the pitch oscillates and how far it moves.'],
        ['effects/iir-filter.webp','IIR filter','Choose a filter type, then adjust the frequency and bandwidth. The available controls depend on the filter.'],
        ['effects/pitch-shift.webp','Pitch Shift','Move the pitch up or down in semitones while keeping the tempo.'],
        ['effects/tempo-shift.webp','Tempo Shift','Change the tempo by a percentage while keeping the pitch.'],
        ['effects/rate-shift.webp','Rate Shift','Change the playback rate. Pitch and tempo move together.']
      ],
      summary:'Add any of eleven effects to your DSP chain, from reverb to pitch shift.',
      setup:'Open <b>Preferences › Playback › DSP Manager</b> and add the effects you want to the active chain.',
      features:[['Space and modulation','Choose echo, reverb, tremolo, phaser, wah-wah, chorus, vibrato or an IIR filter.'],['Speed and pitch','Use Pitch Shift, Tempo Shift or Rate Shift to change playback. Each effect has its own settings.']]
    },
    {
      id:'bpm', category:3, name:'BPM Analyzer', version:'0.1.0', date:'3 Nov 2026',
      icon:'M2 12h5l3-9 4 18 3-9h5',
      summary:'Detect tempo, review BPM tags, and find the beat grid for Waveform Seekbar.',
      guideOnly:true,
      shots:[
        [shot('bpm-grid.webp'),'Beat grid',`${demo.beatTrack}. Waveform Seekbar shows a marker every 16 beats. At ${demo.tempo} that’s ${demo.interval} between lines.`],
        [shot('bpm-phrase.webp'),'Phrase detail',`In Waveform Seekbar, hover a line to read the phrase, bar and timing offset. ${demo.phrase}`]
      ],
      setup:'Right-click selected tracks and choose <b>BPM › Analyze BPM…</b>. Review the results before writing tags.</p><p>To see the grid in <a href="#waveform">Waveform Seekbar</a>, turn on <b>Phrase Markers</b> in its preferences. Choose 16 or 32 beats. For the hover readout, open the waveform’s gear menu and choose <b>Analytics: Loudness and Readout</b>.',
      features:[['Review the tempo','Check the proposed tempo for each track. Double or halve a BPM value from the track menu.'],['Beat grid','The grid follows the music’s tempo. In 4/4, the 16-beat setting marks every four bars and the 32-beat setting marks every eight.']]
    },
    {
      id:'biography', category:3, name:'Biography', version:'1.0.0', date:'30 Dec 2025',
      tag:'foo_jl_biography', layout:'biography', doc:null, icon:'M16 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0M4 21a8 7 0 0 1 16 0',
      guideOnly:true, split:true,
      shots:[[scene('shell-bio.webp'),'Artist profile',`${demo.artist} in the Biography panel. Scroll through the artist profile with genre tags at the bottom.`]],
      summary:'Read about the artist playing now, with biographies and tags from Last.fm.',
      features:[['Artist profiles','Follow the biography as the playing artist changes. Scroll through genre and style tags in the panel.'],['Local cache','Recently loaded biographies stay available offline for 7 days.']]
    }
  ];

  // The image index is complete before rendering, even on a checkout without covers.
  for (const component of components) {
    if (!images.has(component.thumbnail)) delete component.thumbnail;
    if (!component.shots) continue;
    const shots = component.shots.filter(([file,,,tinted]) =>
      !file || file === 'shell-demo' || (images.has(file) && (!tinted || images.has(tinted))));
    if (shots.length) component.shots = shots;
    else delete component.shots;
  }
  return components;
}

// Waveform Seekbar's animated designs. Stills and clips: img/waveform/<file>.webp and .mp4.
const waveDesigns = [
  {name:'Light', intro:'Lamps, lasers and lenses, with the cursor as the source of light.', designs:[
    ['canyon-sun','Canyon Sun','The cursor is the only sun in a dark canyon, and the waveform is the matter it lights. Light has a speed here, so every kick runs down the strip as a bright front.'],
    ['reference-beam','Reference Beam','A laser shines through a slit shaped like the track, and the strip shows the diffracted light. The played part is sharp and bright, the rest soft, and ripples spread from the cursor.'],
    ['branched-flow','Branched Flow','The cursor fires a sheet of light into the music still to come. It splits into branches like a river delta, and the branches follow the coming spectrum.'],
    ['polariscope','Polariscope','The track presses on a bar of clear resin between two polarizers. The colors are the stress inside it: more fringes mean more level.'],
    ['light-band','Light Band','A lacquer disc is cut from the track and lit by one lamp at the stylus. Diffraction rings cover the played grooves; the uncut lacquer ahead stays black.']
  ]},
  {name:'Signal', intro:'Instruments that listen: radio, sonar and particle detectors.', designs:[
    ['dedispersion','Dedispersion','The unplayed track is a radio signal that has crossed a galaxy, with every hit smeared into a curve. The cursor swings the curves upright, and behind it the beats stand as clean lines.'],
    ['towfish','Towfish','A side-scan sonar survey. The waveform is the black water under the fish, the spectrum is the seabed beside it, and the part ahead is only a chart.'],
    ['event-display','Event Display','A particle beam crosses a bubble chamber. Every hit is a collision that throws out curling tracks: wide arcs for bass, tight spirals for highs.']
  ]},
  {name:'Matter', intro:'Fluid, growth and ice that the cursor changes for good.', designs:[
    ['hysteresis','Hysteresis','Black magnetic fluid in the shape of the track. The cursor is a magnet: ahead of it the fluid is a calm mirror, behind it a forest of spikes that stay.'],
    ['plasmodium','Plasmodium','The track is food on a plate and the cursor is the growing edge of a slime mold. Behind it the veins thin out to the ones it needs, and they pulse with the bass.'],
    ['draft','Draft','A sheet of sea ice seen from the side; its depth is the loudness. The cursor breaks it into crystals, and sunlight falls through the rubble behind.']
  ]},
  {name:'Structure', intro:'How the track is built: repeats, harmony and form.', designs:[
    ['rhyme-vault','Rhyme Vault','Every arch joins two moments of the track that sound alike. The cursor lights the arches that lead from the passage playing now.'],
    ['light-cone','Light Cone','A landscape of every possible excerpt of the track, short ones at the bottom and long ones at the top, colored by harmony. The present is a horn that opens upward from the cursor.'],
    ['changes','Ringing the Changes','The twelve notes of the scale are twelve silk strands that may only swap places with a neighbour. The track becomes a braided rope, and you can watch a key change being plaited.'],
    ['slit','Slit','Each pixel column is a slice of a different fractal. The harmony picks which one, so the strip shows the path the music takes through them.']
  ]},
  {name:'Arcade', intro:'Particles, falling grains and grass that react to every hit.', designs:[
    ['formation','Formation','The waveform is a docked fleet of bullets. Every hit fires a volley that opens into a turning figure, then drops back in and builds the played wave.'],
    ['assay','Assay','The unplayed track is raw ore. The cursor cuts it into grains that fall and settle in layers: bass at the bottom, mids above, highs on top.'],
    ['one-wind','One Wind','A meadow where every blade is one moment of the track. Each gust at the cursor also bends the grass in every other passage that sounds like now.']
  ]},
  {name:'Craft', intro:'Ink on water and thread on a loom.', designs:[
    ['raked-ink','Raked Ink','The track floats as bands of ink on a marbling bath. The cursor is the stylus, and every hit it passes is pulled through the ink.'],
    ['bar-loom','Bar Loom','The track is folded at its bar length and woven: across is the whole track, down is one bar. A steady kick makes even bands, and a fill shows as a flaw in the cloth.']
  ]},
  {name:'Cosmos', intro:'Cosmic architecture made of 3D fractals: the Mandelbulb and its relatives.', designs:[
    ['basilica','Basilica','One long temple in open space, grown from Mandelbulbs. Its domes stand on the loudest passages. Moonlit stone waits ahead, and behind the cursor, a star inside a living bulb, warm light burns in every window.'],
    ['hollow-moon','Hollow Moon','A moon hollowed out by the track: ribbed vaults hung with fractal rosettes, and the opening they leave is the waveform. The cursor ignites a nebula in it, coloured by the harmony.'],
    ['shipyard','Shipyard','A ship as long as the song, still in its dock: bare steel truss ahead of the cursor, a plated and lit hull behind it. Welders at the cursor throw sparks on every hit.'],
    ['daybreak','Daybreak','A city of fractal towers seen from low orbit; its skyline is the loudness. The cursor is the sunrise: daylight and long shadows behind it, and ahead a night lit by windows.']
  ]}
];

const updates = [
  ['scrobble','Scrobble to Last.fm, ListenBrainz, Libre.fm, and other services at the same time.'],
  ['waveform','Four new animated designs build cosmic architecture from 3D fractals.'],
  ['waveform','Twenty animated designs in six categories draw the waveform and the cursor as one picture.','2.2.0','25 Dec 2026'],
  ['simplaylist','List adds space above and below each album. A pointer in Grid shows which album is open.'],
  ['simplaylist','Three display styles and faster opening for long playlists.','2.0.0','8 Dec 2026'],
  ['shell','The compact title bar now curves around the window buttons.'],
  ['albumart','Hero view pairs the cover with a backdrop drawn from its colors.'],
  ['shell','The first preview brings multiple components into one window.','0.2.0','5 Dec 2026'],
  ['playback-controls','A compact transport panel for standalone layouts and JL Shell.'],
  ['spectrum','Light and dark color options, plus an immediate redraw when the panel reopens.']
];

const spectrumReleases = [
{v:'1.1.2',d:'4 Dec 2026',open:1,g:[['Added',['<b>Light or dark colours</b>: “Use” under Appearance draws with the light or the dark colours, or follows foobar2000 (System, the default).']],['Fixed',['<b>Start delay</b>: moves at once when shown again instead of after about 3 s.','<b>Preferences</b>: the page title sits where foobar2000’s own titles do.']]]},
{v:'1.1.1',d:'9 Nov 2026',open:1,g:[['Fixed',['<b>Pixel alignment</b>: the drawing sits on whole device pixels, so a panel between pixels is no longer resampled every frame (thanks <a href="https://github.com/Scannou">@Scannou</a>, #59).']]]},
{v:'1.1.0',d:'30 Oct 2026',open:1,p:'Display P3 colours contributed by <a href="https://github.com/Scannou">@Scannou</a> (#55).',g:[['Changed',['<b>Display P3 colours</b>: themes and custom colours show at full saturation on wide-gamut screens.','<b>Colour mixing</b>: shadow, peaks, gradients and color bars mix in P3.','<b>Color wells</b>: a picked colour is what is drawn.']]]},
{v:'1.0.0',d:'20 Oct 2026',p:'Contributed by <a href="https://github.com/Scannou">@Scannou</a>.',g:[['Added',['<b>Own FFT</b> with Blackman-Harris or Hann window.','<b>Mid + side</b>, <b>Curve detail</b> (full to 1/3 octave), <b>Top and Range</b>.','<b>Hover readout</b> with note and cents; <b>Presets</b>; <b>Phosphor themes</b>; <b>Legend</b>.']],['Changed',['<b>Defaults</b>: line + color bars, P3 amber, 90 dB range, RMS averaging at 255 ms.','<b>Peak line</b>: holds 920 ms, then falls 12 dB/s.']]]},
{v:'0.3.0',d:'12 Oct 2026',g:[['Added',['<b>Full-screen view</b>, <b>compact-bass log scale</b>, <b>RMS averaging</b>, <b>spectral slope</b>, <b>curve styles</b>.']],['Changed',['<b>Display-synced redraw</b> on macOS 14 and newer; motion independent of frame rate.']]]},
{v:'0.2.0',d:'9 Oct 2026',g:[['Added',['<b>Auto bar count</b> up to 2048, <b>per-bar labels</b>, <b>frequency readout</b>, denser frequency axis.']]]},
{v:'0.1.0',d:'3 Oct 2026',g:[['Added',['First release: real-time FFT bars and curve, three-layer dynamics, ten colour themes.']]]}];
