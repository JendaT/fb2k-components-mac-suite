#include "vectorscope/ScopeEngine.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(vectorscope)
namespace {
// The trace's resolution goes in steps, so that a live resize doesn't clear the afterglow on every move of the mouse.
constexpr int kSideStep = 16, kMinSide = 32, kMaxSide = 1024;
constexpr double kBarEase = 0.08;                                  // seconds in which bars ease to a new reading
constexpr double kRangeRelease = 0.25;                             // seconds in which a held end closes in on the bar
}

void ScopeEngine::applySettings(const ScopeSettings& settings) {
    if (settings.bandTrace != settings_.bandTrace) {
        // The layers mean something else now; their memory goes too.
        for (PhosphorBuffer& layer : phosphor_) layer = PhosphorBuffer();
        lit_ = false;
    }
    settings_ = settings;
    for (stereo::HeldRange& range : range_) range.configure(settings_.rangeHold, kRangeRelease);
    analyzer_.configure(analyzerSettings(settings_));
    paletteStale_ = true;
    updateLayout();
}

void ScopeEngine::resize(Size size, double scale) {
    size_ = size;
    scale_ = scale;
    updateLayout();
}

void ScopeEngine::updateLayout() {
    layout_ = scope_layout::layout({.width = size_.w, .height = size_.h, .position = settings_.meterPosition,
                                    .showMeter = settings_.showCorrelation, .bars = settings_.bandMeters ? 3 : 1,
                                    .barThickness = static_cast<double>(settings_.barThickness), .labels = settings_.showLabels});
    if (layout_.plot.empty()) return;

    const int wanted = static_cast<int>(std::lround(layout_.plot.w * scale_ / kSideStep)) * kSideStep;
    const int side = std::clamp(wanted, kMinSide, kMaxSide);
    if (side != phosphor_[0].side()) {
        for (int i = 0; i < layers(); ++i) phosphor_[i].resize(side);
        lit_ = false;
    }
    // Dots are set in points; the buffer has pixels of its own.
    const double pixelsPerPoint = phosphor_[0].side() / layout_.plot.w;
    const float dot = static_cast<float>(scope_layout::dotSize(settings_.dotSize, layout_.plot.w) * pixelsPerPoint);
    for (int i = 0; i < layers(); ++i) phosphor_[i].setDotSize(dot);
}

ScopeEngine::Changed ScopeEngine::step(std::span<const float> lr, double sampleRate, double dt) {
    const std::size_t frames = sampleRate > 0 ? lr.size() / 2 : 0;
    if (frames > 0) {
        xy_.resize(frames * 2);
        analyzer_.process(lr.data(), frames, sampleRate, xy_.data());
    } else {
        analyzer_.idle(dt);
    }
    readMeters();
    Changed changed;
    changed.meter = easeBars(dt) && !layout_.meter.empty();
    changed.trace = advanceTrace(frames, sampleRate, dt);
    return changed;
}

ScopeEngine::Changed ScopeEngine::clear() {
    for (PhosphorBuffer& layer : phosphor_) layer.clear();
    lit_ = false;
    for (int i = 0; i < kMaxBars; ++i) {
        target_[i] = shown_[i] = 0.0f;
        targetSilent_[i] = silent_[i] = true;
        range_[i].reset(0.0f);
    }
    return {.meter = !layout_.meter.empty(), .trace = true};
}

void ScopeEngine::readMeters() {
    for (int i = 0; i < kMaxBars; ++i) {
        const bool banded = settings_.bandMeters;
        const bool silent = banded ? analyzer_.bandSilent(i) : i > 0 || analyzer_.silent();
        targetSilent_[i] = silent;
        target_[i] = silent ? 0.0f : std::clamp(banded ? analyzer_.bandCorrelation(i) : analyzer_.correlation(), -1.0f, 1.0f);
    }
}

bool ScopeEngine::easeBars(double dt) {
    const float k = static_cast<float>(1.0 - std::exp(-std::max(dt, 0.0) / kBarEase));
    bool changed = false;
    for (int i = 0; i < kMaxBars; ++i) {
        float next = shown_[i] + (target_[i] - shown_[i]) * k;
        if (std::fabs(target_[i] - next) < 0.002f) next = target_[i];
        // A silent row keeps its bar until it has eased back to the centre.
        const bool silent = targetSilent_[i] && next == 0.0f;
        if (next != shown_[i] || silent != silent_[i]) changed = true;
        shown_[i] = next;
        silent_[i] = silent;

        // The range starts afresh when a row comes back from silence.
        const float low = range_[i].low(), high = range_[i].high();
        if (silent) range_[i].reset(0.0f);
        else range_[i].update(next, dt);
        if (range_[i].low() != low || range_[i].high() != high) changed = true;
    }
    return changed;
}

bool ScopeEngine::advanceTrace(std::size_t frames, double sampleRate, double dt) {
    if (layout_.plot.empty() || side() < kMinSide) return false;
    if (frames == 0 && !lit_) return false;

    const float keep = static_cast<float>(std::exp(-std::max(dt, 0.0) / settings_.persistence));
    // Energy per sample, so that brightness doesn't depend on the sample rate or the afterglow time, and only mildly
    // on the panel's size.
    const double pixels = side();
    const float energy = frames > 0
        ? static_cast<float>(settings_.brightness * 2.0 * pixels * std::sqrt(pixels) / (sampleRate * settings_.persistence)) : 0.0f;
    float remaining = 0.0f;
    for (int i = 0; i < layers(); ++i) {
        remaining = std::max(remaining, phosphor_[i].decay(keep));
        const float* points = settings_.bandTrace ? analyzer_.bandPoints(i) : xy_.data();
        if (frames > 0) phosphor_[i].addTrace(points, frames, energy, settings_.connect);
        else phosphor_[i].breakTrace();
    }
    lit_ = frames > 0 || remaining > 0.0f;
    return true;
}

void ScopeEngine::updatePalette(bool hostDark, const ColourMatch& match) {
    const ColourSet& colours = settings_.drawn(hostDark);
    buildPhosphorLUT(colours.trace, settings_.usesDark(hostDark), table_);
    if (match) match(table_);
    // Bands mix pixel by pixel, so their colours are matched and not the result.
    std::uint32_t pixels[kPhosphorBands];
    const auto bytes = reinterpret_cast<std::uint8_t(*)[4]>(pixels);
    for (int b = 0; b < kPhosphorBands; ++b) {
        const std::uint32_t argb = colours.bands[static_cast<std::size_t>(b)];
        bytes[b][0] = (argb >> 16) & 0xFF;
        bytes[b][1] = (argb >> 8) & 0xFF;
        bytes[b][2] = argb & 0xFF;
        bytes[b][3] = 0xFF;
    }
    if (match) match(pixels);
    for (int b = 0; b < kPhosphorBands; ++b) {
        bandColours_[b] = (colours.bands[static_cast<std::size_t>(b)] & 0xFF000000u) | static_cast<std::uint32_t>(bytes[b][0]) << 16 |
                          static_cast<std::uint32_t>(bytes[b][1]) << 8 | bytes[b][2];
    }
    paletteStale_ = false;
}

void ScopeEngine::render(std::uint8_t* rgba, bool hostDark, const ColourMatch& match) {
    if (paletteStale_) updatePalette(hostDark, match);
    // The white-hot core only reads as brighter on a dark background; the table has it already.
    if (settings_.bandTrace) renderPhosphorBands(phosphor_, bandColours_, settings_.usesDark(hostDark), rgba);
    else phosphor_[0].render(rgba, table_);
}

JL_COMPONENT_END
