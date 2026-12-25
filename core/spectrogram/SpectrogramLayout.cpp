#include "spectrogram/SpectrogramLayout.h"
#include "common/Numbers.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(spectrogram)

// dB levels to label on the color bar for a panel of `height` points, top
// first, and the legend width they need. The top label carries the unit, as
// in the Spectrum Analyzer.
static void layoutDbLabels(PanelLayout& layout, const config::Display& settings, double height, TextMeasurer& text) {
    const Font font = labelFont(settings.dbFontSize, 400);
    const double labelHeight = layout.dbLabelHeight = text.measure("0", font).height;
    const double barHeight = height - 2.0 * (std::ceil(labelHeight / 2.0) + 1.0);

    int step = 60;
    for (int s : {10, 20, 30}) {
        if (barHeight * s / settings.rangeDb >= labelHeight + 4.0) { step = s; break; }
    }
    const int floorDb = settings.topDb - settings.rangeDb;
    double widest = 0.0;
    for (int db = static_cast<int>(std::floor(static_cast<double>(settings.topDb) / step)) * step; db >= floorDb; db -= step) {
        std::string label = std::to_string(db) + (layout.dbLabels.empty() ? " dB" : "");
        widest = std::max(widest, text.measure(label, font).width);
        layout.dbLabels.push_back({db, std::move(label)});
    }
    layout.legendWidth = kLegendGap + kBarWidth + kBarLabelGap + std::ceil(widest) + kEdgeGap;
}

PanelLayout layoutPanel(const config::Display& settings, Size bounds, TextMeasurer& text) {
    PanelLayout layout;
    const TextMetrics label = text.measure("00k0", labelFont(settings.freqFontSize, 600));

    // Frequency labels are at most four characters ("12k5"); the font is
    // monospaced, so that size fits them all. Vertical: a column right of the
    // plot, before the dB scale. Horizontal: a row below the plot, as in the
    // Spectrum Analyzer. The dB scale is right of the plot either way.
    if (settings.horizontal) {
        layout.axis = settings.showFreqAxis && bounds.h >= 80.0 && bounds.w >= 120.0;
        layout.legend = settings.showLegend && bounds.h >= 60.0 && bounds.w >= 200.0;
    } else {
        const bool tall = bounds.h >= 60.0;
        layout.axis = settings.showFreqAxis && tall && bounds.w >= 200.0;
        layout.legend = settings.showLegend && tall && bounds.w >= 280.0;
    }
    layout.axisLabel = {label.width, label.height};
    layout.axisWidth = kAxisGap + std::ceil(label.width);
    layout.axisHeight = std::ceil(label.height) + 2.0 * kAxisRowPad;

    const double below = settings.horizontal && layout.axis ? layout.axisHeight : 0.0;
    const double height = std::floor(bounds.h - below);
    layoutDbLabels(layout, settings, height, text);

    const double beside = (!settings.horizontal && layout.axis ? layout.axisWidth : 0.0) + (layout.legend ? layout.legendWidth : 0.0);
    layout.plot = {0.0, below, std::max(0.0, std::floor(bounds.w - beside)), std::max(0.0, height)};
    return layout;
}

std::vector<double> labelFrequencies(const config::Display& settings, double length, double gap) {
    struct Candidate { double hz; int rank; };
    std::vector<Candidate> candidates;

    if (settings.scale == SpectrogramEngine::ScaleLinear) {
        const double target = (settings.maxHz - settings.minHz) * (gap * 2.5) / length;   // Hz per label slot
        const double power = std::pow(10.0, std::floor(std::log10(target)));
        double step = 10.0 * power;
        for (double m : {1.0, 2.0, 5.0}) {
            if (m * power >= target) { step = m * power; break; }
        }
        for (double f = std::ceil(settings.minHz / step) * step; f <= settings.maxHz + 0.5; f += step) candidates.push_back({f, 0});
    } else {
        static constexpr Candidate kMantissas[] = {
            {1, 0}, {2, 1}, {5, 1}, {3, 2}, {4, 3}, {7, 3}, {1.5, 4}, {6, 4}, {8, 4}, {9, 5}
        };
        for (int e = 0; e <= 5; ++e) {
            const double decade = std::pow(10.0, e);
            for (const Candidate& m : kMantissas) {
                const double f = m.hz * decade;
                if (f >= settings.minHz && f <= settings.maxHz) candidates.push_back({f, m.rank});
            }
        }
    }
    std::stable_sort(candidates.begin(), candidates.end(), [](const Candidate& a, const Candidate& b) { return a.rank < b.rank; });

    std::vector<double> chosen, taken;
    for (const Candidate& c : candidates) {
        const double at = SpectrogramEngine::fractionForHz(settings.scale, settings.minHz, settings.maxHz, c.hz) * length;
        if (std::any_of(taken.begin(), taken.end(), [&](double t) { return std::fabs(t - at) < gap; })) continue;
        taken.push_back(at);
        chosen.push_back(c.hz);
    }
    return chosen;
}

bool isDecade(double hz) {
    const double e = std::log10(hz);
    return std::fabs(e - std::round(e)) < 1e-9;
}

std::string compactHz(double hz) {
    if (hz <= 0) return "0";
    const int digits = static_cast<int>(std::floor(std::log10(hz))) + 1;
    const double scale = std::pow(10.0, 3 - digits);
    hz = std::round(hz * scale) / scale;

    const bool kilo = hz >= 1000.0;
    const double v = kilo ? hz / 1000.0 : hz;
    std::string text = num::fixed(v, v >= 100 ? 0 : (v >= 10 ? 1 : 2));
    std::size_t point = text.find('.');
    if (point != std::string::npos) {
        text.erase(text.find_last_not_of('0') + 1);
        if (text.size() == point + 1) {
            text.pop_back();
            point = std::string::npos;
        }
    }
    if (kilo) {
        if (point == std::string::npos) text += 'k';
        else text[point] = 'k';
    }
    return text;
}

std::string readoutHz(double hz) {
    if (hz >= 1000.0) return num::fixed(hz / 1000.0, 2) + " kHz";
    return num::fixed(hz, hz >= 100.0 ? 0 : 1) + " Hz";
}

std::string noteName(double hz) {
    static constexpr const char* kNames[] = {"C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"};
    const std::int64_t note = num::toInt64(std::round(69.0 + 12.0 * std::log2(hz / 440.0)));
    if (note < 0) return {};
    return kNames[note % 12] + std::to_string(note / 12 - 1);
}

JL_COMPONENT_END
