#pragma once
#include "biography/ArtistPage.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
// What isn't an address, or has another type than it should, is left out.
struct AudioDbArtist {
    std::vector<ArtistImage> images;
    std::vector<ArtistText> texts;                                 // one in each language
    std::optional<std::string> mbid;                               // whose they are, if it says so
};
AudioDbArtist audioDbArtist(const Json& artist);                   // one entry of "artists"
std::vector<ArtistImage> fanartTvImages(const Json& reply, const std::string& mbid);
struct DeezerArtist {
    std::string id;                                                // empty: nobody was found
    std::vector<ArtistImage> images;                               // none for the grey silhouette
};
const Json* deezerNamesake(const Json& results, std::string_view asked);   // the entry of "data" with this name, of several the one with the most fans, then the one that fits best
DeezerArtist deezerArtist(const Json& artist);                     // one entry of "data"
JL_COMPONENT_END
