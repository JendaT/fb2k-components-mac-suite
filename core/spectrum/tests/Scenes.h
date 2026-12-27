//
//  Scenes.h
//
//  Made-up panels: size, settings, levels and mouse. Every test of the picture
//  draws these.
//

#pragma once

#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>
#include "common/Geometry.h"
#include "common/Settings.h"

namespace scenes {

struct Scene {
    std::string name;
    jl::Size size;
    std::vector<std::pair<std::string, std::int64_t>> settings;   // without "foo_jl_spectrum."
    int count = 24;                       // bars or curve points; 0: nothing to show yet
    std::optional<jl::Point> mouse = {};
    double sampleRate = 44100;            // 0: not known yet
    double scale = 2;
    bool side = false;
    bool transparent = false, followsHost = false, hostIsDark = false;   // in a slot of JL Shell
    bool picture = false;                 // has a reference picture too
};

struct Levels { std::vector<float> bars, shadow, peaks, side; };

// Hills with silence between them, one level above 1 and one below 0.
inline Levels levels(int count, bool side) {
    Levels out;
    for (int i = 0; i < count; ++i) {
        const int phase = i * 60 / (count > 0 ? count : 1);        // 0..59
        const int hill = phase % 20;                               // three hills
        float v = hill < 12 ? static_cast<float>(hill * (12 - hill)) / 36.0f : 0.0f;
        v *= static_cast<float>(100 - phase) / 100.0f;
        v += static_cast<float>(i % 3) * (v > 0 ? 0.03125f : 0.0f);
        if (i == count / 3) v = 1.25f;
        if (i == count - 1) v = -0.5f;
        out.bars.push_back(v);
        out.shadow.push_back(v * 0.875f + 0.0625f);
        out.peaks.push_back(i % 5 == 4 ? 0.0f : v * 0.75f + 0.25f);
        if (side) out.side.push_back(v * 0.5f);
    }
    return out;
}

inline std::unique_ptr<jl::SettingsStore> settingsOf(const Scene& scene) {
    auto store = jl::makeMemorySettings();
    for (const auto& [key, value] : scene.settings) store->setInt("foo_jl_spectrum." + key, value);
    return store;
}

inline std::vector<Scene> all() {
    constexpr jl::Size wide{360, 180}, tall{180, 320};
    std::vector<Scene> s;
    // Curve
    s.push_back({.name = "curve as installed", .size = wide, .settings = {{"color_mode", 2}}, .count = 90, .picture = true});
    s.push_back({.name = "curve filled", .size = wide, .settings = {{"color_mode", 2}, {"curve_style", 0}, {"show_legend", 1}}, .picture = true});
    s.push_back({.name = "curve line, side, readout", .size = wide, .settings = {{"color_mode", 1}, {"curve_style", 1}, {"stereo_mode", 1}},
                 .mouse = jl::Point{101.5, 90}, .side = true, .picture = true});
    s.push_back({.name = "curve color bars alone", .size = wide, .settings = {{"color_mode", 2}, {"curve_style", 2}, {"stereo_mode", 1}, {"show_legend", 1}, {"color_bar_brightness", 100}},
                 .side = true, .picture = true});
    s.push_back({.name = "curve line and color bars", .size = wide, .settings = {{"color_mode", 1}, {"color_bar_brightness", 200}, {"freq_scale", 0}, {"theme", 0}}});
    s.push_back({.name = "curve upright", .size = tall, .settings = {{"color_mode", 2}, {"orientation", 1}, {"curve_style", 0}, {"show_legend", 1}},
                 .mouse = jl::Point{60, 200}, .picture = true});
    s.push_back({.name = "curve upright, large, legend", .size = {400, 420}, .settings = {{"color_mode", 1}, {"orientation", 1}, {"show_legend", 1}, {"freq_scale", 1}},
                 .mouse = jl::Point{350, 410}});
    s.push_back({.name = "curve without peaks, shadow, scales", .size = wide,
                 .settings = {{"color_mode", 2}, {"curve_style", 0}, {"peak_hold", 0}, {"shadow_fill", 0}, {"show_db_guides", 0}, {"show_freq_axis", 0}, {"show_legend", 1}},
                 .mouse = jl::Point{355, 175}});
    s.push_back({.name = "curve legend without peaks", .size = wide, .settings = {{"color_mode", 2}, {"peak_hold", 0}, {"show_legend", 1}}});
    s.push_back({.name = "curve legend in a small panel", .size = {300, 180}, .settings = {{"color_mode", 2}, {"show_legend", 1}}});
    // Axes
    s.push_back({.name = "axis linear", .size = {700, 160}, .settings = {{"color_mode", 2}, {"freq_scale", 1}, {"top_db", -13}, {"range_db", 120}}, .count = 8});
    s.push_back({.name = "axis logarithmic, wide", .size = {1400, 300}, .settings = {{"color_mode", 1}, {"freq_scale", 0}, {"range_db", 60}}, .count = 8});
    s.push_back({.name = "axis compact bass, narrow", .size = {150, 90}, .settings = {{"color_mode", 1}, {"freq_scale", 2}, {"top_db", -60}}, .count = 8});
    s.push_back({.name = "axis from 5 to 7 kHz", .size = {500, 120}, .settings = {{"color_mode", 1}, {"freq_scale", 0}, {"min_hz", 5000}, {"max_hz", 7000}}, .count = 8});
    s.push_back({.name = "axis above half the sample rate", .size = wide, .settings = {{"color_mode", 2}, {"max_hz", 24000}}, .count = 8,
                 .mouse = jl::Point{317, 60}, .sampleRate = 22050});
    s.push_back({.name = "axis before the rate is known", .size = wide, .settings = {{"color_mode", 2}, {"max_hz", 24000}, {"grid_opacity", 100}}, .count = 8, .sampleRate = 0});
    s.push_back({.name = "axis without opacity", .size = wide, .settings = {{"color_mode", 2}, {"grid_opacity", 0}, {"show_legend", 1}}, .count = 8});
    s.push_back({.name = "axis with opacity out of range", .size = wide, .settings = {{"color_mode", 1}, {"grid_opacity", 250}}, .count = 8});
    // Bars
    s.push_back({.name = "bars solid", .size = wide, .settings = {{"color_mode", 2}, {"draw_mode", 0}, {"bar_style", 0}}, .count = 48, .picture = true});
    s.push_back({.name = "bars gradient", .size = wide, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"bar_style", 1}, {"gap_percent", 25}},
                 .mouse = jl::Point{200, 60}, .picture = true});
    s.push_back({.name = "bars spectrum", .size = {361.5, 180.25}, .settings = {{"color_mode", 2}, {"draw_mode", 0}, {"bar_style", 2}, {"stereo_mode", 1}},
                 .side = true, .picture = true});
    s.push_back({.name = "bars spectrum, light", .size = wide, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"bar_style", 2}, {"peak_hold", 0}}});
    s.push_back({.name = "bars upright", .size = tall, .settings = {{"color_mode", 2}, {"draw_mode", 0}, {"orientation", 1}, {"gap_percent", 80}},
                 .count = 40, .mouse = jl::Point{20, 300}, .picture = true});
    s.push_back({.name = "bars upright, spectrum", .size = {120, 200}, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"orientation", 1}, {"bar_style", 2}}, .count = 12});
    s.push_back({.name = "bars thinner than a point", .size = {200, 100}, .settings = {{"color_mode", 2}, {"draw_mode", 0}, {"bar_style", 0}, {"gap_percent", 60}}, .count = 260, .scale = 1, .picture = true});
    s.push_back({.name = "bars at one pixel a point", .size = {203, 100}, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"bar_style", 0}, {"gap_percent", 1}, {"shadow_fill", 0}}, .count = 20, .scale = 1});
    s.push_back({.name = "bars of the filter bank", .size = {640, 160}, .settings = {{"color_mode", 2}, {"analysis", 1}, {"draw_mode", 0}, {"max_hz", 24000}},
                 .count = 31, .mouse = jl::Point{599, 100}, .sampleRate = 22050, .picture = true});
    s.push_back({.name = "bars low, one lane", .size = {300, 70}, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"show_db_guides", 0}}, .count = 24});
    s.push_back({.name = "bars linear", .size = wide, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"freq_scale", 1}, {"gap_percent", -40}}, .count = 10});
    s.push_back({.name = "bars of LED segments", .size = wide, .settings = {{"color_mode", 2}, {"draw_mode", 0}, {"bar_style", 0}, {"led_segments", 1}}, .count = 31, .picture = true});
    s.push_back({.name = "bars of LED segments, upright, gradient", .size = {160, 200}, .settings = {{"color_mode", 1}, {"draw_mode", 0}, {"orientation", 1}, {"led_segments", 1}},
                 .count = 12, .scale = 1, .picture = true});
    // Little room, nothing to show, the host's own looks
    s.push_back({.name = "too low for frequencies", .size = {200, 50}, .settings = {{"color_mode", 2}}, .count = 8});
    s.push_back({.name = "too narrow for levels", .size = {80, 200}, .settings = {{"color_mode", 2}, {"orientation", 1}}, .count = 8});
    s.push_back({.name = "hardly there", .size = {1, 1}, .settings = {{"color_mode", 2}}, .count = 8});
    s.push_back({.name = "bars hardly there", .size = {90, 22}, .settings = {{"color_mode", 2}, {"draw_mode", 0}, {"orientation", 1}}, .count = 8});
    s.push_back({.name = "nothing yet", .size = wide, .settings = {{"color_mode", 2}}, .count = 0});
    s.push_back({.name = "on glass", .size = wide, .settings = {{"color_mode", 1}, {"glass_background", 1}}, .count = 8, .mouse = jl::Point{30, 30}});
    s.push_back({.name = "in the shell, light", .size = wide, .settings = {{"color_mode", 2}}, .count = 8, .transparent = true, .followsHost = true});
    s.push_back({.name = "in the shell, dark", .size = wide, .settings = {{"color_mode", 1}}, .count = 8, .transparent = true, .followsHost = true, .hostIsDark = true, .picture = true});
    s.push_back({.name = "colors as the system, dark", .size = wide, .settings = {{"bar_color_dark", 0x80FF2040}, {"bg_color_dark", 0xFF808080}}, .count = 8, .hostIsDark = true});
    s.push_back({.name = "mouse over the labels", .size = wide, .settings = {{"color_mode", 1}}, .count = 8, .mouse = jl::Point{100, 10}});
    return s;
}

}
