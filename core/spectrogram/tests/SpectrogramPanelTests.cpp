//
//  SpectrogramPanelTests.cpp
//
//  The panel without a window: the text recorded from the Mac's view (see
//  PanelScript.h), and what that text doesn't tell of the drawing.
//

#define _CRT_SECURE_NO_WARNINGS   // getenv in Recorded.h
#include "spectrogram/SpectrogramPanel.h"
#include "spectrogram/tests/NotingCanvas.h"
#include "spectrogram/tests/Recorded.h"

using namespace jl;
using namespace jl::spectrogram;

namespace {

// As the script's rule has it.
class ScriptMeasurer final : public TextMeasurer {
public:
    TextMetrics measure(std::string_view text, const Font& font) override {
        const Size s = script::textSize(text.size(), font.size);   // no other text than ASCII
        return {.width = s.w, .height = s.h};
    }
    TextSpan span(std::string_view, const Font&, std::size_t, std::size_t) override { std::abort(); }
    std::string truncated(std::string_view, const Font&, double) override { std::abort(); }
    double wrappedHeight(std::string_view, const Font&, double, int) override { std::abort(); }
};

class ModelPanel {
public:
    explicit ModelPanel(const script::PanelSetup& s) : size_(s.size), scale_(s.scale) {
        for (const auto& [key, value] : script::stored(s.settings)) store_->setInt(key, value);
        panel_.transparent = s.transparent;
        panel_.ignoresColourMode = s.ignoresColourMode;
        reload();
    }
    void layout() { script::noteLayout(panel_.layout().plot, panel_.wantedRows(), panel_.layout().axis, panel_.layout().legend); }
    void draw() {
        script::NotingCanvas canvas;
        panel_.draw(canvas, script::hostDark);
    }
    void tiles() {
        const auto& tiles = panel_.strip().tiles();
        script::noteTiles(panel_.strip().columns(), tiles.size());
        for (const ColumnStrip::Tile& tile : tiles) {
            const Image& image = images_.at(tile.id);
            script::noteTile(tile.start, panel_.place(tile, scale_), image.width, image.height,
                             {reinterpret_cast<const std::uint8_t*>(image.pixels.data()), image.pixels.size() * 4});
        }
    }
    std::string colours() {
        const std::optional<bool> dark = panel_.pinnedToDark();
        const std::optional<Colour> background = panel_.background(script::hostDark);
        return std::string("appearance ") + (dark ? *dark ? "dark" : "light" : "inherited") + " background "
            + (background ? script::argb(*background) : "none") + " floor " + script::argb(panel_.floor());
    }
    int rows() { return panel_.rows(script::now); }
    void append(const float* levels, int rows) { panel_.strip().append(levels, rows, panel_.lut()); }
    void flush(double phase) {
        panel_.strip().setPhase(phase);
        panel_.dropPassed(scale_);
        for (const ColumnStrip::Tile& tile : panel_.strip().tiles()) {
            if (!tile.changed) continue;
            Image image{panel_.strip().imageWidth(tile), panel_.strip().imageHeight(tile), {}};
            image.pixels.resize(static_cast<std::size_t>(image.width * image.height));
            panel_.strip().writeImage(tile, image.pixels.data());
            images_[tile.id] = std::move(image);
        }
        panel_.strip().uploaded();
    }
    void clear() { panel_.strip().clear(); }
    void resize(Size s) {
        size_ = s;
        panel_.layout(size_, scale_, script::now);
    }
    void store(const char* key, std::int64_t value) {
        store_->setInt(std::string("foo_jl_spectrogram.") + key, value);
        reload();
    }
    void fullScreen(bool on) {
        panel_.fullScreen = on;
        reload();
    }
    void scale(double x) {
        clear();
        scale_ = x;
        panel_.layout(size_, scale_, script::now);
    }
    std::string press(Point at, unsigned modifiers, int clicks) {
        switch (panel_.press({at, modifiers, clicks, (modifiers & ModMacControl) != 0})) {
            case SpectrogramPanel::Pressed::Menu: return " menu at " + script::brief(at.x) + " " + script::brief(at.y);
            case SpectrogramPanel::Pressed::FullScreen: return " redraw full screen";
            case SpectrogramPanel::Pressed::Readout: break;
        }
        return " redraw";
    }
    std::string drag(Point at) { return panel_.drag(at) ? " redraw" : ""; }
    std::string release() { return panel_.release() ? " redraw" : ""; }

private:
    struct Image { int width, height; std::vector<std::uint32_t> pixels; };

