//
//  DesignFrame.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/DesignFrame.h"

#include "wave_seekbar/HalfFloat.h"

#include <algorithm>
#include <cmath>
#include <cstring>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

constexpr double kMaxBeats = 1 << 22;       // from the anchor; up to there a float still counts half beats one by one

double finite(double v, double fallback) { return std::isfinite(v) ? v : fallback; }
double stepOf(const FrameInput &in) { return std::clamp(finite(in.dt, 0), 0.0, 0.1); }

// The tables at one moment
float fineValue(const TrackFeatures &f, double t, std::size_t k) {
    const double x = std::clamp(t * f.fineRate, 0.0, static_cast<double>(f.fineCount - 1));
    const auto i = static_cast<std::size_t>(x);
    const std::size_t j = std::min(i + 1, f.fineCount - 1);
    const float r = static_cast<float>(x - static_cast<double>(i));
    return f.fineFeat[i * 4 + k] * (1 - r) + f.fineFeat[j * 4 + k] * r;
}
float columnValue(const TrackFeatures &f, double pos, std::size_t row, std::size_t k) {
    const auto c = static_cast<std::size_t>(std::clamp(pos * static_cast<double>(kTrackColumns), 0.0, static_cast<double>(kTrackColumns - 1)));
    return f.track[(row * kTrackColumns + c) * 4 + k];
}

Uniforms uniformsOf(const FrameInput &in, const TrackFeatures &f, const DesignInfo &design, PixelSize target, double time, std::uint64_t frame) {
    const double t = std::clamp(finite(in.position, 0), 0.0, f.duration);
    // Where the owner's cursor is, also when the file's stated length is off
    const double length = std::isfinite(in.duration) && in.duration > 0 ? in.duration : f.duration;
    const double pos = std::clamp(finite(in.position, 0) / length, 0.0, 1.0);
    // A grid from far outside the track is damaged, and its beats too large to be counted in floats
    const auto countable = [&](double tempo, double from) {
        return std::max(std::fabs(from), std::fabs(f.duration - from)) * std::clamp(tempo, 20.0, 1000.0) / 60 <= kMaxBeats;
    };
    const bool ownGrid = in.bpm > 0 && std::isfinite(in.bpm) && std::isfinite(in.beatAnchor) && countable(in.bpm, in.beatAnchor);
    double bpm = ownGrid ? in.bpm : f.bpm;
    double anchor = ownGrid ? in.beatAnchor : finite(f.beatOffset, 0);
    if (!(bpm >= 20 && bpm <= 1000)) bpm = 120;
    if (!countable(bpm, anchor)) anchor = 0;
    const float playing = in.playing ? 1.0f : 0.0f;

    Uniforms u{};
    u.w = static_cast<float>(target.width);
    u.h = static_cast<float>(target.height);
    u.scale = in.scale > 0 ? in.scale : 1;
    u.time = static_cast<float>(time);
    u.dt = static_cast<float>(stepOf(in));
    u.frame = static_cast<float>(frame);
    u.t = static_cast<float>(t);
    u.dur = static_cast<float>(f.duration);
    u.pos = static_cast<float>(pos);
    u.playing = playing;
    u.mouseX = in.mouseX;
    u.mouseY = in.mouseY;
    u.hover = std::clamp(in.hover, 0.0f, 1.0f);
    u.sinceSeek = static_cast<float>(std::clamp(finite(in.sinceSeek, 1000), 0.0, 1000.0));
    u.seekFrom = static_cast<float>(std::clamp(finite(in.seekFrom, 0), 0.0, 1.0));
    u.bpm = static_cast<float>(bpm);
    u.beat = static_cast<float>((t - anchor) * bpm / 60.0);
    u.cols = static_cast<float>(kTrackColumns);
    u.fineCount = static_cast<float>(f.fineCount);
    u.fineRate = static_cast<float>(f.fineRate);
    u.segCount = static_cast<float>(f.segmentCount);
    u.bass = fineValue(f, t, 0) * playing;
    u.mid = fineValue(f, t, 1) * playing;
    u.high = fineValue(f, t, 2) * playing;
    u.onset = fineValue(f, t, 3) * playing;
    u.loud = columnValue(f, pos, 2, 3) * playing;
    u.dark = in.dark ? 1.0f : 0.0f;
    std::ranges::copy(in.background, u.bg);
    std::ranges::copy(in.accent, u.accent);
    std::ranges::copy(in.hot, u.hot);
    u.centroid = columnValue(f, pos, 3, 1);
    u.correlation = columnValue(f, pos, 1, 3);
    for (std::size_t i = 0; i < design.params.size(); ++i) {
        const DesignParamInfo &param = design.params[i];
        u.params[i] = std::clamp(static_cast<float>(finite(in.params[i], param.fallback)), param.low, param.high);
    }
    return u;
}

// What a pass that settles may depend on: all but the values of the moment
Uniforms settledPart(Uniforms u) {
    u.time = u.dt = u.frame = u.t = u.pos = u.playing = u.beat = 0;
    u.mouseX = u.mouseY = u.hover = u.sinceSeek = u.seekFrom = 0;
    u.bass = u.mid = u.high = u.onset = u.loud = u.centroid = u.correlation = 0;
    return u;
}

}  // namespace

float luminance(const LinearColour &colour) { return 0.2126f * colour[0] + 0.7152f * colour[1] + 0.0722f * colour[2]; }

FrameInput warmUpInput(FrameInput input) {
    input.dt = 1.0 / 60.0;
    return input;
}

bool usableFeatures(const TrackFeatures *features) { return features && features->isValid() && features->fineCount >= 16; }

std::vector<std::uint16_t> halfFloats(std::span<const float> values) {
    std::vector<std::uint16_t> halves(values.size());
    std::ranges::transform(values, halves.begin(), halfFloat);
    return halves;
}

void DesignFrames::restart() {
    _time = 0;
    _frame = 0;
}

Uniforms DesignFrames::next(const FrameInput &input, const TrackFeatures &features, const DesignInfo &design, PixelSize target) {
    _time += stepOf(input);
    _frame += 1;
    const Uniforms u = uniformsOf(input, features, design, target, _time, _frame);
    const Uniforms now = settledPart(u);
    if (_frame == 1 || std::memcmp(&now, &_settledFor, sizeof now) != 0) {
        _settledFor = now;
        _settledFrames = 0;
    }
    _settledFrames = std::min(_settledFrames + 1, kMaxSettles + 1);
    return u;
}

JL_COMPONENT_END
