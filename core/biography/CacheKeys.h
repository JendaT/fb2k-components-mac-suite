#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// The names of the files that are kept: they mustn't change. The url as NSURL's absoluteString.
inline constexpr std::string_view kFullEnding = "_full", kThumbnailEnding = "_thumb2";
inline constexpr std::string_view kOldThumbnailEnding = "_thumb";     // 200 pixels, of version 1.1.0: not read any more
std::string imageFileName(std::string_view url, bool thumbnail);
JL_COMPONENT_END