    void reload() {
        panel_.reload(*store_);
        panel_.layout(size_, scale_, script::now);
    }

    std::shared_ptr<SettingsStore> store_ = makeMemorySettings();
    SpectrogramPanel panel_{std::make_shared<ScriptMeasurer>()};
    Size size_;
    double scale_;
    std::map<std::uint64_t, Image> images_;
};

// Keeps every call as it came.
struct Recorder final : Canvas {
    struct Call { Shape shape; Paint paint; Stroke how; Font font; std::string text; };
    std::vector<Call> strokes, fills, texts;
    std::vector<Gradient> gradients;
    int open = 0;
    void fill(const Shape& s, const Paint& p, const Shadow* shadow) override { fills.push_back({s, p, {}, {}, {}}); CHECK(!shadow); }
    void stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow* shadow) override { strokes.push_back({s, p, how, {}, {}}); CHECK(!shadow); }
    void gradient(const Gradient& g) override { gradients.push_back(g); CHECK_EQ(open, 1); }
    void text(std::string_view s, Point, const Font& f, const Paint& p) override { texts.push_back({{}, p, {}, f, std::string(s)}); }
    void pushClip(const Shape&) override { ++open; }
    void pushOffset(Point) override { ++open; }
    void pop() override { --open; }
};

double alphaOf(const Paint& p) { return std::get<Colour>(p.source).value.a * p.alpha; }

struct Drawn {
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    SpectrogramPanel panel{std::make_shared<ScriptMeasurer>()};
    Recorder canvas;
    explicit Drawn(const std::vector<script::Setting>& settings, bool held = false) {
        for (const auto& [key, value] : script::stored(settings)) store->setInt(key, value);
        panel.reload(*store);
        panel.layout({400, 240}, 1, 0);
        if (held) panel.press({{50, 50}, 0, 1, false});
        panel.draw(canvas, true);
        CHECK_EQ(canvas.open, 0);
    }
};

} // namespace

TEST(layoutIsTheRecordedOne) { checkRecorded(JL_FIXTURES "/layout.txt", script::layoutScript<ModelPanel>()); }
TEST(thePanelDoesWhatIsRecorded) { checkRecorded(JL_FIXTURES "/panel.txt", script::panelScript<ModelPanel>()); }
TEST(anotherScreenStartsThePictureAnew) { checkRecorded(JL_FIXTURES "/scale.txt", script::scaleScript<ModelPanel>()); }

TEST(gridlinesAreAsStrongAsTheSettingSays) {
    // The opacity replaces the stored colour's own.
    for (const auto& [stored, alpha] : std::map<int, double>{{1, 0.01}, {15, 0.15}, {100, 1}, {400, 1}}) {
        const Drawn d({{"grid_opacity", stored}, {"grid_color_dark", 0x20112233}});
        CHECK(!d.canvas.strokes.empty());
        for (const Recorder::Call& c : d.canvas.strokes) {
            CHECK_EQ(alphaOf(c.paint), alpha);
            CHECK_EQ(c.how.width, 1.0);
        }
    }
    CHECK(Drawn({{"grid_opacity", 0}}).canvas.strokes.empty());
}

