#pragma once
#include "biography/ArtistPage.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
bool isMusicBrainzId(std::string_view s);
// Of a search for artists: those with this name, else those with it among their aliases, else those whose name fits without
// its article. As sorted by the service.
std::vector<Namesake> namesakesIn(const Json& reply, std::string_view name);
// The artists of a release. One that is credited under another name is there twice, first as credited.
std::vector<Namesake> artistsOfRelease(const Json& release);
// Of a search for releases: the artists of those with exactly this title, else of all.
std::vector<Namesake> artistsOfReleases(const Json& reply, std::string_view title);

struct ArtistLinks {                                               // what MusicBrainz knows of an artist elsewhere
    std::string wikidata = {};                                     // "Q11647"
    std::vector<std::string> deezer = {};                          // IDs
    std::string lastFm = {};                                       // the name of the artist's page
    std::vector<std::string> names = {};                           // the artist's own and all others
    std::vector<ArtistLink> pages = {};
    bool operator==(const ArtistLinks&) const = default;
};
ArtistLinks artistLinks(const Json& reply);                        // of an artist with its links and aliases
JL_COMPONENT_END
