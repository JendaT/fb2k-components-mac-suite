//
//  GpuEngine.h
//  foo_wave_seekbar_mac
//
//  The GPU designs: their list, their compiled form and the drawing of one
//  frame into a texture. No foobar2000 SDK. The contract between a design's
//  approach.json, its shader and this engine is in docs/GPU-RENDERERS.md.
//
//  A design that cannot run gives an error text, never a crash: names and
//  sizes in approach.json are checked when it is compiled.
//

#pragma once

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <array>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "../Core/TrackFeatures.h"

namespace waveseek::gpu {

constexpr size_t kMaxParams = 8;
constexpr size_t kLiveBands = 512;       // log bands 30 Hz to 16 kHz, 0..1
constexpr size_t kLiveSamples = 2048;    // stereo, centred on now
constexpr MTLPixelFormat kScreenFormat = MTLPixelFormatRGBA16Float;   // linear light, 1 = white
constexpr size_t kMaxTargetWidth = 8192;       // the designs' tables cover this much
constexpr size_t kMaxTargetPixels = 6000000;   // full-size half-float layers stay under 50 MB each
constexpr int kMaxFramesInFlight = 3;          // of one Renderer

struct DesignParam {
    std::string name, label;
    float minValue = 0, maxValue = 1, defaultValue = 0;
};

struct Design {
    std::string slug;                    // "canyon-sun"
    int number = 0;
    std::string title, tagline, category;
    std::vector<DesignParam> params;     // up to kMaxParams
    bool nativeResolution = false;       // laid out in device pixels: never drawn at a lower resolution
};

// All designs by number. Needs no GPU; safe on any thread.
const std::vector<Design>& designs();
const Design* findDesign(const std::string& slug);

// The one Metal device all seekbars share, or nil with the reason when the Mac
// cannot run the designs.
id<MTLDevice> sharedDevice(std::string* reason = nullptr);

// A compiled design. Immutable, shared by all views, kept for the process.
class Program;
using ProgramPtr = std::shared_ptr<const Program>;

// Compile a design, or take it from the cache. Blocks (up to about a second):
// not on the main thread. nullptr with an error text on failure.
ProgramPtr compileProgram(const std::string& slug, std::string& error);

// The same on a background queue, one at a time; `done` runs on the main
// thread. When `wanted` says no before the compile starts, it is skipped and
// `done` is not called.
void compileProgramAsync(const std::string& slug, std::function<bool()> wanted,
                         std::function<void(ProgramPtr, const std::string& error)> done);

// What one frame shows. Colours are linear sRGB.
struct FrameInput {
    double position = 0;                 // seconds
    double duration = 0;                 // the length clicks and markers use; 0 takes the features' own
    double dt = 1.0 / 60.0;              // since the previous frame
    double sinceSeek = 1000.0;           // seconds
    double seekFrom = 0;                 // 0..1, where the last seek came from
    bool playing = false;
    float scale = 2;                     // pixels per point
    float mouseX = -1, mouseY = -1;      // pixels from the top left, -1 for none
    float hover = 0;                     // eased 0..1
    double bpm = 0, beatAnchor = 0;      // a beat grid; bpm 0 takes the features' own
    std::array<float, 3> background{{0.0065f, 0.0070f, 0.0090f}};
    std::array<float, 3> accent{{0.10f, 0.38f, 0.95f}};
    std::array<float, 3> hot{{1.0f, 0.42f, 0.10f}};
    bool dark = true;
    std::array<float, kMaxParams> params{};
    std::array<float, kLiveBands> liveSpec{};
    std::array<float, kLiveSamples * 2> liveWave{};   // interleaved; drawn as silence while paused
};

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
    bool encode(id<MTLCommandBuffer> commands, id<MTLTexture> target, const ProgramPtr& program,
                const std::shared_ptr<const TrackFeatures>& features, const FrameInput& input,
                std::string& error);
    // Start from zero at the next frame.
    void reset();
    // For the checks: run the passes that settle on every frame. The picture must be the same.
    void ignoreSettles(bool ignore);

private:
    struct Impl;
    std::unique_ptr<Impl> _impl;
};

// When to give a design up over GPU errors. After an error the renderer starts
// again from zero; three starts that end so, without a good while between them,
// are enough. Any thread.
class ErrorLimit {
public:
    // The start a frame belongs to: remember it with the frame, and reset the
    // renderer when it is another than the last frame's.
    uint64_t start() const;
    void succeeded(uint64_t start);
    // True to give up. `certain`: the same frame would fail again.
    bool failed(uint64_t start, bool certain);
    // Another design: its errors are its own.
    void clear();

private:
    static constexpr int kMaxErrors = 3;        // one can be another app's doing
    static constexpr int kGoodFrames = 150;     // more than any design needs to build itself up, and fail again
    mutable std::mutex _mutex;
    uint64_t _start = 0;
    int _errors = 0, _good = 0;
};

}  // namespace waveseek::gpu
