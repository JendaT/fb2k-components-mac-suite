#pragma once
#include "biography/ArtistIdentity.h"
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
std::optional<std::string> wikidataId(const Json& reply);          // of an artist with its links: "Q11647"
JL_COMPONENT_END
