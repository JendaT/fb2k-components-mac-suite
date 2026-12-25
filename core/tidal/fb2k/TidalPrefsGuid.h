//
//  TidalPrefsGuid.h
//
//  TIDAL's preferences page: registered by the component's Main, opened by
//  the search source's Sign In button.
//

#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

// {A1B2C3D4-E5F6-7890-ABCD-EF1234567890}
inline constexpr GUID kTidalPrefsGuid =
    {0xa1b2c3d4, 0xe5f6, 0x7890, {0xab, 0xcd, 0xef, 0x12, 0x34, 0x56, 0x78, 0x90}};

JL_COMPONENT_END
