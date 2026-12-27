//
//  SpectrumPicture.h
//
//  The panel's picture: background, scales, curve or bars, and the readout
//  under the mouse. y runs upwards.
//

#pragma once

#include <optional>
#include <span>
#include "common/Drawing.h"
#include "spectrum/LedSegments.h"
#include "spectrum/SpectrumLayout.h"
#include "spectrum/SpectrumSettings.h"

JL_COMPONENT_BEGIN(spectrum)

// "702 Hz", "1.25 kHz", "12.5 kHz": finer than the labels of the axis.
std::string readoutHz(double hz);
// The nearest equal-tempered note (A4 = 440 Hz) and how far it is in cents:
// "F5 +9¢". Empty for 0 Hz.
std::string noteName(double hz);

class SpectrumPicture {
public:
    explicit SpectrumPicture(std::shared_ptr<TextMeasurer> measurer) : _measurer(std::move(measurer)) {}

    void apply(ViewSettings settings);
    // Of the audio shown; false if it is the same.
    bool setSampleRate(double rate);
    // Each 0..1, all of one size; `side` is empty without a side channel.
    void setLevels(std::span<const float> bars, std::span<const float> shadow, std::span<const float> peaks, std::span<const float> side);
    // Back to silence, as many of them.
    void clearLevels();

    // For a slot of JL Shell. No background, whatever Glass background says,
    // so the shell's own shows through.
    void setTransparent(bool on) { _transparent = on; }
    // The colours follow foobar2000's appearance, whatever Use says.
    void setFollowsHost(bool on) { _followsHost = on; }

    // Bars or points that fit a panel of this size; nothing if their number
    // doesn't follow the panel's size.
    std::optional<int> fittingBars(Size panel) const;
    // The same, whether it is followed or not.
    int barsFor(Size panel) const { return autoBarCount(_settings, panel, *_measurer); }

    struct Frame {
        Size panel;
        double scale = 1;                         // device pixels per point
        bool hostIsDark = false;
        std::optional<Point> mouse = {};          // while it is over the panel
        double now = 0;                           // in seconds, for the afterglow of LED bars
    };
    void draw(Canvas& canvas, const Frame& frame);
    // LED segments the levels have left still glow: draw again, new levels or
    // not.
    bool isGlowing() const { return _glowing; }

private:
    struct Colours {
        bool dark = false;
        Rgba base, background, ink, grid, label, decadeLabel, shadow, peak;
    };
    Colours coloursFor(bool hostIsDark) const;
    void drawPlaceholder(Canvas& canvas, Size panel) const;
    void drawFrequencyAxis(Canvas& canvas, const Plot& plot, const FrequencyAxis& axis, const Colours& c) const;
    void drawBarLabels(Canvas& canvas, const Plot& plot, const BarLabelLanes& lanes, const Colours& c) const;
    void drawDbGuides(Canvas& canvas, const Plot& plot, Size panel, const Colours& c) const;
    void drawBars(Canvas& canvas, const Plot& plot, double scale, double now, const Colours& c);
    void drawUnlitSegments(Canvas& canvas, const Plot& plot, const std::vector<BarSpan>& spans, const LedGrid& leds, double now, const Colours& c);
    void drawCurve(Canvas& canvas, const Plot& plot, const Colours& c) const;
    void drawColourBars(Canvas& canvas, const Plot& plot, const Colours& c) const;
    void drawSideLine(Canvas& canvas, const Plot& plot, const Colours& c) const;
    void drawLegend(Canvas& canvas, const Plot& plot, const Colours& c) const;
    struct Reading { double at = 0, level = 0; };   // along the axis, and of the live level, both 0..1
    std::optional<Reading> readingAt(const Plot& plot, Point mouse) const;
    void drawReadout(Canvas& canvas, const Plot& plot, const FrequencyAxis& axis, const Reading& r, const Frame& frame,
                     bool onAxis, const Colours& c) const;

    std::shared_ptr<TextMeasurer> _measurer;
    ViewSettings _settings;
    double _sampleRate = 0;                       // 0 until known
    bool _transparent = false, _followsHost = false;
    std::vector<float> _bars, _shadow, _peaks, _side;
    LedGlow _glow;
    bool _glowing = false;                        // in the last drawing
    std::optional<BarLabels> _barLabels;          // for as many bars as it has labels
};

JL_COMPONENT_END
