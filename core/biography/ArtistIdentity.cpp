#include "biography/ArtistIdentity.h"
#include "biography/Names.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
std::string artistKey(std::string_view name) { return "name:" + nameKey(name); }
std::string ArtistIdentity::key() const { return mbid && !mbid->empty() ? text::lower(*mbid) : artistKey(name); }

bool ArtistIdentity::isNearMiss() const {
    if (certainty != Certainty::Guess) return false;
    // Alone, and yet a guess.
    return namesakes.empty() || std::ranges::any_of(namesakes, [&](const Namesake& n) { return n.nearly && n.mbid == mbid; });
}

std::string ArtistQuery::lookupKey() const {
    const Credit first = artists.empty() ? Credit{} : artists.front();
    return first.name + "\n" + first.mbid.value_or("") + "\n" + album + "\n" + releaseId.value_or("");
}
JL_COMPONENT_END
