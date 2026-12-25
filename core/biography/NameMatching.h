#pragma once
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
// Whether a service's artist is the one that was asked for: the same name without regard to case and a leading article, or
// one within the other if both are long enough.
bool nameMatches(std::string_view returned, std::string_view requested);
// The entry of exactly that name, or the first one if its name holds the one asked for. The names are under nameKey.
const Json* bestMatch(const Json& results, std::string_view requested, std::string_view nameKey);
JL_COMPONENT_END
