//
//  DesignTable.h
//  foo_wave_seekbar_mac
//
//  The GPU designs as data. DesignTable.cpp is written by embed_renderers.py in
//  the Mac component's Scripts, from its Resources/Renderers.
//

#pragma once

#include "common/Base.h"

#include <span>

JL_COMPONENT_BEGIN(wave_seekbar)

struct DesignSource {
    int number;             // stored in the settings
    const char *slug;       // its folder's name without the number
    const char *json;       // approach.json
    // What its shader reads: the colours set for the seekbar, and tables that
    // are only made for those who want them
    bool readsWaveColour, readsBackground, readsLiveSpec, readsLiveWave, readsFineSpec;
};

std::span<const DesignSource> designSources();

JL_COMPONENT_END
