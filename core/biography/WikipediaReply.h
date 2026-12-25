#pragma once
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
std::optional<std::string> englishTitle(const Json& reply);        // of Wikidata: the title of the English article
std::optional<std::string> articleSummary(const Json& reply);      // of the article's summary; nothing for a disambiguation page or an empty text
JL_COMPONENT_END
