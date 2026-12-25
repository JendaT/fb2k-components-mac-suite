#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"

// Saved layouts refer to the element's GUID. Neither ever changes.
JL_COMPONENT_BEGIN(spectrogram)

inline constexpr GUID kElementGuid = {
    0x3D7F92B6, 0x1E48, 0x4C0A,
    {0xA6, 0x5C, 0x2B, 0x91, 0xE4, 0x07, 0xD3, 0x58}
};
inline constexpr GUID kPreferencesPageGuid = {
    0x8C4E1D27, 0x5A60, 0x4B9E,
    {0x93, 0x1F, 0x4A, 0xD2, 0x70, 0xB5, 0x3E, 0x61}
};

JL_COMPONENT_END
