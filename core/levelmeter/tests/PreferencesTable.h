//
//  PreferencesTable.h
//  core/levelmeter
//
//  What the preferences page shows and what its controls store, as text.
//  fixtures/preferences.txt was recorded from the page itself; the rows and
//  the page are both compared with it.
//

#pragma once

#include "common/Base.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <map>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)
namespace preferences_table {

using Values = std::map<std::string, std::int64_t>;   // the store, full keys

struct Control {
    enum class Kind { Choice, Slider, Toggle, Colour } kind = Kind::Toggle;
    std::vector<std::int64_t> choices;
    double low = 0, high = 0;
};

struct Page {
    virtual ~Page() = default;
    virtual void load(const Values &stored) = 0;          // as after an appearance of the page
    virtual std::vector<std::string> shown() = 0;         // line by line, the left column first
    virtual std::vector<Control> controls() = 0;          // those that show, in the same order
    virtual void change(std::size_t control, double value) = 0;   // as the user does it
    virtual Values stored() = 0;
};

// How a control is written in a line.
inline std::string choiceText(const std::vector<std::pair<std::int64_t, std::string>> &choices, const std::string &selected, bool enabled) {
    std::string s = "<";
    for (const auto &[value, title] : choices) s += (s.size() > 1 ? "|" : "") + title + "=" + std::to_string(value);
    return s + "> " + selected + (enabled ? "" : " (off)");
}
inline std::string sliderText(double low, double high, double at, bool enabled) {
    return "slider " + std::to_string((std::int64_t)low) + ".." + std::to_string((std::int64_t)high) + " at " +
           std::to_string((std::int64_t)at) + (enabled ? "" : " (off)");
}
inline std::string toggleText(const std::string &title, bool on, bool enabled) {
    return (on ? "[x] " : "[ ] ") + title + (enabled ? "" : " (off)");
}
inline std::string colourText(std::uint32_t argb, bool enabled) {
    char b[16];
    std::snprintf(b, sizeof b, "#%08X", (unsigned)argb);
    return b + std::string(enabled ? "" : " (off)");
}

inline std::string settingsText(const Values &values) {
    std::string s;
    for (const auto &[key, value] : values) s += " " + key + "=" + std::to_string(value);
    return s.empty() ? " nothing" : s;
}

inline std::vector<std::string> table(Page &page) {
    const std::string prefix = "foo_jl_levelmeter.";
    std::vector<std::string> out;
    std::vector<std::string> plain[2];
    for (int analog = 0; analog < 2; ++analog) {
        page.load(analog ? Values{ { prefix + "style", 1 } } : Values{});
        plain[analog] = page.shown();
        out.push_back(analog ? "[page, analog]" : "[page, digital]");
        out.insert(out.end(), plain[analog].begin(), plain[analog].end());
    }

    // The lines that are not as with nothing else stored.
    out.push_back("[stored values]");
    const std::int64_t k32 = 4294967296;
    const std::vector<std::vector<std::pair<const char *, std::int64_t>>> cases = {
        { { "style", -1 } }, { { "style", 2 } }, { { "style", k32 } }, { { "style", k32 + 1 } },
        { { "orientation", 2 } }, { { "orientation", 3 } }, { { "text_size", 11 } }, { { "text_size", 14 } },
        { { "bar_mode", 1 } }, { { "bar_mode", 2 } }, { { "bar_mode", 7 } }, { { "bar_mode", k32 + 1 } },
        { { "scale", 1 } }, { { "scale", 9 } }, { { "scale", k32 } }, { { "scale_spacing", 0 } }, { { "scale_spacing", 7 } },
        { { "floor_db", -120 } }, { { "floor_db", -50 } }, { { "segments", 1 } }, { { "segments", k32 } },
        { { "theme", 0 } }, { { "theme", 14 } }, { { "theme", 15 } }, { { "theme", -1 } }, { { "theme", k32 + 3 } },
        { { "bg_color_light", 0x00102030 } }, { { "over_color_dark", -1 } }, { { "text_color_dark", k32 + 5 } },
        { { "safe_color_light", INT64_MAX } }, { { "warn_color_light", INT64_MAX - 0xFF00 } },
        { { "color_mode", 1 } }, { { "color_mode", 5 } }, { { "color_mode", -1 } }, { { "glass_background", 5 } },
        { { "show_readouts", 0 } }, { { "show_loudness", 0 } }, { { "show_stereo", 0 } },
        { { "show_stereo", 0 }, { "show_balance", 1 } }, { { "show_stereo", 1 }, { "show_correlation", 0 } },
        { { "true_peak", 0 } }, { { "rms_ms", 10 } }, { { "rms_ms", 1234 } }, { { "rms_ms", 99999 } }, { { "rms_ms", 2147483648 } },
        { { "rms_ms", 10 }, { "bar_mode", 1 } }, { { "rms_sine_reads_peak", 1 } },
        { { "peak_fall_tenths", 5 } }, { { "peak_fall_tenths", 125 } }, { { "peak_fall_tenths", 601 } },
        { { "peak_hold_ms", 0 } }, { { "peak_hold_ms", 250 } }, { { "peak_hold_ms", 350 } }, { { "peak_hold_ms", 750 } },
        { { "peak_hold_ms", -5 } }, { { "peak_hold_ms", 6000 } }, { { "peak_hold_forever", 1 } },
        { { "over_samples", 1 } }, { { "over_samples", 3 } }, { { "over_samples", 4 } }, { { "over_samples", 6 } }, { { "over_samples", k32 + 4 } },
        { { "reset_peaks_on_track", 0 } }, { { "reset_loudness_on_track", 0 } },
        { { "warn_db", 5 } }, { { "warn_db", -50 } }, { { "over_db", -20 } }, { { "target_lufs", -23 } }, { { "target_lufs", -15 } },
        { { "style", 1 }, { "face", 2 } }, { { "style", 1 }, { "face", 3 } }, { { "style", 1 }, { "needle_layout", 2 } },
        { { "style", 1 }, { "needle_ballistics", 3 } }, { { "style", 1 }, { "needle_ballistics", 4 } },
        { { "style", 1 }, { "reference_db", -10 } }, { { "style", 1 }, { "reference_db", -40 } },
        { { "style", 1 }, { "peak_led", 0 } }, { { "style", 1 }, { "peak_led_db", -6 } }, { { "style", 1 }, { "peak_led_db", 3 } },
        { { "style", 1 }, { "true_peak", 0 } }, { { "style", 1 }, { "scale", 1 } } };
    for (const auto &c : cases) {
        Values stored;
        std::string name;
        for (const auto &[key, value] : c) {
            stored[prefix + key] = value;
            name += (name.empty() ? "" : " ") + std::string(key) + "=" + std::to_string(value);
        }
        page.load(stored);
        const std::vector<std::string> now = page.shown();
        const bool analog = c.size() > 1 && std::string(c[0].first) == "style";
        out.push_back(name + ":");
        std::vector<std::string> gone = plain[analog ? 1 : 0], added;
        for (const std::string &line : now) {
            const auto at = std::find(gone.begin(), gone.end(), line);
            if (at == gone.end()) added.push_back("  + " + line);
            else gone.erase(at);
        }
        for (const std::string &line : gone) out.push_back("  - " + line);
        out.insert(out.end(), added.begin(), added.end());
    }

    // What the store holds after one change of one control, beside the style.
    for (int analog = 0; analog < 2; ++analog) {
        out.push_back(analog ? "[changes, analog]" : "[changes, digital]");
        const Values before = analog ? Values{ { prefix + "style", 1 } } : Values{};
        page.load(before);
        const std::vector<Control> controls = page.controls();
        for (std::size_t i = 0; i < controls.size(); ++i) {
            std::vector<double> values;
            const Control &c = controls[i];
            switch (c.kind) {
                case Control::Kind::Choice: for (std::int64_t v : c.choices) values.push_back((double)v); break;
                case Control::Kind::Toggle: values = { 0, 1 }; break;
                case Control::Kind::Colour: values = { (double)0x80123456, (double)0xFFFEDCBA }; break;
                case Control::Kind::Slider: {
                    for (int k = 0; k <= 7; ++k) values.push_back(c.low + (c.high - c.low) * k / 7.0);
                    values.push_back(c.low + 4.5);
                    values.push_back(c.low + 5);
                    values.push_back(c.high - 0.5);
                    break;
                }
            }
            for (double v : values) {
                page.load(before);
                page.change(i, v);
                char number[40];
                std::snprintf(number, sizeof number, "%.3f", v);
                out.push_back(std::to_string(i) + " " + number + ":" + settingsText(page.stored()));
            }
        }
    }
    return out;
}

} // namespace preferences_table
JL_COMPONENT_END
