#pragma once
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
bool isMusicBrainzId(std::string_view s);                          // a line break after it is let through
std::optional<std::string> bestMusicBrainzId(const Json& reply, std::string_view requestedName);   // of a search: a sure match of that name
std::optional<std::string> wikidataId(const Json& reply);          // of an artist with its links: "Q11647"
JL_COMPONENT_END
