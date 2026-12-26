//
//  PictureFakes.h
//  foo_wave_seekbar_mac
//
//  A canvas and a painter that only note what they are asked to draw, and a
//  short track with levels that are easy to tell apart.
//

#pragma once

#include "TestSupport.h"
#include "common/tests/Fakes.h"
#include "wave_seekbar/SeekbarPainter.h"
#include "wave_seekbar/WaveformData.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <string>
#include <vector>

namespace picturefakes {

using namespace jl::wave_seekbar;

inline double hexOf(const jl::Paint &p) {
    const jl::Colour *c = std::get_if<jl::Colour>(&p.source);
    if (!c) return -1.0;
    const auto byte = [](double v) { return std::round(v * 255.0); };
    return byte(c->value.r) * 65536.0 + byte(c->value.g) * 256.0 + byte(c->value.b);
}
inline double alphaOf(const jl::Paint &p) {
    const jl::Colour *c = std::get_if<jl::Colour>(&p.source);
    return c ? c->value.a * p.alpha : p.alpha;
}

// Places are the view's: offsets are added
struct FakeCanvas final : jl::Canvas {
    struct Mark {
        jl::Shape shape;
        jl::Paint paint;
        jl::Stroke stroke;
        bool filled = false;
        std::size_t order = 0;
    };
    struct Text {
        std::string text;
        jl::Point at;
        jl::Font font;
        jl::Paint paint;
        std::size_t order = 0;
    };
    std::vector<Mark> marks;
    std::vector<Text> texts;
    std::vector<jl::Rect> clips;
    int open = 0;
    std::size_t order = 0;

    void fill(const jl::Shape &s, const jl::Paint &p, const jl::Shadow *) override { marks.push_back({ s, p, {}, true, order++ }); }
    void stroke(const jl::Shape &s, const jl::Paint &p, const jl::Stroke &how, const jl::Shadow *) override {
        marks.push_back({ s, p, how, false, order++ });
    }
    void gradient(const jl::Gradient &) override { ++order; }
    void text(std::string_view s, jl::Point corner, const jl::Font &font, const jl::Paint &p) override {
        texts.push_back({ std::string(s), corner, font, p, order++ });
    }
    void pushClip(const jl::Shape &s) override { clips.push_back(s.rect); ++open; }
    void pushOffset(jl::Point) override { ++open; }
    void pop() override { --open; }

    const Text *find(std::string_view text) const {
        const auto it = std::ranges::find(texts, text, &Text::text);
        return it == texts.end() ? nullptr : &*it;
    }
    std::string words() const {
        std::string out;
        for (const Text &t : texts) out += t.text + "|";
        return out;
    }
    std::vector<jl::Rect> fills(double rgb) const {
        std::vector<jl::Rect> out;
        for (const Mark &m : marks) if (m.filled && hexOf(m.paint) == rgb) out.push_back(m.shape.rect);
        return out;
    }
};

struct FakePainter final : SeekbarPainter {
    struct Sink final : MaskSink {
        int fills = 0, strokes = 0, points = 0;
        double low = INFINITY, high = -INFINITY;
        void moveTo(double, double y) override { point(y); }
        void lineTo(double, double y) override { point(y); }
        void close() override {}
        void fill() override { ++fills; }
        void stroke() override { ++strokes; }
        void drop() override {}
        void point(double y) { ++points; low = std::min(low, y); high = std::max(high, y); }
    };
    std::array<Sink, 3> masks;
    Sink sink;
    int masksMade = 0, picturesMade = 0, drawn = 0, crackImages = 0;
    bool noMemory = false, smooth = false;
    std::size_t width = 0, height = 0;
    std::vector<PictureLayer> layers;
    jl::Rect picture;

    std::vector<DimStep> steps;
    jl::Colour background, wave;
    std::vector<std::vector<jl::Gradient>> glows;
    std::vector<bool> glowScreens;
    std::vector<std::vector<DotBatch>> dotted;
    std::vector<HeatRow> rows;
    jl::Rect wall;
    std::vector<ScorchPlan> scorched;
    std::vector<LinePass> passes;
    std::vector<jl::Point> line;
    std::vector<std::vector<ColouredText>> texts;
    std::vector<jl::Point> textsAt;
    std::vector<jl::Rect> ticks;
    jl::Colour tickColour;
    std::optional<jl::Size> icon = jl::Size{ 13, 13 };
    int cogs = 0;

    MaskSink *beginMask(std::size_t w, std::size_t h, double, bool) override {
        if (noMemory) return nullptr;
        width = w;
        height = h;
        sink = {};
        return &sink;
    }
    bool endMask(int slot) override { masks[static_cast<std::size_t>(slot)] = sink; ++masksMade; return true; }
    void dropMasks() override {}
    bool makePicture(std::size_t, std::size_t, const std::vector<PictureLayer> &l) override { layers = l; ++picturesMade; return true; }
    void dropPicture() override {}
    void drawPicture(const jl::Rect &r, bool s) override { picture = r; smooth = s; ++drawn; }

    void dim(const std::vector<DimStep> &s, const jl::Colour &b, const jl::Colour &w) override { steps = s; background = b; wave = w; }
    void glow(const jl::Rect &, const std::vector<jl::Gradient> &l, bool screen) override { glows.push_back(l); glowScreens.push_back(screen); }
    void dots(const std::vector<DotBatch> &b, const jl::Rect *, bool) override { dotted.push_back(b); }
    void fireRow(const HeatRow &r, const jl::Rect &) override { rows.push_back(r); }
    void fireWall(const std::uint8_t *, int, int, const jl::Rect &r, const jl::Rect &) override { wall = r; }
    void setCrackImages(const CrackImages &) override { ++crackImages; }
    void scorch(const ScorchPlan &p) override { scorched.push_back(p); }
    void jaggedLine(const std::vector<jl::Point> &l, const std::vector<LinePass> &p, double) override { line = l; passes = p; }

    void text(const std::vector<ColouredText> &l, jl::Point at, const jl::Font &) override { texts.push_back(l); textsAt.push_back(at); }
    void fillEach(const std::vector<jl::Rect> &r, const jl::Colour &c) override { ticks = r; tickColour = c; }

    std::optional<jl::Size> cogSize(double) override { return icon; }
    void cog(double, jl::Point, const jl::Colour &) override { ++cogs; }
    jl::Colour accentOnDark() override { return { { 0, 0, 1, 1 }, jl::ColourSpace::DisplayP3 }; }
};

// Forty seconds, L at half and R at a quarter of full scale
inline WaveformData track(int channels = 2) {
    WaveformData d;
    d.channelCount = static_cast<std::uint32_t>(channels);
    d.sampleRate = 8000;
    d.duration = 40.0;
    d.blockFrames = 80;
    d.hopFrames = 800;
    for (int ch = 0; ch < channels; ++ch) {
        const float level = ch == 0 ? 0.5f : 0.25f;
        d.blockMin[ch].assign(4000, -level);
        d.blockMax[ch].assign(4000, level);
        d.blockRms[ch].assign(4000, level / 2);
        d.hopKms[ch].assign(400, 0.01f);
        d.hopMs[ch].assign(400, 0.01f);
    }
    d.hopKmsSum.assign(400, 0.02f);
    if (channels == 2) d.hopLR.assign(400, 0.005f);
    for (auto &band : d.hopBand) band.assign(400, 0.01f);
    d.summary = { -12.4f, 5.9f, 0.4f, 0.0f, 2 };
    d.clipRunFrames = { 80000, 80001, 160000 };     // at 10, 10 and 20 s
    return d;
}

}  // namespace picturefakes
