# Defects found during the extraction

Each one is moved as it is, with a test that records it where the last column names one. Fixing is the user's decision, in commits of its own. The maps in `map/` list more that nobody has met again yet.

**First to decide:** the four marked with a star. They lose data, end the player, or are probably audible.

## Loses data, crashes or hangs

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| * Scrobble | `ScrobblePolicy.h`, called by `ScrobbleService` `handleScrobbleError` | An error that isn't Last.fm's own, such as no connection or a reply that isn't JSON, gives Drop: scrobbles made offline are marked as sent and lost | `core/scrobble/tests/ScrobblePolicyTests.cpp` (the rule) |
| * Effects DSP | stretch effects, SoundTouch's asserts | They end the player: exactly 16 channels; rate below -100 %; stereo tempo shift in chunks of 1 or 31 frames (arm64) | `StretchStopTests` |
| * Effects DSP | phaser | Each stage amplifies: at the default settings the output grows without limit and becomes NaN after about 50 frames | reference output |
| Effects DSP | stretch effects | The first chunk throws above 192 kHz or at 17 or more channels, even at amount 0 | recorded |
| Effects DSP | stretch effects | After a refused rate that comes with another channel count, the library keeps the old count and reads past the input | recorded in part |
| Effects DSP | SoundTouch `FIFOSampleBuffer::setChannels` | Keeps the read position: a switch to more channels can read past the buffer | recorded |
| Effects DSP | rate of exactly -100 % | Loops or writes out of bounds, by the map. Not run | - |
| Tidal | `parseURL` | Never returns for a web link with a malformed escape (`https://tidal.com/browse/track/%FF`) | recorded |
| Tidal | response parsing | A null, array or object as a count raises an exception; a count above 2^63 becomes negative | recorded |
| Tidal | `FlacFromFmp4` | A 64-bit box length isn't checked for overflow, so parsing can jump backwards | recorded |
| Cloud Streamer | `MixcloudParser`, `YtDlpParser` formats, `MetadataCache` | `"data": null`, a `format_id` that isn't text, wrong types in the cache file, or a tag that isn't UTF-8 raise an exception | `Tests/` of the component |
| Biography | `LastFmParsing.mm` | `null` or a wrong type in several fields raises an exception | `requests.json` |
| Waveform Seekbar | `requestWaveform` | Calls listeners with `m_pendingMutex` held in its second cache check | reading only |

