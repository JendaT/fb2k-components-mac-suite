//
//  DesignFrame.h
//  foo_wave_seekbar_mac
//
//  What one frame of a GPU design is given, worked out from the state of the
//  player: the uniforms and which passes run. A platform's renderer has one
//  DesignFrames for the design it draws.
//

#pragma once

#include "wave_seekbar/DesignProgram.h"

#include <array>
#include <cstdint>
#include <span>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

using LinearColour = std::array<float, 3>;      // linear sRGB
float luminance(const LinearColour &colour);
// What the designs take for a dark background
constexpr float kDarkLuminance = 0.18f;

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
    LinearColour background{ { 0.0065f, 0.0070f, 0.0090f } };
    LinearColour accent{ { 0.10f, 0.38f, 0.95f } };
    LinearColour hot{ { 1.0f, 0.42f, 0.10f } };
    bool dark = true;
    std::array<float, kMaxParams> params{};
    std::array<float, kLiveBands> liveSpec{};
    std::array<float, kLiveSamples * 2> liveWave{};   // interleaved; drawn as silence while paused
};
static_assert(sizeof(FrameInput::liveSpec) == bufferslot::kLiveSpecBytes && sizeof(FrameInput::liveWave) == bufferslot::kLiveWaveBytes);

// For the frames of RenderGate::drawWarmUp, whatever time has passed since the last one
FrameInput warmUpInput(FrameInput input);

// Whether the designs can be drawn with them. The shaders read a few frames
// around a time without looking at the ends.
bool usableFeatures(const TrackFeatures *features);

// A table for a texture of 16-bit floats
std::vector<std::uint16_t> halfFloats(std::span<const float> values);

// The frames of one renderer since its state was cleared
class DesignFrames {
public:
    // The state was cleared: time and the frame's number start again
    void restart();
    // The next frame, on a target of that size
    Uniforms next(const FrameInput &input, const TrackFeatures &features, const DesignInfo &design, PixelSize target);
    // Whether the pass runs in it, or its last result stands
    bool runs(const PassSpec &pass) const { return !pass.settles || _settledFrames <= pass.settles || _ignoreSettles; }
    // For the checks: all passes on every frame. The picture must be the same.
    void ignoreSettles(bool ignore) { _ignoreSettles = ignore; }

private:
    double _time = 0;
    std::uint64_t _frame = 0;
    Uniforms _settledFor{};         // what the settled passes were made for
    int _settledFrames = 0;         // since then
    bool _ignoreSettles = false;
};

JL_COMPONENT_END
