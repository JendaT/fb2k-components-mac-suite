//
//  ArtImageRulesTests.cpp
//  foo_simplaylist_mac
//
//  What size a cover is drawn into, whether a draw left anything, and which format it's kept in.
//

#include "TestHarness.h"
#include "simplaylist/ArtImageRules.h"

#include <array>

using namespace jl::simplaylist::art;
using jl::Size;

namespace {

void testSizes() {
    g_context = "sizes";
    CHECK(kArtStorePixels == 512, "the store's");
    const struct {
        Size source, store, panel128;
        const char *what;
    } kRows[] = {
        {{1000, 1000}, {512, 512}, {128, 128}, "square"},
        {{1400, 700}, {512, 256}, {128, 128}, "in shape for the store, per side for a panel"},
        {{300, 200}, {300, 200}, {128, 128}, "never larger than it is"},
        {{100, 60}, {100, 60}, {100, 60}, "nor for a panel"},
        {{5000, 2}, {512, 1}, {128, 2}, "a sliver keeps a pixel"},
        {{0.2, 0.2}, {1, 1}, {1, 1}, "however small"},
        {{513, 511}, {512, 510}, {128, 128}, "rounded"},
    };
    for (const auto &row : kRows) {
        CHECK(artSizeForStore(row.source) == row.store, row.what);
        CHECK(artSizeForPanel(row.source, 128) == row.panel128, row.what);
    }
    CHECK_EQ(artImageBytes(128, 128), 65536, "four bytes a pixel");
}

void testPixels() {
    g_context = "pixels";
    // 2 x 2 with four bytes of padding a row.
    std::array<uint8_t, 24> bytes{};
    ArtPixels last{bytes.data(), 2, 2, 12, 3};
    ArtPixels first{bytes.data(), 2, 2, 12, 0};
    CHECK(!artDrewAnything(last) && !artIsOpaque(last), "clear");
    bytes[8] = bytes[11] = bytes[12] = 255;
    CHECK(!artDrewAnything(last), "colours and padding aren't alpha");
    CHECK(artDrewAnything(first), "unless it comes first");
    bytes[19] = 1;
    CHECK(artDrewAnything(last) && !artIsOpaque(last), "one faint pixel is something");
    for (const size_t at : {3, 7, 15, 19}) bytes[at] = 255;
    CHECK(artIsOpaque(last), "all of them");
    bytes[7] = 254;
    CHECK(!artIsOpaque(last), "all but one");
    CHECK(!artDrewAnything({}) && !artIsOpaque({}), "no pixels");
    CHECK(artKindFor(true) == ArtKind::Jpeg && artKindFor(false) == ArtKind::Png, "the format");
    CHECK_DOUBLE_EQ(kArtJpegQuality, 0.9, "the quality");
}

}  // namespace

int main() {
    testSizes();
    testPixels();
    TEST_MAIN_END();
}
