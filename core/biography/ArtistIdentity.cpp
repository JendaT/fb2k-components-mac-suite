#include "biography/ArtistIdentity.h"
#include "biography/Names.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
std::string artistKey(std::string_view name) { return "name:" + nameKey(name); }
std::string ArtistIdentity::key() const { return mbid && !mbid->empty() ? text::lower(*mbid) : artistKey(name); }
JL_COMPONENT_END