TEST(labelsHaveTheirWeights) {
    const Drawn d({{"freq_font_size", 13}, {"db_font_size", 9}}, true);
    for (const Recorder::Call& c : d.canvas.texts) {
        const bool decade = c.text == "100" || c.text == "1k" || c.text == "10k";
        const bool readout = c.text.ends_with("Hz   ") || c.text == "E2";
        const bool level = c.text.ends_with("dB") || c.text.starts_with("-");
        CHECK(c.font.role == FontRole::Monospaced);
        CHECK_EQ(c.font.weight, decade ? 600 : readout ? 500 : 400);
        CHECK_EQ(c.font.size, level ? 9.0 : 13.0);
    }
    CHECK_EQ(d.canvas.texts.back().text, "E2");
}

TEST(theReadoutsStrengths) {
    const Drawn d({{"grid_opacity", 0}, {"bg_color_dark", 0x40101010}}, true);
    CHECK_EQ(d.canvas.strokes.size(), 3u);
    CHECK_EQ(d.canvas.strokes[0].how.width, 3.0);
    CHECK_EQ(alphaOf(d.canvas.strokes[0].paint), 0.55);
    CHECK_EQ(d.canvas.strokes[1].how.width, 1.0);
    CHECK_EQ(alphaOf(d.canvas.strokes[1].paint), 1.0);
    CHECK_EQ(d.canvas.strokes[2].how.width, 1.0);                  // the box
    CHECK_EQ(alphaOf(d.canvas.strokes[2].paint), 0.5);
    CHECK_EQ(d.canvas.fills.size(), 1u);
    CHECK_EQ(alphaOf(d.canvas.fills[0].paint), 0.92);
}

TEST(theBarHasTheMapsColours) {
    for (const auto& [map, space] : std::map<int, ColourSpace>{{0, ColourSpace::Srgb}, {-1, ColourSpace::DisplayP3}, {12, ColourSpace::DisplayP3}}) {
        const Drawn d({{"colormap", map}});
        CHECK(d.panel.lutSpace() == space);
        CHECK_EQ(d.canvas.gradients.size(), 1u);
        const Gradient& g = d.canvas.gradients[0];
        CHECK(!g.radial && !g.extendStart && !g.extendEnd);
        CHECK_EQ(g.stops.size(), 33u);
        for (std::size_t i = 0; i < g.stops.size(); ++i) {
            CHECK_EQ(g.stops[i].first, static_cast<double>(i) / 32);
            CHECK(g.stops[i].second == (Colour{Argb{d.panel.lut()[std::lround(static_cast<double>(i) / 32 * 255)]}.rgba(), space}));
        }
    }
}

TEST(theMapInTheSpaceOfTheScreen) {
    for (int map : {0, -1, 12}) {
        const Drawn d({{"colormap", map}});
        const SpectrogramPanel& panel = d.panel;
        const auto srgb = panel.lutIn(ColourSpace::Srgb), p3 = panel.lutIn(ColourSpace::DisplayP3);
        const bool isP3 = panel.lutSpace() == ColourSpace::DisplayP3;
        const std::vector<std::uint32_t> own(panel.lut(), panel.lut() + colormap::kLutSize);
        CHECK(std::ranges::equal(isP3 ? p3 : srgb, own));
        CHECK(!std::ranges::equal(isP3 ? srgb : p3, own));
        // A picture of silence has the floor's colour, and the loudest level the bar's end.
        const Colour top = d.canvas.gradients[0].stops.back().second;
        CHECK_EQ(srgb.front(), Argb::from(toSrgb(panel.floor())).value);
        CHECK_EQ(srgb.back(), Argb::from(toSrgb(top)).value);
        CHECK_EQ(p3.back(), Argb::from(toDisplayP3(top)).value);
    }
}

TEST(nothingIsDrawnWithoutRoomForThePlot) {
    Drawn d({}, true);
    const std::size_t before = d.canvas.texts.size() + d.canvas.strokes.size();
    CHECK(before > 0);
    d.panel.layout({400, 0.5}, 1, 0);
    d.panel.draw(d.canvas, true);
    d.panel.layout({0.5, 240}, 1, 0);
    d.panel.draw(d.canvas, true);
    CHECK_EQ(d.canvas.texts.size() + d.canvas.strokes.size(), before);
}
