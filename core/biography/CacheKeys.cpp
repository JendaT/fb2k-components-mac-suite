#include "biography/CacheKeys.h"
#include "common/Codec.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
static std::string hash(std::string_view s) { return hexLower(sha256({reinterpret_cast<const std::uint8_t*>(s.data()), s.size()})); }

std::string imageFileName(std::string_view url, bool thumbnail) { return hash(url) + (thumbnail ? "_thumb" : "_full"); }
std::string galleryFileName(std::string_view artistName) { return hash(text::trim(text::lower(artistName))) + "_gallery"; }
JL_COMPONENT_END
