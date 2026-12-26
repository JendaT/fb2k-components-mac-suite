# Defects found during the extraction

Each one is moved as it is, with a test that records it where the last column names one. Fixing is the user's decision, in commits of its own. The maps in `map/` list more that nobody has met again yet.

**First to decide:** the three marked with a star. They lose data, end the player, or are probably audible.

## Loses data, crashes or hangs

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| * Effects DSP | stretch effects, SoundTouch's asserts | They end the player: exactly 16 channels; rate below -100 %; stereo tempo shift in chunks of 1 or 31 frames (arm64) | `StretchStopTests` |
| Effects DSP | stretch effects | The first chunk throws above 192 kHz or at 17 or more channels, even at amount 0 | recorded |
| Effects DSP | rate of exactly -100 % | Loops or writes out of bounds, by the map. Not run | - |
| Tidal | `parseURL` | Never returns for a web link with a malformed escape (`https://tidal.com/browse/track/%FF`) | recorded |
| Tidal | response parsing | A null, array or object as a count raises an exception (no longer for a pasted track link); a count above 2^63 becomes negative | recorded |
| Tidal | `FlacFromFmp4` | A 64-bit box length isn't checked for overflow, so parsing can jump backwards | recorded |
| Cloud Streamer | `MixcloudParser`, `YtDlpParser` formats, `MetadataCache` | `"data": null`, a `format_id` that isn't text, wrong types in the cache file, or a tag that isn't UTF-8 raise an exception | `Tests/` of the component |
| Waveform Seekbar | `requestWaveform` | Calls listeners with `m_pendingMutex` held in its second cache check | reading only |

## Wrong sound, picture or behaviour

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Effects DSP | `BiquadFilter`, first-order lowpass and highpass | `a1` has the wrong sign on `cos(w0)`. At 1 kHz and 44.1 kHz the lowpass passes 0 Hz at 0.125 instead of 1, the highpass the top of the band at 1.99 instead of 1 | `core/effects_dsp/tests/BiquadFilterTests.cpp` |
| Effects DSP | echo | Flush clears half of the buffer, so delays up to 2.5 s repeat old audio after a seek | recorded |
| Effects DSP | IIR, WahWah | Unstable above half the sample rate | recorded |
| Effects DSP | tag overrides `pitch_amt`, `tempo_amt`, `pbrate_amt` | Never apply: nothing calls `on_new_track` | reading only |
| Effects DSP | stretch effects | The tail of a stream isn't played at the end | the map |
| Queue Manager | `StopAfterQueuePolicy::onQueueAdvancedToEmpty` | Doesn't know whether Stop After Current was already set, so a later refill or skip can clear a flag the user had set | in part; needs a look in the app |
| Level Meter | `MeterRenderer.mm`, Theme face with glass | The face turns opaque black in light appearance too | `preview.sh --check` |
| Level Meter | `MeterRenderer.mm`, LED segments with glass | The gaps between segments are opaque black instead of clear | `preview.sh --check` |
| Vectorscope | `updateColorMode` | A stored `color_mode` above 2 draws the dark colours, but the panel's appearance stays the system's | `ScopeReferenceTests.mm` |
| Vectorscope | preferences | An unknown `correlation_position` draws the meter at the bottom, while the page shows Auto | drawing only |
| Spectrogram | `SpectrogramEngine.cpp` | One NaN sample makes all levels NaN in each column that hears it | `SpectrogramEngineTests.cpp` |
| Spectrogram | `SpectrogramColormaps.h` | A stored map number of 23 or more draws Inferno but reads its sRGB numbers as Display P3 | `SpectrogramColormapsTests.cpp` |
| Spectrogram | `SpectrogramEngine.cpp`, `configure` | A lowest frequency below 5 Hz is raised to 5 in the picture but not on the axis | `SpectrogramEngineTests.cpp` |
| Cloud Streamer | `buildTracklistQuery` | `"` and `\` in user or slug aren't escaped | `MixcloudParserTests.mm` |
| Cloud Streamer | `isValidYtDlpBinary` | The allowed folders are a text prefix: `/opt/homebrew/bin/../../../usr/bin/true` passes | `YtDlpWrapperTests.mm` |
| Cloud Streamer | `CloudParts`, `decomposing` | Accented letters reach yt-dlp decomposed, as `NSTask` passed them on: a search for "Björk" is sent as "Bjo" + U+0308 + "rk", and an address with such a letter gets another escape. Whether SoundCloud and Mixcloud take both alike wasn't tried | `CachesTests.mm`, `argumentsOfYtDlp` |
| Cloud Streamer | CUE sheet | A negative start time gives `0-1:0-1:0-37` | `CueSheetTests.cpp` |
| Waveform Seekbar | `getDatabasePath` | Cuts `file://` without decoding percent escapes | reading only |

