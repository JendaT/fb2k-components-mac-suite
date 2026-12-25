//
//  GpuRendererSources.h
//  foo_wave_seekbar_mac
//
//  The GPU designs as embedded text. GpuRendererSources.cpp is generated from
//  Resources/Renderers by Scripts/embed_renderers.py and is not in git.
//

#pragma once

#include <cstddef>

namespace waveseek::gpu {

struct RendererSource {
    int number;
    const char* slug;      // folder name without the number
    const char* json;      // approach.json
    const char* shader;    // shader.metal, without common.metal
};

extern const char* const kCommonShaderSource;
extern const RendererSource kRendererSources[];
extern const size_t kRendererSourceCount;

}  // namespace waveseek::gpu
