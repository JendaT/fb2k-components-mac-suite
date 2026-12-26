//
//  DesignViewScenario.h
//  foo_wave_seekbar_mac
//
//  A GPU design's view, driven by a script and then at random: a line for each
//  frame it draws and each thing it asks for. fixtures/design-view.txt holds
//  what version 2.3.0's view did.
//

#pragma once

#include <array>
#include <cstdint>
#include <cstdio>
#include <optional>
#include <string>
#include <vector>

namespace designview {

using Colour = std::array<float, 3>;

struct Around {
    double now = 100.0;
    double w = 600.0, h = 80.0, scale = 2.0, hz = 60.0;
    bool resizing = false, shown = true, behind = false, live = true;
};

// What is driven. The view's requests to compile are numbered from 1.
struct Subject {
    virtual ~Subject() = default;
    virtual void design(const std::string &slug, const std::vector<float> &params) = 0;
    virtual void params(const std::vector<float> &params) = 0;
    virtual void features(int which) = 0;           // 0 none, 1 and 2 tracks, 3 an incomplete one
    virtual void duration(double seconds) = 0;
    virtual void reduced(bool on) = 0;
    virtual void position(double seconds, bool playing) = 0;
    virtual void seek(double from, double to) = 0;
    virtual void jump(double to) = 0;
    virtual void mouse(double x, double y) = 0;     // from the bottom left
    virtual void mouseLeft() = 0;
    virtual void colours(Colour background, Colour wave, std::optional<Colour> highlight) = 0;
    virtual void grid(double bpm, double anchor) = 0;
    virtual void compiled(const std::string &slug, bool fine, uint64_t request) = 0;
    virtual void broke(uint64_t request) = 0;       // the drawing, for good
    virtual void tick(double at) = 0;
    virtual void sizeChanged() = 0;
    virtual void screenChanged() = 0;
    virtual void moved() = 0;
    virtual void hiddenChanged(bool shown) = 0;
    virtual void shutdown() = 0;
};

struct Frame {
    bool draws = false;
    uint64_t request = 0;
    double position = 0, duration = 0, dt = 0, sinceSeek = 0, seekFrom = 0;
    bool playing = false;
    float scale = 0, mouseX = 0, mouseY = 0, hover = 0;
    double bpm = 0, anchor = 0;
    Colour background{}, accent{}, hot{};
    bool dark = false;
    std::array<float, 8> params{};
    float band = 0, sample = 0;
};

class Journal {
public:
    std::string lines;
    template <class... A> void add(const char *format, A... values) {
        if constexpr (sizeof...(values) == 0) {
            lines += format;
        } else {
            char line[600];
            std::snprintf(line, sizeof line, format, values...);
            lines += line;
        }
        lines += '\n';
    }
    void frame(const Frame &f) {
        const auto r = [](double v) { return v == 0 ? 0.0 : v; };     // -0 is 0
        if (!f.draws) {
            add("  background %.4g %.4g %.4g for %d", r(f.background[0]), r(f.background[1]), r(f.background[2]), static_cast<int>(f.request));
            return;
        }
        add("  frame for %d: at %.4f of %.4f, step %.5f, seek %.4f ago from %.5f%s, scale %.5f, mouse %.3f %.3f %.4f, grid %g %g", static_cast<int>(f.request),
            r(f.position), f.duration, f.dt, f.sinceSeek, r(f.seekFrom), f.playing ? ", plays" : "", f.scale, r(f.mouseX), r(f.mouseY), f.hover, f.bpm, f.anchor);
        std::string more;
        for (const Colour *c : { &f.background, &f.accent, &f.hot }) {
            char text[80];
            std::snprintf(text, sizeof text, " %.4g %.4g %.4g,", r((*c)[0]), r((*c)[1]), r((*c)[2]));
            more += text;
        }
        for (float p : f.params) {
            char text[30];
            std::snprintf(text, sizeof text, " %g", static_cast<double>(p));
            more += text;
        }
        if (more != _look || f.dark != _dark) add("    looks %s%s", f.dark ? "dark" : "light", more.c_str());
        _look = more;
        _dark = f.dark;
        if (f.band != _band || f.sample != _sample) add("    hears %g %g", static_cast<double>(f.band), static_cast<double>(f.sample));
        _band = f.band;
        _sample = f.sample;
    }

private:
    std::string _look;
    bool _dark = false;
    float _band = 0, _sample = 0;
};

inline const char *const kDesigns[] = { "canyon-sun", "changes", "bar-loom" };

inline void play(Subject &v, Around &a, Journal &j, double seconds, double step = 1.0 / 60.0) {
    for (double end = a.now + seconds; a.now < end; a.now += step) v.tick(a.now + step / 2);
    j.add("  %.3f", a.now);
}

inline void script(Subject &v, Around &a, Journal &j) {
    uint64_t asked = 0;
    const auto design = [&](const char *slug, const std::vector<float> &params) { ++asked; v.design(slug, params); };
    j.add("opened"); v.moved(); play(v, a, j, 0.1);
    j.add("design"); design(kDesigns[0], { 0.5f }); play(v, a, j, 0.05);
    j.add("the same"); v.design(kDesigns[0], { 0.25f });
    j.add("compiled"); v.compiled(kDesigns[0], true, asked); play(v, a, j, 0.05);
    j.add("features"); v.duration(181.0); v.features(1); play(v, a, j, 0.08);
    j.add("plays"); v.position(3.0, true); play(v, a, j, 0.2);
    j.add("a check"); v.position(3.25, true); play(v, a, j, 0.1);
    j.add("far off"); v.position(9.0, true); play(v, a, j, 0.05);
    j.add("seek"); v.seek(9.0, 60.0); play(v, a, j, 0.05);
    j.add("told again, and an old position"); v.seek(9.0, 60.05); v.position(9.1, true); play(v, a, j, 0.05);
    j.add("mouse"); v.mouse(30.0, 20.0); play(v, a, j, 0.1); v.mouse(300.5, 79.0); play(v, a, j, 0.05); v.mouseLeft(); play(v, a, j, 0.1);
    j.add("another size"); a.w = 700.0; v.sizeChanged(); play(v, a, j, 0.05); a.w = 720.0; a.resizing = true; v.sizeChanged(); play(v, a, j, 0.2);
    a.resizing = false; v.sizeChanged(); play(v, a, j, 0.2);
    j.add("normal quality"); v.reduced(true); play(v, a, j, 0.2);
    j.add("a design in device pixels"); design("bar-loom", {}); play(v, a, j, 0.04); v.compiled("bar-loom", true, asked); play(v, a, j, 0.1);
    j.add("high quality"); v.reduced(false); play(v, a, j, 0.05);
    j.add("huge"); a.w = 5000.0; a.h = 2000.0; v.sizeChanged(); play(v, a, j, 0.15); a.w = 9000.0; a.h = 100.0; v.sizeChanged(); play(v, a, j, 0.15);
    j.add("tiny"); a.w = 20.0; a.h = 80.0; v.sizeChanged(); play(v, a, j, 0.15); a.w = 600.0; v.sizeChanged(); play(v, a, j, 0.15);
    j.add("pauses"); v.position(61.0, false); play(v, a, j, 3.3, 0.1);
    j.add("params"); v.params({ 0.75f, 1.0f, 2.0f }); play(v, a, j, 0.05); v.params({ 0.75f, 1.0f, 2.0f });
    j.add("colours"); v.colours({ { 0.9f, 0.9f, 0.8f } }, { { 0.1f, 0.2f, 0.3f } }, std::nullopt); play(v, a, j, 0.03);
    v.colours({ { 0.01f, 0.02f, 0.03f } }, { { 0.1f, 0.2f, 0.3f } }, Colour{ { 1.0f, 0.0f, 0.5f } }); play(v, a, j, 0.03);
    j.add("grid"); v.grid(128.0, 0.25); play(v, a, j, 0.03);
    j.add("screens");
    for (double hz : { 120.0, 75.0, 144.0, 50.0, 30.0, 0.0 }) { a.hz = hz; v.screenChanged(); v.reduced(true); v.reduced(false); }
    a.hz = 60.0; v.screenChanged(); play(v, a, j, 0.05);
    j.add("behind"); v.position(70.0, true); a.behind = true; play(v, a, j, 0.1); a.behind = false; play(v, a, j, 0.05);
    j.add("hidden"); a.shown = false; v.hiddenChanged(false); play(v, a, j, 2.0, 0.5); a.shown = true; v.hiddenChanged(true); play(v, a, j, 0.05);
    j.add("covered"); a.shown = false; play(v, a, j, 0.1); a.shown = true; v.screenChanged(); play(v, a, j, 0.1); v.moved(); play(v, a, j, 0.05);
    j.add("no features"); v.features(3); play(v, a, j, 0.05); v.features(2); play(v, a, j, 0.05);
    j.add("it breaks"); v.broke(asked); play(v, a, j, 0.05); v.broke(asked); v.position(80.0, true);
    j.add("chosen again"); design("bar-loom", {}); v.compiled("bar-loom", true, asked - 1); v.compiled("bar-loom", true, asked); play(v, a, j, 0.05);
    j.add("one that doesn't compile, and the old one breaks"); design(kDesigns[1], {}); v.broke(asked - 1); play(v, a, j, 0.05);
    v.compiled(kDesigns[1], false, asked); play(v, a, j, 0.05);
    j.add("at random"); design(kDesigns[0], {}); v.compiled(kDesigns[0], true, asked);

    uint64_t state = 12345;
    const auto next = [&](uint32_t below) {
        state = state * 6364136223846793005u + 1442695040888963407u;
        return static_cast<uint32_t>((state >> 33) % below);
    };
    const auto part = [&](double most) { return next(4096) / 4096.0 * most; };
    std::string slug = kDesigns[0], drawn = slug;
    bool compiling = false, playing = true;
    double at = 20.0;
    for (int i = 0; i < 1500; ++i) {
        const uint32_t what = next(30);
        j.add("%d", static_cast<int>(what));
        switch (what) {
            case 0: { const std::string wanted = kDesigns[next(3)]; if (wanted != slug) { ++asked; compiling = true; } slug = wanted; v.design(slug, { static_cast<float>(part(1)) }); break; }
            case 1: case 2: if (compiling) { compiling = false; const bool fine = next(8) != 0; v.compiled(slug, fine, asked); if (!fine) slug = "none"; } break;
            case 3: v.params({ static_cast<float>(part(2)), static_cast<float>(part(2)) }); break;
            case 4: v.features(static_cast<int>(next(4))); break;
            case 5: v.duration(next(4) ? 100.0 + part(100) : 0.0); break;
            case 6: v.reduced(next(2) != 0); break;
            case 7: case 8: case 9: case 10: playing = next(5) != 0; at += part(0.5); v.position(at, playing); break;
            case 11: { const double to = part(100); v.seek(at, to); if (next(2)) v.position(at, playing); at = to; if (next(2)) v.seek(at, to + part(0.2)); break; }
            case 12: at = part(100); v.jump(at); break;
            case 13: { const double x = part(a.w), y = part(a.h); v.mouse(x, y); break; }
            case 14: v.mouseLeft(); break;
            case 15: {
                const Colour background{ { static_cast<float>(part(1)), static_cast<float>(part(0.3)), 0.0f } }, wave{ { 0.0f, static_cast<float>(part(1)), 1.0f } };
                std::optional<Colour> highlight;
                if (!next(2)) highlight = Colour{ { static_cast<float>(part(1)), 1.0f, 0.0f } };
                v.colours(background, wave, highlight);
                break;
            }
            case 16: { const double bpm = next(2) ? 0.0 : 60.0 + next(100), anchor = part(1); v.grid(bpm, anchor); break; }
            case 17: a.w = 20.0 + next(1500); a.h = 5.0 + next(300); v.sizeChanged(); break;
            case 18: a.scale = 1.0 + next(3); v.sizeChanged(); break;
            case 19: a.resizing = next(3) == 0; v.sizeChanged(); break;
            case 20: a.hz = std::array{ 60.0, 120.0, 75.0, 144.0, 50.0, 24.0 }[next(6)]; v.screenChanged(); break;
            case 21: a.shown = next(3) != 0; v.hiddenChanged(a.shown); break;
            case 22: a.behind = next(3) == 0; break;
            case 23: a.live = next(2) != 0; break;
            case 24: if (next(6) == 0) { v.broke(asked); slug = "none"; compiling = false; } break;
            case 25: v.moved(); break;
            default: break;
        }
        for (uint32_t n = next(9); n > 0; --n) {
            a.now += next(10) == 0 ? part(1.0) : 0.012 + part(0.01);
            v.tick(a.now);
        }
    }
    j.add("the end"); v.shutdown(); a.shown = true; v.sizeChanged(); v.design("bar-loom", {}); play(v, a, j, 0.05);
}

}  // namespace designview
