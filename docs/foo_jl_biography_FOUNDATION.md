# Artist Biography: how it works

The component shows a text, pictures, tags and similar artists for the artist of the playing or the selected track. This page describes the code as it is. The design of 2025, of which little is left, is in this file's history. What the services allow and ask for is in [artist-sources.md](artist-sources.md).

Logic is in `core/biography` (C++, without platform headers, also built for Windows), its foobar2000 part in `core/biography/fb2k`, and the Mac's views and system services in `extensions/foo_jl_biography_mac/src`.

## From the track to the page

```
foobar2000's callbacks -> ArtistWatch -> BiographyPanel -> ArtistPages -> ArtistFinder   who is it?
                          which track    one per panel     one for all    ArtistSources  the services
                          counts                                          ArtistStore    biography.db
                                                                          ArtistChoices  the user's corrections
BiographyPanel -> PanelView, which is BiographyController with its views on the Mac
```

- **`ArtistWatch`** knows the playing track, a stream's title and the selection, and which of them counts: whichever changed last, unless the preferences or the panel's `follow=` say otherwise. foobar2000 reports the same selection again after a new track or an edit of the playlist; that is no change.
- **`ShownTrack`** reads the names and MusicBrainz's IDs from the tags. An ID counts only if there are as many IDs as names.
- **`BiographyPanel`** waits 0.3 s for the next track, shows a spinner only after another 0.2 s, and keeps the way back from similar artists. A hidden panel only notes the track; its lookup ends when it is hidden and starts when it is shown. A page that was complete stays meanwhile.
- **`ArtistPages`** puts the page together and tells it whole each time it changes. Panels with the same artist share one lookup, which ends with the last of them. What is kept shows at once and is renewed behind it.

## Who the artist is

The first of these that has an answer counts:

1. The user's choice for the name, on this album or everywhere, or else the artist's ID in the tags
2. What was found before for the name and the album
3. The release's ID in the tags
4. MusicBrainz's artists of that name. If there are several, the album decides, else the best one is a guess, and the panel says so
5. If there are none, the same for the first part of a credit such as "A feat. B"

`ArtistIdentity` carries how sure this is. Names are compared by `nameKey`: without case, accents, punctuation and spaces, and never by "contains". "The Field" for "Field" is a near miss, and is marked as matched by name only.

Sources that know only names are asked at once, but wait up to three seconds for MusicBrainz. What they may show then:

| The name is | Last.fm's text | Pictures by name |
|---|---|---|
| one artist's | yes | yes |
| shared by several | last resort, with a note | never |
| not known, since MusicBrainz doesn't answer | marked "Matched by name only" | the same, and only while there is none by ID |

## What is kept

| Where | What |
|---|---|
| `~/Library/Application Support/foobar2000-v2/biography_cache/biography.db` | `facts`: what each source said of an artist, "has nothing" included. `identities`: who a name on an album is. `artists`: version 1.1.0's table, only read |
| `~/Library/Caches/foo_jl_biography/images` | Pictures, up to the limit in the preferences; the least recently used go first |
| foobar2000's configuration, `foo_jl_biography.*` | The settings (`BiographySettings.h`), and under `choices` the corrections as JSON |

- Failures are never kept. What failed is asked again after 1, 2, 4 and 8 minutes and then every 10 while the page is shown, and at once when the network returns.
- Last.fm's data ends after 30 days, also in the old table.
- `choices` that can't be read, or that a newer version wrote, are neither used nor overwritten.
- The keys, the numbers of the choices, of `BiographySource` and of `FactKind` are stored. They never change.

## The panel

`PanelLayout`, `GalleryStrip`, `StatusLayout` and `Lightbox` work out where everything goes; y points up. In a low panel the text keeps 60 pt: first the tags go, then the strip, never the credit.

The strip as a whole has the keyboard, not its tiles, so that the focus survives when tiles come and go and Tab passes them in one step. For VoiceOver each tile is a button.

The views use manual layout and have no intrinsic size, because Auto Layout inside foobar2000's splitters pushes the neighbours around.

## Tests

`./Scripts/run_tests.sh` runs all of them, `build.sh` does so before it builds.

- `core/biography/tests`: everything without a view, on both platforms. `FakePages.h` has the services, a clock and a network to switch off. Recorded replies are in `fixtures/`.
- `Tests/ViewLayoutTests.mm`: the real views, off screen. `layouts.txt` has what they did on record, and core's `LayoutTests` reads the same file.
- `Tests/PanelTests.mm`: the whole panel with a foobar2000 made for the test (`FakeSdk`) and a server in the process.
- Replies are recorded with public or invented names, and without keys.
