#include "biography/CacheKeys.h"
#include "common/Codec.h"
JL_COMPONENT_BEGIN(biography)
static std::string hash(std::string_view s) { return hexLower(sha256({reinterpret_cast<const std::uint8_t*>(s.data()), s.size()})); }

std::string imageFileName(std::string_view url, bool thumbnail) { return hash(url).append(thumbnail ? kThumbnailEnding : kFullEnding); }
JL_COMPONENT_END
