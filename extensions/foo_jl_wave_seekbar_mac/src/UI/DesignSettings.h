//
//  DesignSettings.h
//  foo_wave_seekbar_mac
//
//  The stored choice of what draws the seekbar: a category, the design last
//  used in each, and each design's own params. Main thread.
//

#pragma once

#include "GpuEngine.h"
#include <string>
#include <vector>

namespace waveseek::gpu {

// Stored by index: append only. 0 is Classic, the seekbar's own drawing.
extern const char* const kCategories[];
extern const int kCategoryCount;

int storedCategory();
void storeCategory(int category);

// The designs of a category, by number; none for Classic
std::vector<const Design*> designsIn(int category);
// The design chosen in it (its first when none is stored); null for Classic
const Design* storedDesign(int category);
void storeDesign(int category, const Design& design);

// A design's params in its order, within their ranges
std::vector<float> storedParams(const Design& design);
void storeParam(const Design& design, size_t index, float value);
void resetParams(const Design& design);

// Whether the design's shader reads the colours set for the seekbar
bool readsWaveColour(const Design& design);
bool readsBackground(const Design& design);
// Whether it reads the spectrum or samples being played
bool readsLiveData(const Design& design);

// Normal quality, for all designs together; false (the default) is High
bool storedReducedQuality();
void storeReducedQuality(bool reduced);

}  // namespace waveseek::gpu
