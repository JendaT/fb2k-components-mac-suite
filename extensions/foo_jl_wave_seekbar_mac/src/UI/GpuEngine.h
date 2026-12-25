//
//  GpuEngine.h
//  foo_wave_seekbar_mac
//
//  The GPU designs on Metal: their pipelines and the drawing of one frame into
//  a texture. No foobar2000 SDK. What a design consists of and what its shaders
//  are given is core's DesignProgram, DesignFrame and ShaderLayout; the contract
//  between approach.json, the shader and the engine is in docs/GPU-RENDERERS.md.
//
//  A design that cannot run gives an error text, never a crash.
//

#pragma once

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <functional>
#include <memory>
#include <string>

#include "wave_seekbar/DesignViewModel.h"

JL_COMPONENT_BEGIN(wave_seekbar)

constexpr MTLPixelFormat kScreenFormat = MTLPixelFormatRGBA16Float;   // linear light, 1 = white
constexpr int kMaxFramesInFlight = 3;          // of one Renderer

// The one Metal device all seekbars share, or nil with the reason when the Mac
// cannot run the designs.
id<MTLDevice> sharedDevice(std::string* reason = nullptr);

// Compile a design, or take it from the cache. Blocks (up to about a second):
// not on the main thread. nullptr with an error text on failure. The result is
// immutable, shared by all views and kept for the process.
CompiledDesignPtr compileProgram(const std::string& slug, std::string& error);

// The same on a background queue, one at a time; `done` runs on the main
// thread. When `wanted` says no before the compile starts, it is skipped and
// `done` is not called.
void compileProgramAsync(const std::string& slug, std::function<bool()> wanted,
                         std::function<void(CompiledDesignPtr, const std::string& error)> done);

// Draws one design for one view and holds its state between frames. Everything
// is cleared, in the frame's own command buffer, when the design, the track or
// the target's size changes. One thread at a time; not the main thread, as a
// new track is uploaded here.
class Renderer {
public:
    explicit Renderer(id<MTLDevice> device);
    ~Renderer();
    Renderer(const Renderer&) = delete;
    Renderer& operator=(const Renderer&) = delete;

    // Encode a frame. At most kMaxFramesInFlight frames may be unfinished.
    // On false nothing useful was encoded: drop the command buffer.
    bool encode(id<MTLCommandBuffer> commands, id<MTLTexture> target, const CompiledDesignPtr& program,
                const FeaturesPtr& features, const FrameInput& input,
                std::string& error);
    // Start from zero at the next frame.
    void reset();
    // For the checks: run the passes that settle on every frame. The picture must be the same.
    void ignoreSettles(bool ignore);

private:
    struct Impl;
    std::unique_ptr<Impl> _impl;
};

JL_COMPONENT_END
