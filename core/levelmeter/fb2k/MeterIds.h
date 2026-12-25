//
//  MeterIds.h
//  core/levelmeter
//
//  What foobar2000 and saved layouts know the component by, and what it says
//  about itself. Never change an id.
//

#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(levelmeter)

inline constexpr GUID kPreferencesPageId = {
    0x5FB7017F, 0xE98F, 0x469A,
    {0xA3, 0x93, 0x68, 0x5A, 0x0F, 0x1D, 0x92, 0x71}
};

inline constexpr GUID kElementId = {
    0xEBE8623F, 0x9D6E, 0x4E76,
    {0xBD, 0xEB, 0xE2, 0xFC, 0x01, 0x1F, 0xFC, 0x12}
};

JL_COMPONENT_END

// Of the element, the preferences page and the component. Macros, since the
// About text is put together from literals.
#define JL_LEVELMETER_NAME "Level Meter"
#define JL_LEVELMETER_FEATURES \
    "- Digital bars: RMS with peak above it, peak hold, clip lights\n" \
    "- True peak (4x oversampled) and sample peak modes\n" \
    "- dBFS or K-20 / K-14 / K-12 scales, linear or extended spacing\n" \
    "- Loudness (BS.1770 / EBU R128): momentary, short-term, integrated, range\n" \
    "- True peak max, PLR and loudness target marker\n" \
    "- Phase correlation and balance\n" \
    "- Analog needle faces with VU or PPM ballistics and a peak LED\n" \
    "- Vertical, horizontal or automatic layout; click to reset\n"
