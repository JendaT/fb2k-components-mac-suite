//
//  GpuRendererSources.h
//  foo_wave_seekbar_mac
//
//  The GPU designs' shaders as embedded text. GpuRendererSources.cpp is
//  generated from Resources/Renderers by Scripts/embed_renderers.py and is not
//  in git. The rest of the designs is core's DesignTable.
//

#pragma once

#include "common/Base.h"

#include <cstddef>

JL_COMPONENT_BEGIN(wave_seekbar)

struct ShaderSource {
    const char *slug;
    const char *shader;     // shader.metal, without common.metal
};

extern const char *const kCommonShaderSource;
extern const ShaderSource kShaderSources[];
extern const size_t kShaderSourceCount;

JL_COMPONENT_END
