//
//  ColumnStripTests.cpp
//
//  The strip's own rules; places and pixels are in fixtures/layout.txt and
//  panel.txt (SpectrogramPanelTests).
//

#include "common/tests/Check.h"
#include "spectrogram/ColumnStrip.h"
#include "spectrogram/SpectrogramColormaps.h"
#include <algorithm>
#include <limits>

using namespace jl::spectrogram;
constexpr int kWide = ColumnStrip::kTileColumns;

namespace {
struct Lut {
    std::uint32_t colours[colormap::kLutSize];
    Lut() { for (std::uint32_t i = 0; i < colormap::kLutSize; ++i) colours[i] = i; }
};
const Lut lut;
void append(ColumnStrip& strip, int columns, int rows = 2) {
    const std::vector<float> levels(static_cast<std::size_t>(rows), 0.5f);
    for (int i = 0; i < columns; ++i) strip.append(levels.data(), rows, lut.colours);
}
std::vector<std::uint32_t> image(const ColumnStrip& strip, const ColumnStrip::Tile& tile) {
    std::vector<std::uint32_t> out(static_cast<std::size_t>(strip.imageWidth(tile) * strip.imageHeight(tile)), 7);
    strip.writeImage(tile, out.data());
    return out;
}
}

TEST(levelsBecomeColours) {
    ColumnStrip strip;
    const float none = std::numeric_limits<float>::quiet_NaN(), much = std::numeric_limits<float>::infinity();
    const float levels[] = {0.0f, 1.0f, 0.49f / 255, 0.51f / 255, 254.4f / 255, 254.6f / 255, -1.0f, 2.0f, none, much, -much, 1e30f};
    strip.append(levels, 12, lut.colours);
    const std::vector<std::uint32_t> want = {0, 255, 0, 1, 254, 255, 0, 255, 0, 255, 0, 255};
    CHECK(image(strip, strip.tiles()[0]) == want);
}

TEST(aTileIsFullOrOfAnotherHeight) {
    ColumnStrip strip;
    append(strip, kWide);
    CHECK_EQ(strip.tiles().size(), 1u);
    append(strip, 1);
    CHECK_EQ(strip.tiles().size(), 2u);
    append(strip, 1, 3);
    CHECK_EQ(strip.tiles().size(), 3u);
    CHECK_EQ(strip.tiles()[1].count, 1);
    CHECK_EQ(strip.tiles()[2].start, kWide + 1);
    append(strip, 1, 0);
    CHECK_EQ(strip.columns(), kWide + 2);
}

TEST(idsNeverComeAgain) {
    ColumnStrip strip;
    append(strip, kWide + 1);
    const std::uint64_t last = strip.tiles().back().id;
    CHECK(strip.tiles().front().id < last);
    strip.clear();
    CHECK(strip.tiles().empty());
    append(strip, 1);
    CHECK_EQ(strip.tiles().front().start, 0);
    CHECK(strip.tiles().front().id > last);
}

TEST(fullTilesGiveTheirPixelsBack) {
    ColumnStrip strip;
    append(strip, kWide + 1);
    CHECK(strip.tiles()[0].changed && strip.tiles()[1].changed);
    strip.uploaded();
    CHECK(!strip.tiles()[0].changed && !strip.tiles()[1].changed);
    CHECK(strip.tiles()[0].pixels.empty());
    CHECK(!strip.tiles()[1].pixels.empty());
    append(strip, 1);
    CHECK(!strip.tiles()[0].changed && strip.tiles()[1].changed);
    strip.changeAll();
    CHECK(!strip.tiles()[0].changed && strip.tiles()[1].changed);   // nothing is left to upload of the first
}

TEST(keptTilesCanBeUploadedAgain) {
    ColumnStrip strip(ColumnStrip::Keep::All);
    append(strip, kWide + 1);
    const std::vector<std::uint32_t> before = image(strip, strip.tiles()[0]);
    strip.uploaded();
    strip.changeAll();
    CHECK(strip.tiles()[0].changed && strip.tiles()[1].changed);
    CHECK(image(strip, strip.tiles()[0]) == before);
}

TEST(tilesGoOnceTheirLastColumnIsOutside) {
    ColumnStrip strip;
    append(strip, kWide + 10);
    strip.setPhase(0.99);
    strip.dropPassed({11, 5}, 1);
    CHECK_EQ(strip.tiles().size(), 2u);
    strip.dropPassed({10, 5}, 1);
    CHECK_EQ(strip.tiles().size(), 1u);
    CHECK_EQ(strip.columns(), kWide + 10);
    strip.dropPassed({0, 0}, 1);
    CHECK(strip.tiles().empty());
}
