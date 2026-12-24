#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// Without an artist nothing is playing or selected; with one, the artist has no biography.
std::string emptyMessage(std::string_view artist);
std::string loadingMessage(std::string_view artist);
inline constexpr std::string_view kNoBiographyTitle = "No biography available";   // of the error panel, unless it has another
JL_COMPONENT_END
