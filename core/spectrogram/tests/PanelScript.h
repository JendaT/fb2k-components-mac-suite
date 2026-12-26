#pragma once
#include "common/Codec.h"
#include "common/Colour.h"
#include "common/Geometry.h"
#include "common/Input.h"
#include "common/Numbers.h"
#include "spectrogram/SpectrogramSettings.h"
#include <cmath>
#include <cstdint>
#include <map>
#include <string>
#include <utility>
#include <vector>

// What the tests do with a panel: with the model alone, and on the Mac with the real view. What it lays out, draws and
// answers is written down line by line and compared with the recorded text (fixtures/layout.txt, fixtures/panel.txt, fixtures/scale.txt).
// A Panel is made from a PanelSetup and has:
//   layout() draw() tiles()                       write lines
//   colours()                                     what the panel sets outside its drawing, as text
//   rows() append(levels, rows) flush(phase) clear() resize(size) store(key, value) fullScreen(on)
//   scale(x)                                      the window comes to a screen with x pixels per point
//   press(at, modifiers, clicks) drag(at) release()   what came of it, as text
JL_COMPONENT_BEGIN(spectrogram)
namespace script {

inline std::string notes;
inline double now = 1000;                                          // host time in seconds
inline bool hostDark = false;                                      // foobar2000's appearance

inline void note(const std::string& line) { notes += line + "\n"; }
inline std::string four(double v) { return num::fixed(v, 4); }
inline std::string brief(double v) { return num::significant(v, 6); }
inline std::string four(const Rect& r) { return four(r.x) + " " + four(r.y) + " " + four(r.w) + " " + four(r.h); }
inline std::string argb(const Colour& c) { return num::hex(Argb::from(toDisplayP3(c)).value, 8); }
inline std::string rgb(const Colour& c) { return argb(c).substr(2); }

// Every text is this large, so that no font of the system decides a place.
inline Size textSize(std::size_t characters, double fontSize) { return {static_cast<double>(characters) * fontSize * 0.61, fontSize * 1.19}; }

inline void noteLine(Point a, Point b) { note("  line " + four(a.x) + " " + four(a.y) + " to " + four(b.x) + " " + four(b.y)); }
inline void noteText(const std::string& text, Point at, double size, const Colour& c) {
    note("  text \"" + text + "\" at " + four(at.x) + " " + four(at.y) + " size " + brief(size) + " " + rgb(c));
}
inline void noteReadout(const std::string& text, Point at) { note("  readout \"" + text + "\" at " + four(at.x) + " " + four(at.y)); }
inline void noteBox(const Rect& r, double radius) { note("  box " + four(r) + " radius " + brief(radius)); }
inline void noteBar(const Rect& r, double angle, std::size_t colours, const Colour& low, const Colour& high) {
    note("  bar " + four(r) + " angle " + brief(angle) + ", " + std::to_string(colours) + " colors " + rgb(low) + " to " + rgb(high));
}
inline void noteLayout(const Rect& plot, std::int64_t rows, bool axis, bool legend) {
    note("  plot " + four(plot) + " rows " + std::to_string(rows) + " axis " + std::to_string(axis) + " legend " + std::to_string(legend));
}
inline void noteTiles(std::int64_t columns, std::size_t tiles) { note("  columns " + std::to_string(columns) + " tiles " + std::to_string(tiles)); }
inline void noteTile(std::int64_t start, const Rect& frame, int width, int height, ByteView pixels) {
    Fnv1a64 hash;
    hash.add(pixels);
    note("  tile from " + std::to_string(start) + " frame " + four(frame) + " image " + std::to_string(width) + "x" + std::to_string(height) + " " + num::hex(hash.state, 16));
}

struct Setting { const char* key; std::int64_t value; };
struct PanelSetup {
    Size size;
    double scale = 1;
    std::vector<Setting> settings;                                 // keys without "foo_jl_spectrogram."
    bool transparent = false, ignoresColourMode = false;
};
inline std::map<std::string, std::int64_t> stored(const std::vector<Setting>& settings) {
    std::map<std::string, std::int64_t> out;
    for (const Setting& s : settings) out[std::string("foo_jl_spectrogram.") + s.key] = s.value;
    return out;
}
inline PanelSetup setup(Size size, double scale, const std::vector<Setting>& settings) {
    PanelSetup s{size, scale, {{"color_mode", config::ColorModeDark}}};   // not the system's appearance
    std::string title;
    for (const Setting& one : settings) {
        s.settings.push_back(one);
        title += std::string(" ") + one.key + "=" + std::to_string(one.value);
    }
    note(brief(size.w) + "x" + brief(size.h) + " at " + brief(scale) + "x" + title);
    return s;
}

template <class Panel> void overlays() {
    for (int orientation : {0, 1}) {
        for (int scale : {0, 1, 2}) {
            for (Size size : {Size{640, 360}, Size{281.5, 900.25}}) {
                Panel panel(setup(size, 2, {{"orientation", orientation}, {"freq_scale", scale}}));
                panel.layout();
                panel.draw();
            }
        }
        const std::vector<std::vector<Setting>> others = {
            {{"freq_font_size", 16}, {"db_font_size", 8}},
            {{"min_hz", 100}, {"max_hz", 1500}, {"freq_scale", 2}},
            {{"min_hz", 200}, {"max_hz", 210}},                       // kept 100 Hz apart
            {{"top_db", -13}, {"range_db", 120}, {"color_mode", 1}},
            {{"range_db", 3}, {"grid_opacity", 0}},
            {{"show_freq_axis", 0}, {"colormap", 20}},
            {{"show_legend", 0}, {"colormap", 6}, {"color_mode", 1}},
            {{"freq_font_size", 99}, {"db_font_size", 1}, {"colormap", -1}},
        };
        for (std::vector<Setting> settings : others) {
            settings.insert(settings.begin(), {"orientation", orientation});
            Panel panel(setup({500, 300}, 1, settings));
            panel.layout();
            panel.draw();
        }
        // Around the sizes below which the labels and the legend go
        for (Size size : {Size{119, 200}, Size{120, 80}, Size{199, 79}, Size{200, 59}, Size{200, 60}, Size{279, 200},
                          Size{280, 60}, Size{10, 10}, Size{0, 0}}) {
            Panel(setup(size, 2, {{"orientation", orientation}})).layout();
        }
        // The readout: each corner, outside the plot, and low, middle and high frequencies
        for (Point p : {Point{2, 3}, Point{498, 297}, Point{3, 297}, Point{497, 2}, Point{250, 150}, Point{-20, -20}, Point{600, 400}}) {
            Panel panel(setup({500, 300}, 1, {{"orientation", orientation}, {"grid_opacity", 0}, {"show_freq_axis", 0}, {"show_legend", 0}}));
            note("  held at " + brief(p.x) + " " + brief(p.y));
            panel.press(p, 0, 1);
            panel.draw();
        }
    }
    Panel full(setup({640, 360}, 2, {{"orientation", 1}, {"full_screen_orientation", 0}}));
    full.fullScreen(true);
    note("  full screen");
    full.layout();
}

template <class Panel> void appendColumns(Panel& panel, int rows, int from, int to) {
    std::vector<float> levels(static_cast<std::size_t>(rows));
    for (int column = from; column < to; ++column) {
        for (int r = 0; r < rows; ++r) levels[static_cast<std::size_t>(r)] = static_cast<float>((r * 7 + column * 13) % 101) / 100.0f;
        panel.append(levels.data(), rows);
    }
}

template <class Panel> void scrolling() {
    for (int orientation : {0, 1}) {
        for (int reverse : {0, 1}) {
            for (double scale : {1.0, 2.0}) {
                Panel panel(setup({60, 40}, scale, {{"orientation", orientation}, {"reverse_scroll", reverse}, {"show_freq_axis", 0}, {"show_legend", 0}}));
                const int rows = panel.rows();
                note("  rows " + std::to_string(rows));
                int from = 0;
                for (int column : {0, 40, 170}) {
                    appendColumns(panel, rows, from, column + 1);
                    from = column + 1;
                    panel.flush(column / 200.0);
                    panel.tiles();
                }
                panel.clear();
                panel.tiles();
            }
        }
    }
}

// fixtures/layout.txt
template <class Panel> std::string layoutScript() {
    notes.clear();
    now = 1000;
    hostDark = false;
    overlays<Panel>();
    scrolling<Panel>();
    return std::exchange(notes, {});
}

template <class Panel> void colours() {
    for (int mode : {0, 1, 2, 3}) {
        for (bool dark : {false, true}) {
            for (bool ignores : {false, true}) {
                hostDark = dark;
                PanelSetup s = setup({300, 200}, 1, {{"color_mode", mode}, {"bg_color_light", 0x80E0D0C0}, {"bg_color_dark", 0xC0102030}});
                s.ignoresColourMode = ignores;
                Panel panel(s);
                note(std::string("  in a ") + (dark ? "dark" : "light") + " foobar2000" + (ignores ? ", the shell's: " : ": ") + panel.colours());
                panel.draw();
            }
        }
    }
    hostDark = false;
    PanelSetup transparent = setup({300, 200}, 1, {{"show_freq_axis", 0}});
    transparent.transparent = true;
    note("  transparent: " + Panel(transparent).colours());
    // The floor and the ends of the maps; from 23 on there is none
    for (int map : {-2, -1, 0, 6, 8, 9, 22, 23, 99}) note("  " + Panel(setup({300, 200}, 1, {{"colormap", map}})).colours());
    // Labels turn from white to black with the background
    for (std::int64_t background : {0xFF7F7F7FLL, 0xFF808080LL, 0xFF00B200LL, 0xFF00B300LL, 0x00FFFFFFLL}) {
        Panel(setup({300, 200}, 1, {{"bg_color_dark", background}, {"grid_opacity", 0}, {"show_legend", 0}, {"max_hz", 200}})).draw();
    }
}

template <class Panel> void oddAxes() {
    const std::vector<std::vector<Setting>> all = {
        {{"min_hz", 0}},                                           // on the logarithmic scale no place is a number
        {{"min_hz", 0}, {"freq_scale", 1}},
        {{"min_hz", 0}, {"freq_scale", 2}},
        {{"min_hz", 1}, {"max_hz", 200000}},
        {{"min_hz", 430}, {"max_hz", 1234}},
        {{"min_hz", 0}, {"max_hz", 192000}, {"freq_scale", 2}},
        {{"range_db", 1000}, {"top_db", 40}},
        {{"grid_opacity", -5}},
        {{"grid_opacity", 400}, {"show_freq_axis", 0}},
    };
    for (int orientation : {0, 1}) {
        for (std::vector<Setting> settings : all) {
            settings.insert(settings.begin(), {"orientation", orientation});
            Panel panel(setup({400, 240}, 2, settings));
            panel.layout();
            panel.press({40, 60}, 0, 1);
            panel.draw();
        }
    }
    // Across the axis: every number of digits, and the notes
    for (int scale : {0, 2}) {
        Panel panel(setup({800, 100}, 1, {{"orientation", 0}, {"freq_scale", scale}, {"min_hz", 5}, {"max_hz", 24000}, {"grid_opacity", 0}, {"show_freq_axis", 0}, {"show_legend", 0}}));
        for (int x = 0; x <= 800; x += 16) {
            panel.press({static_cast<double>(x), 50}, 0, 1);
            panel.draw();
        }
    }
}

template <class Panel> void mouse() {
    Panel panel(setup({300, 200}, 1, {{"grid_opacity", 0}, {"show_freq_axis", 0}, {"show_legend", 0}}));
    const auto shown = [&](const std::string& what, const std::string& answer) {
        note("  " + what + ":" + answer);
        panel.draw();
    };
    shown("drag without a press", panel.drag({10, 10}));
    shown("release without a press", panel.release());
    shown("press", panel.press({100, 50}, 0, 1));
    shown("drag", panel.drag({120, 60}));
    shown("drag outside", panel.drag({-120, 600}));
    shown("release", panel.release());
    shown("drag after it", panel.drag({120, 60}));
    shown("press with Shift", panel.press({100, 50}, ModShift, 1));
    shown("second click", panel.press({100, 50}, 0, 2));
    shown("its release", panel.release());
    shown("third click", panel.press({100, 50}, 0, 3));
    shown("press with Control while held", panel.press({30, 40}, ModMacControl, 1));
    shown("release", panel.release());
    shown("press with Control", panel.press({30, 40}, ModMacControl, 1));
    shown("two with Control", panel.press({30, 40}, ModMacControl | ModShift, 2));
}

template <class Panel> void resizing() {
    for (int orientation : {0, 1}) {
        Panel panel(setup({100, 100}, 2, {{"orientation", orientation}, {"show_freq_axis", 0}, {"show_legend", 0}}));
        const auto shown = [&](const std::string& what) { note("  " + what + ": rows " + std::to_string(panel.rows())); };
        shown("new");
        appendColumns(panel, panel.rows(), 0, 90);
        panel.flush(0.25);
        panel.tiles();
        panel.resize({80, 70});
        shown("resized");
        panel.tiles();                                             // stretched, and those outside are gone
        now += 0.2;
        panel.resize({90, 60});
        now += 0.2;
        shown("0.2 s after the second step");
        now += 0.0625;
        shown("0.26 s after it");
        panel.resize({90, 60});                                    // the same size is no step
        appendColumns(panel, panel.rows(), 90, 95);                // another height starts a tile
        panel.flush(0.5);
        panel.tiles();
        panel.resize({0, 0});
        panel.tiles();
        now += 1;
        shown("empty");
        panel.append(nullptr, 0);
        panel.flush(0);
        panel.tiles();
    }
}

template <class Panel> void changes() {
    Panel panel(setup({100, 60}, 1, {{"show_freq_axis", 0}, {"show_legend", 0}}));
    int column = 0;
    const auto change = [&](const char* key, std::int64_t value) {
        appendColumns(panel, 60, column, column + 40);
        column += 40;
        panel.flush(0);
        panel.store(key, value);
        note(std::string("  ") + key + "=" + std::to_string(value));
        panel.layout();
        panel.tiles();
    };
    change("colormap", 3);                                         // the picture stays, new columns take the new map
    change("min_hz", 20);
    change("min_hz", 21);
    change("max_hz", 121);
    change("max_hz", 100);                                         // still 121
    change("freq_scale", 2);
    change("reverse_scroll", 1);
    change("orientation", 0);
    change("show_freq_axis", 1);
    change("bg_color_dark", 0xFF000000);
    panel.fullScreen(true);
    panel.tiles();
    change("full_screen_orientation", 1);
    panel.fullScreen(false);
    panel.tiles();
}

template <class Panel> void levels() {
    Panel panel(setup({8, 9}, 1, {{"show_freq_axis", 0}, {"show_legend", 0}}));
    const float column[] = {0.0f, 1.0f, 0.5f / 255.0f, 254.49f / 255.0f, -0.4f, 1.7f, 0.25f, 0.5f, -7.0f};
    panel.append(column, 9);
    panel.flush(0);
    panel.tiles();
}

// fixtures/panel.txt
template <class Panel> std::string panelScript() {
    notes.clear();
    now = 1000;
    colours<Panel>();
    oddAxes<Panel>();
    mouse<Panel>();
    resizing<Panel>();
    changes<Panel>();
    levels<Panel>();
    return std::exchange(notes, {});
}

template <class Panel> void screens() {
    for (int orientation : {0, 1}) {
        Panel panel(setup({60, 40}, 1, {{"orientation", orientation}, {"show_freq_axis", 0}, {"show_legend", 0}}));
        for (double scale : {2.0, 2.0, 1.0}) {                     // the second one has the same density, but its own colours
            appendColumns(panel, panel.rows(), 0, 40);
            panel.flush(0.5);
            panel.tiles();
            panel.scale(scale);
            note("  to a screen of " + brief(scale) + "x");
            panel.layout();
            panel.tiles();
            note("  rows " + std::to_string(panel.rows()));
            now += 1;
            note("  rows a second later " + std::to_string(panel.rows()));
        }
        appendColumns(panel, panel.rows(), 0, 3);
        panel.flush(0);
        panel.tiles();
    }
}

// fixtures/scale.txt
template <class Panel> std::string scaleScript() {
    notes.clear();
    now = 1000;
    screens<Panel>();
    return std::exchange(notes, {});
}

} // namespace script
JL_COMPONENT_END
