# Sources of artist texts and pictures

What the services that Artist Biography asks allow, and what they want in return. Read on 2026-12-25 unless it says otherwise; terms change, so check them before relying on this. The limits the code keeps are in `core/biography/ApiConstants.h`.

## Limits and conditions

| Service | Key | Its limit | What we do | Credit and conditions |
|---|---|---|---|---|
| [MusicBrainz](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting) | none | 1 request a second per address | 1 a second, no bursts | A user agent with name, version and contact |
| [Wikipedia](https://en.wikipedia.org/wiki/Wikipedia:Reusing_Wikipedia_content) | none | Wikimedia's, below | 2 a second for all of Wikimedia, 10 at once | CC BY-SA 4.0: link to the article, licence with link, and a word if the text was changed |
| [Wikimedia Commons](https://commons.wikimedia.org/wiki/Commons:Credit_line) | none | Wikimedia's | the same | Per file: author, licence, its link, the file's page |
| Wikidata | none | Wikimedia's | the same | CC0 |
| [Last.fm](https://www.last.fm/api/tos) | yes | 2 a second over 5 minutes, and 50,000 a month over all users of a key | 1 a second, 5 at once | See below |
| [TheAudioDB](https://www.theaudiodb.com/docs_terms_of_use.php) | yes, a free one exists | 30 a minute | 1 in 2 seconds, 5 at once | Named as the source, link where appropriate |
| [Fanart.tv](https://github.com/fanart-tv/fanart.tv-api) | yes | none found | 2 a second, 5 at once | The terms couldn't be read. We name it and link the artist's page |
| [Deezer](https://developers.deezer.com/termsofuse) | none | none stated there | 5 a second | Private, non-commercial use. No exact credit found. We name it and link the artist's page |

**Wikimedia** allows [200 requests a minute](https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits) with a user agent that has a contact, 10 without one, and 3 at a time. After a 429 without `Retry-After` it wants 5 seconds of quiet.

**Busy services**: 429, 503 and lost connections are tried three times, as `Retry-After` says or after 1.5 s and then twice as long each time, 15 s at most. Meanwhile nobody else asks that service. MusicBrainz often answers 503 under its own load, also to one request a second: 12 of 20 in one test. Pictures come over at most 3 downloads per host; the limit is counted in `ImageCache`, because over HTTP/2 one connection carries many requests.

## Last.fm

Its terms:

- ask for a paid Pro account for anything but scrobbling. The account behind the component's key has one.
- exclude all pictures. None are used, not even as a last resort.
- want "powered by AudioScrobbler and Last.fm", as a logo with a link to the artist's page, wherever its data shows: text, tags or similar artists. We don't have the logo's file; the words stand in for it.
- allow only temporary storage. We end it after 30 days.

## Credit rules

`core/biography/CreditText.cpp` writes all of them.

- Under the text: `Text: Wikipedia · CC BY-SA 4.0 · introduction`. If the tags or similar artists are from Last.fm and the text isn't, Last.fm is added.
- On each thumbnail: author and licence for Commons, else the service. In full in the tooltip and for VoiceOver.
- Full screen, under the picture: `Photo: Itokyl · CC BY-SA 4.0 · Wikimedia Commons`, with links.
- The credit is the last thing to go in a small panel: it doesn't.
- Commons: `Attribution` goes before `Artist`. Both are HTML. Without an author it says "Unknown author". A file without a licence's name isn't used; one without a licence's address is, unlinked.
- Only `http` and `https` links are opened.

## What to know about each

- **MusicBrainz** links an artist to Wikidata, Last.fm, Deezer, Bandcamp and others in one request (`inc=url-rels`). A link proves the page, not the picture: James Murray's leads to a Deezer entry with another man's cover. For a shared name Deezer isn't used at all.
- **Wikipedia** is never asked by title. "Asura" is a kind of being, "Sync24" redirects to an interface by Roland. The way is MusicBrainz, Wikidata, article, and the article's `wikibase_item` has to be the artist's.
- **Commons**: the item's own picture (P18) is often small or missing while its category has large ones. Up to 8 are taken, evenly out of the category: JPEG, 500 px or more on the short side. Logos and covers are told by the names of their categories; one without such a category gets through, and the user can hide it. Widths of 500 and 1920 px are served, 480 was refused.
- **Last.fm** has one page for all artists of a name. A text that starts like "There are 8 artists with this name" makes the name count as shared, whatever MusicBrainz says.
- **TheAudioDB** answers by MusicBrainz's ID (`artist-mb.php`). By name, its reply carries an ID that has to fit if ours is known.
- **Deezer** has no "no picture": it redirects to a silhouette whose address contains `d41d8cd98f00b204e9800998ecf8427e`, the MD5 of nothing.

## Not used

| Source | Why |
|---|---|
| Discogs pictures | nothing may be shown that is older than 6 hours, which rules out keeping them. We only link the page |
| Openverse | 10 searches a day without a key, by its source, and no hits for the artists tried |
| Bandcamp, AllMusic | no open interface was found |
| TIDAL | its credit rule couldn't be read, and through the suite's interface pictures are 320 px and carry no artist ID |
