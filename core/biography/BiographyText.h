#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// Without an artist nothing is playing or selected; with one, the artist has no biography.
std::string emptyMessage(std::string_view artist);
JL_COMPONENT_END