## Odd input, small effect

| Component | What happens |
|---|---|
| Tidal | `parseURL` accepts foreign hosts that end in `tidal.com`; an encoded NUL cuts a track id; `1%2F2` gives id 1 |
| Tidal | File names: `/` stays when a combining mark follows; the 180-unit cap can split a surrogate pair; `"a. ."` ends in a dot |
| Tidal | An ISRC with a trailing newline is accepted; `12024-01-01` reads as 2024; a stored quality outside 0 to 4 goes through; the sign-in check and the 403 fallback ignore the error's domain; the rate limiter follows the wall clock |
| SimPlaylist | `decodeScrollAnchor` accepts UTF-16 and keeps the first of equal JSON keys; File Info cuts gain and peak texts after 31 characters; the cover guard doesn't resolve `..` on the Mac |
| Intake | JSON: 2^63 reads as -2^63; `-1e400` as -infinity; a leading U+FEFF is dropped; UTF-16 and trailing commas are accepted |
| Intake | A path that isn't UTF-8 makes invalid JSON in `setupSpecJson`; an id that isn't UTF-8 becomes empty in `formatRunFile` |
| Plorg, Intake | A lone byte A9 counts as U+FFFD, any other stray byte leaves the text raw; a leading U+FEFF is dropped before folding |

## Tests

| Component | What happens |
|---|---|
| Album Art | `testFetchesDrainAtQuit`: 20 fake fetches spin on a queue that runs 18 at once here. Under load the abort block gets no thread and the test fails. Old and new gate alike |
| Intake | `IntakeMockExecuteModesTests.mm:235` wants a real run to finish in under 0.6 s. It failed once on a heavily loaded machine and passed 5 of 5 alone |

# Second round

## Loses data or hangs

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Plorg | `foo_plorg.yaml` | A tree file that is unreadable, not UTF-8 or without nodes is overwritten with a default tree, without a backup | `unusableFileIsReplaced`, `fileThatIsNotUtf8` |
| Plorg | tree | Moving a node into a playlist drops it from the tree | `movingIntoAPlaylistLosesTheNode` |
| Plorg | tree file | A line break in a name cuts the name off when the file is read back | `TreeTextTests` |
| Scrobble | `ScrobbleQueueFile::load` | A queue file that can't be decoded is deleted without a backup, and the unsent plays with it | `damaged_file` |
| Waveform Seekbar | playback listener list | Stays locked while the seekbars are told; a controller that dies inside its own event would deadlock | reading; `PlaybackCallbackTests` in part |
| Intake | `findOutputWriter` | Asks the system with no time limit: one process stuck in the kernel blocks it, and the scan for leftover runs with it | - |
| Intake | `IntakeLoader` `applyReconfigure` / `armParseRetry` | New settings within the second before an E_PARSE retry leave `parseRetryArmed` set: the next unreadable sidecar logs "retrying in 1 s", but no retry comes | core `IntakeLoaderTests`, `theRetryLostToNewSettings` |
| Intake | `IntakeWatcher::stop` | Called from inside the handler, it destroys that handler while it runs, captures included | core `IntakeWatcherTests`, `stopping` |
| Tidal | `AuthFlow::finishRefresh`, `signOut` | Signing out while renewed tokens are being saved leaves tokens or personal details stored; the next start can be signed in again | "sign out: while the refreshed tokens are being saved", "... between the two tokens being saved" |
| Tidal | `AuthFlow::finishRefresh`, `install` | A new sign-in while renewed tokens are being saved: the old session overwrites the stored new one | "browser: signed in while refreshed tokens are being saved" |
| Tidal | `ApiClient::close`, `AuthFlow::finishRefresh` | Renewed tokens are lost when the program quits during the renewal, and count as a success when they can't be saved; the next start uses the old refresh token, which TIDAL may no longer accept | "quit: during a refresh", "refresh: new tokens that can't be saved" |
| Tidal | Pull, quitting | A pull in its preview goes on after the client is closed: it still asks, and after Apply it removes playlists | "pull: the program quits" |
| Tidal | Pull, import | A new playlist that gets only some of its tracks isn't reported, nor is one that foobar2000 refuses to create | "pull: imports that fail", "pull: foobar2000 refuses" |

