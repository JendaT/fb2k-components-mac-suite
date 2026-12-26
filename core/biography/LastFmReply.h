#pragma once
#include "biography/Biography.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
// Without markup, entities and the "Read more on Last.fm" at the end. At most 50,000 UTF-16 units of the text are looked at.
std::string cleanBiographyText(std::string_view text);
// Whether a text says of itself that it is about several: "There are 8 artists with the name ...", at the start or soon after it.
bool mixesArtists(std::string_view text);
// The "artist" of an artist.getinfo reply. Nothing if a field that is read has another type than it should. Without a name
// in the reply the biography has the one that was asked for. Its pictures aren't read: the terms forbid to show them.
std::optional<Biography> readLastFmArtist(const Json& artist, std::string_view askedFor, WallTime now);
JL_COMPONENT_END
