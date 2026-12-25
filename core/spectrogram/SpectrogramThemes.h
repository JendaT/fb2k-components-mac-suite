//
//  SpectrogramThemes.h
//
//  Applying a colormap preset to the stored colors: the custom ramp's four
//  colors start from the preset, and a theme ramp also brings its Spectrum
//  Analyzer panel colors.
//

#pragma once

#include "spectrogram/SpectrogramSettings.h"

JL_COMPONENT_BEGIN(spectrogram)
namespace config {

// Map `index`'s color at custom stop `i`, as the Display P3 the custom ramp
// is stored in. The general-purpose maps are sRGB and converted to keep their
// look.
uint32_t customColorSeed(int index, int i);

// Custom ramp color `i` (0..kCustomColorCount-1) as stored, seeded from the
// default colormap until the user edits it.
uint32_t customColor(SettingsStore& store, int i);

// Write a preset's colors into the settings. No-op for the custom map. Theme
// ramp and panel numbers are already Display P3, like the Spectrum Analyzer's.
void applyColormap(SettingsStore& store, int index);

// The lookup table of a stored map number, the custom ramp's included.
void buildLut(SettingsStore& store, int colormap, uint32_t* lut);

} // namespace config
JL_COMPONENT_END