## Everything else

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Album Art | reading tags | A field with unreadable text hides the next name of the same field (`ALBUM ARTIST` before `ALBUMARTIST`) | `TrackInfoTests` |
| Album Art | `RemoteArtwork` equality | A result with neither a hash nor a full link isn't equal to itself | `RemoteArtworkTests` |
| Album Art | Deezer query | A `"` followed by a combining mark stays and ends the quoted value early | `sources.json`, queries |
| Effects DSP | IIR Filter popup | A stored filter type outside 0 to 11 shows as empty and is sent as -1 as soon as any other row changes. Both values pass audio through | `EffectSettingsTests` |
| Effects DSP | Phaser popup | 2.5 stages shows "2" but sends 3 | `EffectSettingsTests` |
| Effects DSP | all popups | Pressing Return in an unedited field replaces the exact value with the rounded text | `settings.txt` |
| Effects DSP | tag numbers | "inf", "nan", hexadecimal and any size are accepted. No effect today, because the tags never apply | `TagNumberTests` |
| Level Meter | `MeterSession::tick` | If the panel was at rest and sound comes and goes while its window is covered, the old maxima and loudness stay on screen after uncovering, until something else redraws them | `MeterSessionTests.cpp` |
| Level Meter | preferences page | A stored style other than 0 or 1 can show the other style's page than the meter draws (-1: Analog page, digital meter) | `MeterPreferencesTests.cpp` |
| Level Meter | preferences page | Numbers are cut to 32 bits and shown unclamped, e.g. "RMS window -2147483648 ms" | `preferences.txt` |
| Plorg | - | A quote followed by a combining mark is written unescaped; a real YAML parser may refuse it | `TreeTextTests`, lost names |
| Plorg | - | The model doesn't stop a folder from being moved into itself; only the drop code checks | none |
| Plorg | - | Turning path encoding off can rename a node (`P (2)`) without saving the tree or telling the panels | `migrationThereAndBack`, the rename only |
| Plorg | - | Two lookups for a foobar2000 name (`TreeOps`, `PlaylistTree`) follow different rules | recorded cases |
| Plorg | Strawberry import | With path-encoded names on, a playlist imported into a folder is offered again next time, because the check uses the bare name | `importedIntoAFolderIsOfferedAgain` |
| Plorg | Vox and DeaDBeeF import | Into a folder with path-encoded names on, the playlist gets its bare name, so its row in the tree doesn't find it | `voxIntoAFolderLosesItsPlaylist` (Vox; DeaDBeeF uses the same code) |
| Plorg | Strawberry import | After a foobar2000 playlist whose name can't be read, all later ones count as missing and are offered again | `unreadableNameHidesTheRest` |
| Plorg | Strawberry import | `file://server/share/x` becomes the relative path `server/share/x` on the Mac | `strawberry.txt` |
| Queue Manager | `QueuePanel::accessibilityText` | Says "1 items" | `QueuePanelTests` |
| Queue Manager | `QueuePanel::actionFor` | The forward delete key does nothing; only Backspace removes | `QueuePanelTests` |
| Queue Manager | `QueueDrop::hoverEffect` | Text with a TIDAL link in mid-line, and files, are accepted while hovering and refused on drop | `QueueDropTests` |
| Queue Manager | `QueueActions::queueLinks` | The insertion line is ignored. Playlist and position are fixed at drop time and the insert's result isn't checked, so wrong tracks can be queued | none |
| Queue Manager | `removeSelectedItems`, `moveRows` | No check that the list is current, unlike Play: a change within 50 ms or during the drag hits other tracks | none |
| Queue Manager | `trackLinks` / `TidalBrowserController` `pasteboardWriterForRow` | Each dragged row carries the links of all rows and the Mac joins the items: 3 rows queue 9 tracks | none; `QueueDropTests` records only that repeated links are kept |
| Scrobble | `ScrobbleStreakCache.mm` `isValidForDuration:` | A change of time zone is noticed only if local midnight differs, though the code was meant to compare names | `Tests/StreakCacheFacadeTests.mm` `time_zone_change` |
| Scrobble | `LastFmClient.mm` `executeUnsignedGETRequest` | `NSURLQueryItem` leaves `+` unescaped (tried): artist `A+B` goes out as `artist=A+B`, which form decoding reads as `A B`. How Last.fm reads it is unknown | `LastFmApiTests` `plus_in_a_name` |
| Scrobble | `AuthFlow` | Starting a sign-in while signed in signs the user out until restart, although the session is still stored | `scenarios.txt`, "signing in again while signed in" |
| Scrobble | `ArtistImages` | Quotes in `url('...')` stay in the address; a blank `og:image` stops the search | - |
| Scrobble | `Account::start`, `ownsQueue` | If foobar2000 ends while it asks whose queue it is, after a token service was signed in again as another account, the next start sends the old account's plays with the new token, without asking | `service_scenarios.txt`, "ended while asking whose queue it is, after signing in as another" |
| Scrobble | `mayHaveArrived`, Pleroma | A reply cut inside its headers, or a cut chunked body, is retried although the server has the play, so it can be posted twice | `BrokenConnectionTests` `answers_cut_elsewhere_are_retried` |
| Spectrogram | `SpectrogramSettingsPage.cpp`, `setFrequencyRange` | An emptied lowest-frequency field stores 0, below the field's minimum of 10. The engine raises it to 5, but on the logarithmic scale every axis position becomes NaN: grid lines, labels and readout | `SpectrogramSettingsPageTests.cpp`, `SpectrogramEngineTests.cpp`, `preferences.txt` |
| Shell | `core/shell/HostElements.cpp` | A registered element that throws while names are compared ends the search. Elements after it count as not installed, and hosting one of them reports "the element threw". | - |
| Shell | `JLShellFold.mm`, `animateFold` then `animateUnfold:` | Opened again while its 0.2 s fold still runs, the pane counts as open but stays hidden until toggled twice more. Drawers and per-page folds use the same code (not tried) | `FoldStateTests.cpp` (state and calls only); the view by a probe |
| SimPlaylist | `GroupCacheCodec` (existing) | A group header that still starts with a byte order mark is written to the cache file with it but read back without it, because `NSJSONSerialization` drops it. The cached layout then differs from a fresh detection. Recorded in `GroupCacheCodecTests` | - |
| SimPlaylist | `ScrollAnchorCodec`, `parseJson` in core/common (new, small) | An anchor row whose offset is below double range (`-1E400`) is refused; Foundation read it as minus infinity | - |
| SimPlaylist | `ScrollAnchorCodec` (new, small) | Anchor rows in UTF-32 are no longer accepted | - |
| SimPlaylist | `SimPlaylistView.mm` `drawDiagnostic:color:inRow:` | With debug rendering on, AppKit now and then gives nil for the monospaced font and the draw throws | no test (intermittent) |
| SimPlaylist | `SimPlaylistView.mm` `performKeyEquivalent:` | With Caps Lock on, the list doesn't take Cmd+Z, Cmd+Shift+Z, Cmd+F or Cmd+G | `SimPlaylistViewInputTests` |
| Spectrum | - | Emptying Lowest frequency and pressing Return stores `min_hz=0`: the field shows 0, the panel draws from 10 Hz. Emptying Highest frequency stores lowest + 100 Hz. | `SettingsPageTests`: `anEmptiedFrequencyIsZero`, `changesAsRecorded` |
| Tidal | `ManifestParser` | The sum of SegmentTimeline durations overflows and wraps (`d=INT64_MAX r=1` gives -2) | recorded |
| Tidal | `parsePastedCode` | If the query or fragment holds a character needing an escape, the code in it stays undecoded (`code=a%2Bb&state=x y` gives `a%2Bb`) | recorded |
| Tidal | `updatedDate` | A playlist's `lastUpdated` on 30 February reads as 1 or 2 March; nothing uses the date | recorded |
| Vectorscope | preferences, crossover fields | Emptying a field stores 0. The field stays empty, while drawing and a reopened page use the lowest value | `Tests/fixtures/page-actions.txt`, `core/vectorscope/tests/ScopePageTests.cpp` |
| Vectorscope | `correlation_position`, page side of the known defect | Values outside 0 to 4 show as Auto on the page, whatever the panel does with them | `Tests/fixtures/page-stored.txt`, `ScopePageTests.cpp` |
| Waveform Seekbar | `extractBpmFromInfo` | An unreadable first BPM field gives 0 and hides a good later one | PlaybackCallbackTests |
| Waveform Seekbar | `gradient_bands` | The stored value is cut to 32 bits before it is looked up | reading only |
| Waveform Seekbar | `loopStep` (`BeatJump.h`), `MixerController::check` | A seek from elsewhere, from inside a loop to less than 0.5 s past its end, counts as an overrun and goes back into the loop; with the DSP it is a real seek to the loop's start | `mixer.txt`, "seeks from elsewhere past a loop's end" (two scenarios) |
| Waveform Seekbar | `MixerController::beginLoopDrag` | Tests the loop before `ready()`, which can end it: after a change of the grid setting an Option-drag with the bar hidden drags an empty loop and the click does nothing | `mixer.txt`, "an Option-drag just after the grid's setting changed" |
| Waveform Seekbar | `RenderGate::begin` | Request 0 counts as failed from the start, so a view without any design never draws its background. The session always sets a design with the view, so it doesn't show | `DesignFrameTests`, "without any design" |
| Waveform Seekbar | `findBeat` in `TrackFeatureAnalyzer.cpp` | With hardly any onsets, rounding decides the beat's phase | Surround.flac in `features.txt` |
| Tidal | `AuthFlow::showCode`, `fail` | A device code that arrives after Cancel still opens the browser and can sign in; a failure after Cancel shows Error | "device code: cancelled before the code came", "... before a failure came" |
| Tidal | `AuthFlow::showCode`, `fail` | Two overlapping code sign-ins: the first one's timers are never stopped, and its timeout puts a signed-in user into Error. If the first gets no code, its failure is reported as the second's, whose own end is then not reported, and the error text stays after signing in | "device code: started twice", "... no code for the first" |
| Tidal | `AuthFlow::start`, `cancel` | A code sign-in started while signed in, then Cancel: the state is Cancelled although the session works | "device code: started while signed in" |
| Tidal | `AuthFlow::succeed` | Tokens that arrive just before Cancel still sign in | "device code: cancelled between the tokens and the main thread" |
| Tidal | `AuthFlow::loadStoredSession`, `poll` | The start's refresh succeeds while a device code waits: the approved sign-in is dropped, then the timeout puts a signed-in user into Error | "device code: the refresh at the start ends while the code waits" |
| Tidal | `AuthFlow::loadStoredSession` | Signing out during the refresh at the start: the state becomes signed in without a session, with a retry every 300 s | "sign out: during the refresh at the start" |
| Tidal | `AuthFlow::armRefresh` | Signing out during the timer's refresh, or just after its answer: a failing retry every 300 s until the program ends | "sign out: during the timer's refresh", "... between the refresh's answer and the main thread" |
| Tidal | `SessionStore::load` | With only the refresh token stored the start is signed out, although the log promised a refresh; a Keychain that can't be read looks like never signed in, and nothing is logged | "start: one token of the two", "start: the secrets can't be read" |
| Tidal | `TidalInputDecoder::tryReopen` | If the new stream can't be sought or fails to start, the old decoder is already replaced, so a further `run` would play from the beginning | reading |
| Tidal | `TidalInputDecoder::tryReopen` | A link is renewed only once per open, so a second expiry in a long track ends it | "a link that has run out: only once" |
| Tidal | `TidalInputDecoder::openStream` | An abort while waiting for the metadata is only logged; the file is still opened and the abort shows there | "aborted while the metadata is on its way" |
| Tidal | Pull, import | If foobar2000 delivers an import twice, a new playlist has each track twice | "pull: imports that arrive twice" |
| Tidal | `DownloadSession` | A new session shows the last track of the previous one until its first track starts | `download_scenarios.txt`, "batches after each other" |
| Tidal | `AccountPanel` | The 15 s update during Reconnect puts the old status back and enables the button while the refresh still runs | `account_scenarios.txt`, "reconnect" |
| Tidal | `LibrarySaver` | Quitting while ffmpeg runs leaves an empty album folder | `save_scenarios.txt`, "quit while ffmpeg runs" |
| Tidal | `BrowserModel::sectionPage` | If a further page of favourites fails, the status stays "Loading more..." and no error shows | reading |
| Tidal | `BrowserModel::type` | A search typed just before the panel closes is still sent | `browser_scenarios.txt`, "closed while it loads" |
| Tidal | `BrowserModel::changeFavorites` | "Added ... to favorites" shows before TIDAL answers; a refusal is only logged | text recorded, refusal not |
| Tidal | `BrowserModel::addAll`, `import` | "Adding 1 tracks from ...", "with 1 tracks" | `browser_scenarios.txt` |
| SimPlaylist | `SimPlaylistPreferences.mm`, `loadSettings` | Two presets with the same name share one item in the Preset pop-up, so picking an item after them selects another preset | `PreferencesPagesTests.mm`, "odd presets" |
| SimPlaylist | `ColumnsPage::changedElsewhere` | After a refused save, a change made elsewhere while a field is being edited is read, but the table stays disabled until the next change or until the page is opened again | `ColumnsPageTests`, `SimPlaylistColumnsPageTests.mm` |
| Intake | `AutoScanDriver::afterPresence` | If the start of a scan answers "lane taken" while `laneFree` still says free, the job starts again at once, over and over. Seen only with a stub that contradicted itself | reading |
| Intake | `fireInvalidateAll` in `IntakeDecoratorProvider` | A callback unregistered during a round, by an earlier callback or another thread, is still called in that round | reading |
| Intake | `IntakeTagWindow`, click | Clicking a candidate that is already picked draws the focus ring there, but keyboard focus returns to the old column without a redraw | `IntakeTagWindowTests` |
| Intake | `IntakeTagSession::startWrite`, playback prompt | Answered "Stop and write" after the window closed or while another write runs, playback stops although nothing is written | in part `IntakeTagSessionTests` |
| Intake | `AskingActions::answered` | The collection goes to the front of Recent even when the assign is then refused because the lane is busy | session "assign to another collection" |
| Intake | `LaneRuns::proposeAfterAssignOrEnd` | When the assign succeeded but its propose can't start, the status bar says "Assign failed: propose not started" | session "assign, then propose" |
| Intake | `ExecuteActions`, `recheckPlaceable` | An album that left the view while the Execute question was open is still handed to `execute`; only the CLI checks it again | session "execute is checked" |
| Intake | `AfterExecute::removeCopies` | If another run holds the lane when a run's swap ends, the chosen delete is refused for good ("local copy kept") instead of waiting | session "swap and delete after runs" |
| SimPlaylist | tag field in the list | An edit left in the same turn as the panel hides or closes isn't saved | `a_field_left_as_the_panel_hides_saves_nothing`, for hiding |
| SimPlaylist | the panel's autoresizing before core's controller | Shrunk to 24 pt and enlarged again, the list was 4 pt too tall. Gone with the new panel | not recorded |

