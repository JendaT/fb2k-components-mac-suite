#pragma once
#include "vectorscope/PhosphorBuffer.h"
#include "vectorscope/ScopeLayout.h"
#include "vectorscope/ScopeSettings.h"

JL_COMPONENT_BEGIN(vectorscope)

// One panel from the sound to what it shows: the afterglow trace as pixels, the bars as numbers and the layout both are
// placed by. ScopePicture.h draws the rest. Knows no clock and no screen.
class ScopeEngine {
public:
    static constexpr int kMaxBars = scope_layout::kMaxBars;
    struct Bar {                                                   // the broadband one, or low, mid and high
        float value = 0;                                           // -1..1, on its way to the last reading
        bool silent = true;
        float low = 0, high = 0;                                   // where the value has been lately
    };
    struct Changed { bool meter = false, trace = false; bool operator==(const Changed&) const = default; };   // to be shown again
    // Turns opaque or premultiplied RGBA pixels, bytes in that order, from Display P3 into the colour space of the
    // trace's image, in place. Without one they stay as they are.
    using ColourMatch = std::function<void(std::span<std::uint32_t> pixels)>;

    ScopeEngine() { applySettings({}); }

    void applySettings(const ScopeSettings& settings);             // also restarts the band meters
    // In points, and device pixels per point. The trace keeps its glow until its own resolution changes, which goes in steps.
    void resize(Size size, double scale);
    void recolour() { paletteStale_ = true; }                      // the host's appearance or the image's colour space changed

    // The sound since the last step, left and right in turn, empty if there is none; dt in seconds.
    Changed step(std::span<const float> lr, double sampleRate, double dt);
    Changed clear();                                               // no trace, bars at rest

    bool lit() const { return lit_; }                              // false: the trace has no image
    int side() const { return phosphor_[0].side(); }               // of the trace's image, in pixels
    // side() * side() premultiplied RGBA pixels, the top row first. Call it only while lit().
    void render(std::uint8_t* rgba, bool hostDark, const ColourMatch& match);

    const ScopeSettings& settings() const { return settings_; }
    const scope_layout::Result& layout() const { return layout_; }
    Size size() const { return size_; }
    Bar bar(int i) const { return {shown_[i], silent_[i], range_[i].low(), range_[i].high()}; }

private:
    int layers() const { return settings_.bandTrace ? kPhosphorBands : 1; }
    void updateLayout();
    void readMeters();
    bool easeBars(double dt);
    bool advanceTrace(std::size_t frames, double sampleRate, double dt);
    void updatePalette(bool hostDark, const ColourMatch& match);

    ScopeSettings settings_;
    Size size_;
    double scale_ = 2;
    scope_layout::Result layout_;

    stereo::StereoAnalyzer analyzer_;
    std::vector<float> xy_;                                        // the points of the sound's last block

    PhosphorBuffer phosphor_[kPhosphorBands];                      // one, or one per band
    bool lit_ = false;
    bool paletteStale_ = true;
    std::uint32_t table_[256] = {};                                // for one colour, matched
    std::uint32_t bandColours_[kPhosphorBands] = {};               // 0xAARRGGBB, matched

    float target_[kMaxBars] = {}, shown_[kMaxBars] = {};
    bool targetSilent_[kMaxBars] = {true, true, true}, silent_[kMaxBars] = {true, true, true};
    stereo::HeldRange range_[kMaxBars];
};

JL_COMPONENT_END
