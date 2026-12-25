#include "effects_dsp/TagNumber.h"
#include <cstdlib>

JL_COMPONENT_BEGIN(effects_dsp)

std::optional<float> tagNumber(const char* text) {
    char* end = nullptr;
    const float number = std::strtof(text, &end);
    if (end == text) return std::nullopt;
    return number;
}

JL_COMPONENT_END