# Corrected: what exit() destroys, and what was kept past the quit

Found by clang's `-Wexit-time-destructors` over all components and by reading. All of these are corrected on this branch. None was tried with a real quit of foobar2000.

| Component | Where | What happened | Recorded by |
|---|---|---|---|
| Waveform Seekbar | "Beat loop" DSP, `LoopDeck` | Its mutex was destroyed while the playback thread could still use it | `BeatLoopReferenceTests` |
| Waveform Seekbar | `PlaybackEvents`, `SeekbarHost` | A panel let go of during `exit()` would lock a destroyed mutex; its track, its listener in BPM Analyzer and a late new track were kept past the quit | `SeekbarControllerTests` |
| Intake | empty `LibraryIndex`, `MountAliases`, `IntakeSnapshot`, `VolumeTable`, the doctor's tool list | Destroyed while the loader could still read them | `IntakeAtExitTests`, the tool list by reading |
| Tidal | refusal codes of a token refresh | Destroyed while a request could still end | reading |
| Tidal | `g_installedLocks` | The playlist locks were kept until `exit()` | `TidalSyncTests` |
| Queue Manager | panel, compiled patterns, Stop After Queue | Tracks and patterns were kept, or set again, after the quit | `QueueQuitTests`, `PanelReloadTests` |
| SimPlaylist | `TitleFormatHelper`, `LocalSource` | Compiled patterns were kept past the quit | `PlaylistCallbacksTests`, `LocalSourceTests` |
| SimPlaylist | File Info | The selected, playing and shown tracks were kept past the quit | `FileInfoTracksTests` |
| SimPlaylist | `SearchHost` | Other components' services and the rows' tracks were kept past the quit | `SearchHostTests`, `SourceHostTests` |
| SimPlaylist | list of open panels, now `openPanels()` | A panel let go of during `exit()` would lock a destroyed mutex | `PlaylistCallbacksTests` |
| SimPlaylist | `RowDecorators`, `TrackLinks` | The decorated and the menu's tracks, and two compiled patterns, were kept past the quit | `RowDecoratorsTests`, the patterns by reading |
| Biography | `ArtistWatch` | The playing and selected tracks were kept past the quit | `PanelTests` |
| Album Art | `ArtPanels` | A panel let go of during `exit()` would lock a destroyed mutex | reading |

