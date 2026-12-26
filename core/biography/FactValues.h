#pragma once
#include "biography/ArtistPage.h"
#include "biography/ImageReplies.h"
#include "biography/MusicBrainzReply.h"
#include "biography/WikimediaReply.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
// What ArtistStore keeps of the sources' answers. Reading leaves out what is damaged.

struct LastFmFact {                                                // what is used of Last.fm's page. Its pictures aren't: its terms forbid it
    std::string name, text, pageUrl;                               // name: as Last.fm writes it
    std::vector<std::string> tags;
    std::vector<SimilarArtist> similar;
};
LastFmFact lastFmFact(const Biography& b);                         // the summary if there is no text
Json write(const LastFmFact& fact);
LastFmFact readLastFmFact(const Json& value);

Json write(const std::vector<ArtistImage>& images);
std::vector<ArtistImage> readImages(const Json& value, BiographySource source);
Json write(const AudioDbArtist& artist);
AudioDbArtist readAudioDbArtist(const Json& value);
Json write(const DeezerArtist& artist);
DeezerArtist readDeezerArtist(const Json& value);

Json write(const ArtistText& text);                                // without what the page adds to it
ArtistText readText(const Json& value, BiographySource source);
Json write(const ArtistLinks& links);
ArtistLinks readLinks(const Json& value);
Json write(const WikidataEntry& entry);
WikidataEntry readWikidataEntry(const Json& value);
JL_COMPONENT_END
