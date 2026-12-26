//
//  RenderPlanTests.cpp
//  foo_wave_seekbar_mac
//
//  When the waveform's masks and picture are made again, how wide, what the
//  styles paint through which mask, and where the picture goes.
//

#include "PictureFakes.h"
#include "wave_seekbar/RenderPlan.h"
#include "wave_seekbar/SeekbarSettings.h"

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;
using namespace picturefakes;

namespace {

struct Stage {
    WaveformData data = track();
    FakePainter painter;
    WaveformPicture picture{ painter };
    WaveformPicture::Frame frame;
    WaveformLook look;

    explicit Stage(int style = StyleTwoTone) {
        look.style = style;
        look.gradientBands = 4;
        look.tokens = theme::deriveTokens({ 0.9f, 0.6f, 0.2f }, { 0, 0, 0 });
        frame.data = &data;
        frame.scale = 2.0;
        size(200, 50);
    }
    void size(double w, double h) {
        frame.rect = { 10, 5, w, h };
        frame.pixelWidth = static_cast<std::size_t>(w * 2);
        frame.pixelHeight = static_cast<std::size_t>(h * 2);
    }
    // Masks and pictures made for it
    std::pair<int, int> draw() {
        const int masks = painter.masksMade, pictures = painter.picturesMade;
        FakeCanvas canvas;
        picture.draw(canvas, frame, look);
        CHECK(canvas.open == 0, "every clip is taken off");
        return { painter.masksMade - masks, painter.picturesMade - pictures };
    }
};
using Made = std::pair<int, int>;

void testWhatIsMadeAgain() {
    TEST_CASE("made again");
    Stage s;
    CHECK(s.draw() == (Made{ 2, 1 }), "two masks and the picture");
    CHECK(s.painter.width == 400 && s.painter.height == 100, "in pixels");
    CHECK(s.painter.picture == s.frame.rect && !s.painter.smooth, "one to one");
    CHECK(s.draw() == (Made{ 0, 0 }) && s.painter.drawn == 2, "then only drawn");
    s.picture.recolour();
    CHECK(s.draw() == (Made{ 0, 1 }), "a theme only colours");
    s.look.style = StyleGlow;
    s.picture.recolour();
    CHECK(s.draw() == (Made{ 0, 1 }), "so does a style of the same family");
    s.look.style = StyleLayered;
    CHECK(s.draw() == (Made{ 3, 1 }), "Layered has three masks");
    s.look.style = StyleSolid;
    CHECK(s.draw() == (Made{ 1, 1 }), "Classic one");
    s.look.mono = true;
    CHECK(s.draw() == (Made{ 1, 1 }), "mixed to mono");
    s.size(201, 50);
    CHECK(s.draw() == (Made{ 1, 1 }), "another size");
    s.frame.zoom.zoom = 2.0;
    CHECK(s.draw() == (Made{ 1, 1 }) && s.painter.width == 402, "another zoom, as wide as the view");
    s.frame.zoom.start = 0.3;
    CHECK(s.draw() == (Made{ 1, 1 }), "another part");
}

void testWiderWhileFollowing() {
    TEST_CASE("wider while following");
    Stage s;
    s.frame.zoom = { .zoom = 10.0, .start = 0.4 };
    s.frame.wider = true;
    CHECK(s.draw().first == 2 && s.painter.width == 1200, "a view more on each side");
    CHECK(s.painter.picture.x == 10 - 200 && s.painter.picture.w == 600, "reaching out of the view");
    s.frame.zoom.start = 0.45;
    CHECK(s.draw() == (Made{ 0, 0 }) && s.painter.picture.x == 10 - 300, "moved, not made again");
    CHECK(s.picture.columnAt(0, 2.0) == 600, "the column under the left edge");
    s.frame.zoom.start = 0.55;
    CHECK(s.draw().first == 2, "until the view leaves it");
    s.frame.zoom.start = 0.0;
    CHECK(s.draw().first == 2 && s.painter.width == 800, "no further than the track");
}

void testLiveResize() {
    TEST_CASE("live resize");
    Stage s;
    (void)s.draw();
    s.frame.resizing = true;
    s.size(300, 70);
    CHECK(s.draw() == (Made{ 0, 0 }) && s.painter.smooth && s.painter.picture == s.frame.rect, "stretched");
    CHECK(s.picture.placement().stretched && s.picture.maskWidth() == 400, "with the masks it had");
    s.picture.recolour();
    CHECK(s.draw() == (Made{ 0, 1 }), "coloured again when the theme changes meanwhile");
    s.frame.resizing = false;
    CHECK(s.draw() == (Made{ 2, 1 }) && s.painter.width == 600 && !s.painter.smooth, "made once it ends");
    s.frame.resizing = true;
    s.look.style = StyleLayered;
    CHECK(s.draw().first == 3, "another family can't be stretched from it");
}

void testNothingToDraw() {
    TEST_CASE("nothing to draw");
    Stage s;
    s.frame.pixelWidth = 0;
    CHECK(s.draw() == (Made{ 0, 0 }) && s.painter.drawn == 0 && !s.picture.built(), "no width");
    s.size(200, 50);
    s.painter.noMemory = true;
    CHECK(s.draw() == (Made{ 0, 0 }) && s.painter.drawn == 0 && !s.picture.built() && s.picture.columns().count == 0, "no memory");
    s.painter.noMemory = false;
    CHECK(s.draw().first == 2 && s.picture.built() && s.picture.columns().count == 400, "it tries again");
    s.picture.drop();
    CHECK(!s.picture.built() && s.picture.columns().count == 0, "dropped");
}

void testOnlyColumns() {
    TEST_CASE("only the columns");
    Stage s;
    s.picture.gather(s.data, 0, 0);
    CHECK(s.picture.columns().count == 0, "no width");
    s.picture.gather(s.data, 400, 200);
    CHECK(s.picture.columns().count == 400 && !s.picture.built() && s.painter.masksMade == 0, "nothing is painted");
    CHECK(s.picture.columnAt(0, 2.0) == 0 && s.picture.columnAt(100, 2.0) == 200, "one per pixel");
    CHECK(s.draw().first == 2 && s.picture.built(), "masks once the waveform is drawn again");
    s.picture.gather(s.data, 300, 150);
    CHECK(s.picture.columns().count == 300 && !s.picture.built(), "and none after it");
}

void testMasks() {
    TEST_CASE("masks");
    Stage s;
    (void)s.draw();
    // L is at half, R at a quarter of full scale
    const Lanes lanes = lanesFor(100, 2, 2, Family::Simple);
    CHECK_NEAR(s.painter.masks[0].high, lanes.centre[0] + 0.5 * lanes.amplitude, 0.01, "L's peak on top");
    CHECK_NEAR(s.painter.masks[0].low, lanes.centre[1] - 0.25 * lanes.amplitude, 0.01, "R's below");
    CHECK(s.painter.masks[1].high < s.painter.masks[0].high && s.painter.masks[1].low > s.painter.masks[0].low, "the core within them");
    s.look.split = true;
    s.picture.drop();
    (void)s.draw();
    const Lanes one = lanesFor(100, 2, 1, Family::Simple);
    CHECK_NEAR(s.painter.masks[0].high, 50 + 0.5 * one.amplitude, 0.01, "Split: L up");
    CHECK_NEAR(s.painter.masks[0].low, 50 - 0.25 * one.amplitude, 0.01, "R down");
    s.look.style = StyleSolid;
    (void)s.draw();
    CHECK(s.painter.masks[0].strokes == 8 && s.painter.masks[0].points == 4096, "Classic: 2048 strokes, 256 at a time");
    s.look.style = StyleLayered;
    (void)s.draw();
    CHECK(s.painter.masks[1].strokes > 40 && s.painter.masks[1].fills == 0, "the edge is stroked in short runs");
}

std::string shapeOf(const PictureLayer &layer) {
    std::string out = std::to_string(layer.mask) + ":";
    for (const auto &part : layer.parts) out += "cgs"[part.ink.index()];
    return out;
}

void testColours() {
    TEST_CASE("colours");
    const std::pair<int, const char *> styles[] = {
        { StyleTwoTone, "0:c 1:c " }, { StyleGlow, "0:gg 1:gg " }, { StyleHeat, "0:gg " }, { StyleSolid, "0:gg " },
        { StyleHeatMap, "0:ss " }, { StyleRainbow, "0:ss " }, { StyleLayered, "0:c 1:c 2:s " },
    };
    for (const auto &[style, expected] : styles) {
        Stage s(style);
        (void)s.draw();
        std::string got;
        for (const PictureLayer &l : s.painter.layers) got += shapeOf(l) + " ";
        CHECK(got == expected, (std::to_string(style) + ": " + got).c_str());
    }
    Stage s(StyleSolid);
    (void)s.draw();
    CHECK(std::get<Gradient>(s.painter.layers[0].parts[0].ink).stops.size() == 16, "Solid: two stops a band, both ways");
    s.look.gradientBands = 0;
    s.picture.recolour();
    (void)s.draw();
    CHECK(shapeOf(s.painter.layers[0]) == "0:c", "no bands");
    Stage strip(StyleHeatMap);
    (void)strip.draw();
    const auto &pixels = std::get<std::vector<std::uint8_t>>(strip.painter.layers[0].parts[0].ink);
    CHECK(pixels.size() == 1600 && pixels[3] == 255, "a pixel for each column");
}

}  // namespace

int main() {
    testWhatIsMadeAgain();
    testWiderWhileFollowing();
    testLiveResize();
    testNothingToDraw();
    testOnlyColumns();
    testMasks();
    testColours();
    return testsupport::summarize("RenderPlanTests");
}
