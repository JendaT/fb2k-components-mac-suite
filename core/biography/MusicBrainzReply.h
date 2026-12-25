#pragma once
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
bool isMusicBrainzId(std::string_view s);
std::optional<std::string> bestMusicBrainzId(const Json& reply, std::string_view requestedName);   // of a search: of the sure answers the one whose name fits best
std::optional<std::string> wikidataId(const Json& reply);          // of an artist with its links: "Q11647"
JL_COMPONENT_END
