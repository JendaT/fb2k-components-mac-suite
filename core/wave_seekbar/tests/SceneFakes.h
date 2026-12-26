//
//  SceneFakes.h
//  foo_wave_seekbar_mac
//
//  What a SeekbarScene needs around it: a view of a given size that notes
//  what the scene asks for, no loop DSP, and a log to read.
//

#pragma once

#include "PictureFakes.h"
#include "wave_seekbar/SeekbarScene.h"
#include "wave_seekbar/SeekbarSession.h"

namespace scenefakes {

using namespace jl;
using namespace jl::wave_seekbar;

struct NoDeck final : MixerDeck {
    int letGo = 0;
    bool running() override { return false; }
    uint64_t armSeek(double, const LoopAction *, double) override { return 0; }
    uint64_t act(const LoopAction &) override { return 0; }
    void sync(uint64_t, double) override {}
    LoopStatus status() override { return {}; }
    double playedSinceSeek() override { return NAN; }
    void releaseClock() override {}
    void setLowLatency(const void *, bool) override {}
    void setReserve(const void *, double, double) override {}
    void clearReserve(const void *) override { ++letGo; }
    int outputBufferMs() override { return 100; }
};

struct Lines final : Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

struct FakeHost final : SceneHost {
    Rect view{ 0, 0, 600, 120 };
    double time = 100.0;
    bool night = true, live = false, alt = false;
    int redraws = 0, stored = 0;
    std::vector<double> seeks;
    std::vector<bool> grabs;
    std::vector<Rect> parts;
    SeekbarSession *session = nullptr;          // hears of what matters to a design
    std::vector<MenuItem> menu;
    Point corner;
    std::function<void()> reload = [] {};       // every seekbar reads them again
    std::function<void(const std::function<void(int)> &)> whileOpen = [](const auto &) {};

    Rect bounds() override { return view; }
    double scale() override { return 2.0; }
    Rect aligned(const Rect &r) override {
        const auto snap = [](double v) { return std::round(v * 2) / 2; };
        return { snap(r.x), snap(r.y), snap(r.right()) - snap(r.x), snap(r.bottom()) - snap(r.y) };
    }
    Size pixels(Size s) override { return { s.w * 2, s.h * 2 }; }
    bool resizing() override { return live; }
    bool dark() override { return night; }
    double now() override { return time; }
    void redraw() override { ++redraws; }
    void redrawPart(const Rect &r) override { parts.push_back(r); }
    double playbackTime() override { return NAN; }
    void seek(double seconds) override { seeks.push_back(seconds); }
    void settingsChanged() override { ++stored; reload(); }
    void showMenu(const std::vector<MenuItem> &items, Point at, std::function<void(int)> chosen) override {
        menu = items;
        corner = at;
        whileOpen(chosen);
    }
    void setGrabbing(bool on) override { grabs.push_back(on); }
    bool altHeld() override { return alt; }
    void willSeek(double seconds) override { if (session) session->willSeek(seconds); }
    void mouseAt(std::optional<Point> at) override { if (session) session->mouseAt(at); }
    void coloursChanged() override { if (session) session->coloursChanged(); }
};

}  // namespace scenefakes
