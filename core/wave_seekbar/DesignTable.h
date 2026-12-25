//
//  DesignTable.h
//  foo_wave_seekbar_mac
//
//  The GPU designs as data. DesignTable.cpp is written by embed_renderers.py in
//  the Mac component's Scripts, from its Resources/Renderers.
//

#pragma once

#include "common/Base.h"

#include <cstdint>
#include <span>

JL_COMPONENT_BEGIN(wave_seekbar)

// What a compute pass writes: bit k stands for the k-th of its "tex" or "buf".
// Other passes write only their target.
struct PassWrites {
    std::uint16_t textures = 0, buffers = 0;
};

struct DesignSource {
    int number;             // stored in the settings
    const char *slug;       // its folder's name without the number
    const char *json;       // approach.json
    // What its shader reads: the colours set for the seekbar, and tables that
    // are only made for those who want them
    bool readsWaveColour, readsBackground, readsLiveSpec, readsLiveWave, readsFineSpec;
    std::span<const PassWrites> writes = {};     // by pass, from the shader
};

std::span<const DesignSource> designSources();

JL_COMPONENT_END
