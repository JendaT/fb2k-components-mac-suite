#pragma once
#include "biography/ArtistPage.h"
#include "biography/BiographyRules.h"
JL_COMPONENT_BEGIN(biography)
struct TextRules {
    Rules::TextFirst first = Rules::TextFirst::Wikipedia;
    std::vector<std::string> languages = {"en"};                   // the user's, the best first
    bool certain = false;                                          // whether it is known who the artist is
};
// The best first: the preferred source, then Wikipedia, Last.fm and TheAudioDB. After these a text of Wikipedia that is short or
// maybe about somebody else, then Wikipedia's and TheAudioDB's in English for one who hasn't chosen it, then one that mixes
// several artists.
std::vector<ArtistText> ordered(std::vector<ArtistText> texts, const TextRules& rules);
bool isLong(std::string_view introduction);                        // 300 UTF-16 units or more

// Of the languages there are, the user's in his order; English if there is none of them, else nothing.
std::vector<std::string> readable(const std::vector<std::string>& there, const std::vector<std::string>& languages);
// Wikipedia's names for the system's languages: "cs-CZ" and "zh-Hant-TW" are "cs" and "zh", each once. "en" if there are none.
std::vector<std::string> wikipediaLanguages(std::span<const std::string> system);
JL_COMPONENT_END
