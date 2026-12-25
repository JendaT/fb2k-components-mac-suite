#pragma once
#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(spectrum)

// Preferences page, shared by its registration and "open preferences" actions.
inline constexpr GUID guid_preferences_page = {
    0x2F9A7C41, 0x8B3D, 0x4E62,
    {0xA1, 0x05, 0x9D, 0x77, 0x3C, 0x18, 0x6E, 0x2A}
};

JL_COMPONENT_END
