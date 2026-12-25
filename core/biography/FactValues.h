#pragma once
#include "biography/ArtistImage.h"
#include "biography/Biography.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
// What ArtistStore keeps of the sources' answers. Reading leaves out what is damaged.

struct LastFmFact {                                                // what is used of Last.fm's page. Its pictures aren't: its terms forbid it
    std::string name, text;                                        // name: as Last.fm writes it
    std::vector<std::string> tags;
    std::vector<SimilarArtist> similar;
};
LastFmFact lastFmFact(const Biography& b);                         // the summary if there is no text
Json write(const LastFmFact& fact);
LastFmFact readLastFmFact(const Json& value);

struct ImagesFact {
    std::vector<ArtistImage> images;
    std::optional<std::string> mbid;                               // whose they are, if the source said so
};
Json write(const ImagesFact& fact);
ImagesFact readImagesFact(const Json& value, BiographySource source);

struct TextFact { std::string text; Credit credit; };
Json write(const TextFact& fact);
TextFact readTextFact(const Json& value);
JL_COMPONENT_END
