#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(album_art)

// A tag, a location or an error text of foobar2000, as this component has always read them: nothing if it isn't UTF-8,
// but a lone A9 (the copyright sign of Latin-1) becomes U+FFFD, and one U+FEFF in front goes. Searches are made of it.
std::optional<std::string> hostText(std::string_view s);

JL_COMPONENT_END
