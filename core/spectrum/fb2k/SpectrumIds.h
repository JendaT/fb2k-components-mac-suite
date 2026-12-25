#pragma once
#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(spectrum)

// Preferences page, shared by its registration and "open preferences" actions.
inline constexpr GUID guid_preferences_page = {
    0x2F9A7C41, 0x8B3D, 0x4E62,
    {0xA1, 0x05, 0x9D, 0x77, 0x3C, 0x18, 0x6E, 0x2A}
};

// The layout element. Saved layouts have it.
inline constexpr GUID guid_layout_element = {
    0x6E1B4A83, 0x2C9F, 0x4D51,
    {0xB7, 0x3A, 0x0F, 0x82, 0x64, 0x11, 0x9C, 0xE0}
};

JL_COMPONENT_END

// Of the element, the preferences page and the component. Macros, since the
// About text is put together from literals.
#define JL_SPECTRUM_NAME "Spectrum Analyzer"
#define JL_SPECTRUM_FEATURES \
    "- Windowed FFT (Hann or Blackman-Harris), bars or curve\n" \
    "- Mid + side, horizontal or vertical layout\n" \
    "- Solid, gradient and spectrum bar styles; four curve styles\n" \
    "- Curve detail from full resolution to 1/3 octave\n" \
    "- Logarithmic, compact-bass logarithmic or linear scale\n" \
    "- Auto or fixed bar count, FFT size, dB top and range, slope\n" \
    "- Attack/decay or RMS smoothing; peak line and shadow\n" \
    "- dB scale, frequency axis and legend\n" \
    "- Hover readout: frequency, note and level\n" \
    "- Presets: Classic bars, RTA 1/3 octave, Fine detail, Mid + side\n" \
    "- Full-screen view via double-click or context menu\n" \
    "- Phosphor and other color themes in Display P3, light/dark colors, glass background"