## Wrong sound, picture or behaviour

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Effects DSP | `BiquadFilter`, first-order lowpass and highpass | `a1` has the wrong sign on `cos(w0)`. At 1 kHz and 44.1 kHz the lowpass passes 0 Hz at 0.125 instead of 1, the highpass the top of the band at 1.99 instead of 1 | `core/effects_dsp/tests/BiquadFilterTests.cpp` |
| Effects DSP | echo | Flush clears half of the buffer, so delays up to 2.5 s repeat old audio after a seek | recorded |
| Effects DSP | IIR, WahWah | Unstable above half the sample rate | recorded |
| Effects DSP | tag overrides `pitch_amt`, `tempo_amt`, `pbrate_amt` | Never apply: nothing calls `on_new_track` | reading only |
| Effects DSP | stretch effects | The tail of a stream isn't played at the end | the map |
| Playback Controls | `VolumeModel::toggleMute` | The button knows only the volume of its own last mute. If the player was silenced another way, unmuting sends 0 dB (full volume) or an old value | `VolumeModelTests.cpp` |
| Playback Controls | `ButtonOrder::move` | A drop in the compact view saves the order without Stop and track info; both are then missing in the full view | `ButtonOrderTests.cpp` |
| Playback Controls | `ClassicLayout` | Edit mode mixes view and row coordinates: drop line and presses are 8 points off | `ClassicLayoutTests.cpp` |
| Queue Manager | `StopAfterQueuePolicy::onQueueAdvancedToEmpty` | Doesn't know whether Stop After Current was already set, so a later refill or skip can clear a flag the user had set | in part; needs a look in the app |
| Level Meter | `MeterRenderer.mm`, Theme face with glass | The face turns opaque black in light appearance too | `preview.sh --check` |
| Level Meter | `MeterRenderer.mm`, LED segments with glass | The gaps between segments are opaque black instead of clear | `preview.sh --check` |
| Vectorscope | `updateColorMode` | A stored `color_mode` above 2 draws the dark colours, but the panel's appearance stays the system's | `ScopeReferenceTests.mm` |
| Vectorscope | preferences | An unknown `correlation_position` draws the meter at the bottom, while the page shows Auto | drawing only |
| Spectrogram | `SpectrogramEngine.cpp` | One NaN sample makes all levels NaN in each column that hears it | `SpectrogramEngineTests.cpp` |
| Spectrogram | `SpectrogramColormaps.h` | A stored map number of 23 or more draws Inferno but reads its sRGB numbers as Display P3 | `SpectrogramColormapsTests.cpp` |
| Spectrogram | `SpectrogramEngine.cpp`, `configure` | A lowest frequency below 5 Hz is raised to 5 in the picture but not on the axis | `SpectrogramEngineTests.cpp` |
| Biography | `panelLayout` | If the panel is lower than its bar and pictures together, the text covers both | `LayoutTests.cpp` |
| Biography | `ArtistGalleryView.mm` | Thumbnails out of view never load, and a late one lands in the next artist's strip | `ViewLayoutTests.mm` |
| Biography | `LightboxWindowController.mm` | The window can't become key, so arrow keys and Escape shouldn't reach it | `ViewLayoutTests.mm` |
| Biography | `AudioDbClient`, `WikipediaBioClient` | `&` in an artist's name and `/` in a title aren't escaped | `requests.json` |
| Biography | `LastFmParsing.mm` | Text that holds only markup becomes an empty biography, so the summary isn't shown | `requests.json` |
| Cloud Streamer | `buildTracklistQuery` | `"` and `\` in user or slug aren't escaped | `MixcloudParserTests.mm` |
| Cloud Streamer | `isValidYtDlpBinary` | The allowed folders are a text prefix: `/opt/homebrew/bin/../../../usr/bin/true` passes | `YtDlpWrapperTests.mm` |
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

# Second round

## Loses data or hangs

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Plorg | `foo_plorg.yaml` | A tree file that is unreadable, not UTF-8 or without nodes is overwritten with a default tree, without a backup | `unusableFileIsReplaced`, `fileThatIsNotUtf8` |
| Plorg | tree | Moving a node into a playlist drops it from the tree | `movingIntoAPlaylistLosesTheNode` |
| Plorg | tree file | A line break in a name cuts the name off when the file is read back | `TreeTextTests` |
| Scrobble | `ScrobbleCache.mm` `loadFromDisk` | A queue file that can't be decoded is deleted without a backup, and the unsent plays with it | `damaged_file` |
| Scrobble | `ScrobbleCache.mm` `saveToDiskNow` | A batch being sent when the app quits is lost if it doesn't arrive. Saving it could send it twice | `batch_in_flight_is_not_saved` |
| Waveform Seekbar | playback listener list | Stays locked while the seekbars are told; a controller that dies inside its own event would deadlock | reading; `PlaybackCallbackTests` in part |
| Intake | `findOutputWriter` | Asks the system with no time limit: one process stuck in the kernel blocks it, and the scan for leftover runs with it | - |

## Everything else

| Component | Where | What happens | Recorded by |
|---|---|---|---|
| Album Art | `embeddedAs` | Booklet and Other are embedded as the front cover and overwrite it | `EmbedRulesTests` |
| Album Art | reading tags | A field with unreadable text hides the next name of the same field (`ALBUM ARTIST` before `ALBUMARTIST`) | `TrackInfoTests` |
| Album Art | `RemoteArtwork` equality | A result with neither a hash nor a full link isn't equal to itself | `RemoteArtworkTests` |
| Album Art | online sources, shared by all panels (map defect 4) | Cancelling a search in one panel stops the other's request; that search then runs into the 45 s limit. If the first panel searches again at once, the other's source counts as failed ("cancelled" in the log) and its pictures are missing | `ArtworkSearchTests`, `twoPanelsShareTheSources` |
| Album Art | iTunes, Deezer and MusicBrainz addresses | `+` in a name isn't encoded; by the map, servers read it as a space | `sources.json`, queries |
| Album Art | `MusicBrainz` | If the clock is set back before a lookup, it waits until the clock has caught up plus up to 1 s, at most 30 s. If it is set back during the wait, the 30 s limit moves too, and the wait grows by as much | `MusicBrainzTests`, `clockSetBack`, `clockSetBackALittle`, `clockSetBackDuringTheWait` |
| Album Art | `MusicBrainz` | A new lookup revives a cancelled one that is still waiting; it goes out and uses a turn | `MusicBrainzTests`, `cancelAndNewLookup` |
| Album Art | Deezer query | A `"` followed by a combining mark stays and ends the quoted value early | `sources.json`, queries |
| Biography | `BiographyFetcher.mm` | A lookup cancelled at MusicBrainz or Wikipedia is stored as finished; ID or text stay missing for 7 days | `RecordedBehaviourTests.mm` |
| Biography | `isMusicBrainzId` | Accepts a line break at the end | `ParserTests.cpp` |
| Biography | `deezerImage` | An empty `picture_xl` hides the smaller pictures | `ParserTests.cpp` |
| Biography | `BiographyStore.cpp` | Once the database is over 100 MB, 500 rows are deleted at once | `BiographyStoreTests.cpp` |
| Biography | `BiographyLookup.cpp` | If a service fails or the lookup is cancelled after Last.fm has answered, the incomplete biography is kept as fresh for a week | `BiographyLookupTests.cpp`, `LookupTests.mm` |
| Biography | `BiographyLookup.cpp` | Every Last.fm error, an unknown artist included, is shown as a network fault | `BiographyLookupTests.cpp` |
| Biography | `GalleryLookup.cpp` | If all sources fail and only Last.fm's picture steps in, that gallery is kept for a day | `GalleryLookupTests.cpp` |
| Effects DSP | IIR Filter popup | A stored filter type outside 0 to 11 shows as empty and is sent as -1 as soon as any other row changes. Both values pass audio through | `EffectSettingsTests` |
| Effects DSP | Phaser popup | 2.5 stages shows "2" but sends 3 | `EffectSettingsTests` |
| Effects DSP | all popups | Pressing Return in an unedited field replaces the exact value with the rounded text | `settings.txt` |
| Effects DSP | tag numbers | "inf", "nan", hexadecimal and any size are accepted. No effect today, because the tags never apply | `TagNumberTests` |
| Level Meter | `MeterSession::tick` | If the panel was at rest and sound comes and goes while its window is covered, the old maxima and loudness stay on screen after uncovering, until something else redraws them | `MeterSessionTests.cpp` |
| Level Meter | preferences page | A stored style other than 0 or 1 can show the other style's page than the meter draws (-1: Analog page, digital meter) | `MeterPreferencesTests.cpp` |
| Level Meter | preferences page | Numbers are cut to 32 bits and shown unclamped, e.g. "RMS window -2147483648 ms" | `preferences.txt` |
| Playback Controls | `PlayerUpdates` | Only the panel shown last follows the player; when it goes, no other panel takes over until one is shown again | `PlayerUpdatesTests.cpp` |
| Playback Controls | stacked view narrower than 238 points | Which edge was cut off depended on earlier sizes. Settled by step 4: the right edge always stays | `StackedLayoutTests.cpp` |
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
| Scrobble | `LastFmClient.mm` `executeUnsignedGETRequest` | `NSURLQueryItem` leaves `+` unescaped (tried): artist `A+B` goes out as `artist=A+B`, which form decoding reads as `A B`. How Last.fm reads it is unknown | no test; still Mac code, record it in step 6 |
| Scrobble | `Submitter` start | With a saved queue, a second batch goes out beside the first | - |
| Scrobble | `Submitter` replies | A reply after stop or sign-out sets Idle and may send again | - |
| Scrobble | `Submitter` retry | Signing out and in during a retry wait leaves the old timer running; it cuts the next wait short and can send after shutdown | - |
| Scrobble | `AuthFlow` | With two overlapping sign-ins, the first one's timeout puts a signed-in user into Error after 600 s | - |
| Scrobble | `AuthFlow` | Starting a sign-in while signed in signs the user out until restart, although the session is still stored | - |
| Scrobble | `AuthFlow` | A token reply after cancel still opens the browser | - |
| Scrobble | `ArtistImages` | Quotes in `url('...')` stay in the address; a blank `og:image` stops the search | - |
| Spectrogram | `SpectrogramSettingsPage.cpp`, `setFrequencyRange` | An emptied lowest-frequency field stores 0, below the field's minimum of 10. The engine raises it to 5, but on the logarithmic scale every axis position becomes NaN: grid lines, labels and readout | `SpectrogramSettingsPageTests.cpp`, `SpectrogramEngineTests.cpp`, `preferences.txt` |
| Shell | `core/shell/HostElements.cpp` | A registered element that throws while names are compared ends the search. Elements after it count as not installed, and hosting one of them reports "the element threw". | - |
| Shell | `JLShellFold.mm`, `animateFold` then `animateUnfold:` | Opened again while its 0.2 s fold still runs, the pane counts as open but stays hidden until toggled twice more. Drawers and per-page folds use the same code (not tried) | `FoldStateTests.cpp` (state and calls only); the view by a probe |
| SimPlaylist | `GroupCacheCodec` (existing) | A group header that still starts with a byte order mark is written to the cache file with it but read back without it, because `NSJSONSerialization` drops it. The cached layout then differs from a fresh detection. Recorded in `GroupCacheCodecTests` | - |
| SimPlaylist | `ScrollAnchorCodec`, `parseJson` in core/common (new, small) | An anchor row whose offset is below double range (`-1E400`) is refused; Foundation read it as minus infinity | - |
| SimPlaylist | `ScrollAnchorCodec` (new, small) | Anchor rows in UTF-32 are no longer accepted | - |
| Spectrum | - | Emptying Lowest frequency and pressing Return stores `min_hz=0`: the field shows 0, the panel draws from 10 Hz. Emptying Highest frequency stores lowest + 100 Hz. | `SettingsPageTests`: `anEmptiedFrequencyIsZero`, `changesAsRecorded` |
| Tidal | `ManifestParser` | The sum of SegmentTimeline durations overflows and wraps (`d=INT64_MAX r=1` gives -2) | recorded |
| Tidal | `ManifestParser` | The signed BaseURL is written to the debug log | kept, no test |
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
