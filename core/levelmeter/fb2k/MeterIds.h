//
//  MeterIds.h
//  core/levelmeter
//
//  What foobar2000 and saved layouts know the component by. Never change one.
//

#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(levelmeter)

inline constexpr GUID kPreferencesPageId = {
    0x5FB7017F, 0xE98F, 0x469A,
    {0xA3, 0x93, 0x68, 0x5A, 0x0F, 0x1D, 0x92, 0x71}
};

JL_COMPONENT_END
