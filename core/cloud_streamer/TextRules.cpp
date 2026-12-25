#include "cloud_streamer/TextRules.h"
JL_COMPONENT_BEGIN(cloud_streamer)

std::optional<std::string> textOf(std::string_view text) { return text::decodeLikeNSString(untilNul(text)); }

JL_COMPONENT_END
