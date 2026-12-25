#pragma once
#include "common/Base.h"

JL_COMPONENT_BEGIN(effects_dsp)

// The number at the start of a tag's text, as strtof reads it: hexadecimal, "inf" and "nan" count, and text after it is
// ignored. Nothing if there is none.
std::optional<float> tagNumber(const char* text);

JL_COMPONENT_END