# Corrected: signed addresses in messages

| Component | Where | What happened | Recorded by |
|---|---|---|---|
| Cloud Streamer | `CloudInputDecoder`, SoundCloud and Mixcloud | A decoder's or yt-dlp's error that named the signed stream address went to foobar2000 and the console unchanged, and the console always got the address's first 80 characters. Tidal's clean-up now serves both (`core/fb2k/SignedAddresses.h`) | `signedAddressesAreNotTold` |

# Corrected: two effects of Effects DSP

Corrected on 2026-12-26 with the user's OK, for the Mac and Windows. Neither was listened to in foobar2000.

| Component | Where | What happened | Recorded by |
|---|---|---|---|
| Effects DSP | phaser | Each stage amplified instead of only shifting the phase, so at the default settings the output grew without limit and became NaN after about 50 frames | `PhaserProcessorTests` |
| Effects DSP | Pitch, Tempo and Rate Shift | When a track with more channels followed, SoundTouch read past its buffers and played what was there, at any level. The library is now emptied when the channels change; up to about a tenth of a second of the track before is dropped | `StretchProcessorTests` |
| Effects DSP | Pitch, Tempo and Rate Shift | After a refused rate that came with another channel count, the library kept the old count and read past the input | `StretchProcessorTests`, `StretchStopTests` |
