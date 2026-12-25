#include "common/UiMetrics.h"
#include "common/VisualTheme.h"
#include "common/Colour.h"
#include "common/tests/Check.h"
#include <limits>

using namespace jl;

TEST(sizes) {
    using namespace ui;
    const auto all = [](SizeVariant s) { return std::vector<double>{rowHeight(s), rowFontSize(s), headerHeight(s), headerFontSize(s)}; };
    CHECK(all(SizeVariant::Compact) == std::vector<double>({19, 12, 22, 11}));
    CHECK(all(SizeVariant::Normal) == std::vector<double>({22, 13, 28, 12}));
    CHECK(all(SizeVariant::Large) == std::vector<double>({26, 14, 34, 13}));
    CHECK(all(static_cast<SizeVariant>(7)) == all(SizeVariant::Normal));
    CHECK(all(static_cast<SizeVariant>(-1)) == all(SizeVariant::Normal));
    CHECK_NEAR(headerHighlightAlpha(true), 0.08, 0);
    CHECK_NEAR(headerHighlightAlpha(false), 0.5, 0);
}

TEST(themes) {
    static constexpr VisualTheme<2> kThemes[] = {{"Custom", {1, 2}, {3, 4}}, {"A", {1, 2}, {3, 4}}, {"B", {1, 2}, {3, 5}}};
    CHECK_EQ(matchingTheme(kThemes, {1, 2}, {3, 4}), 1);          // never Custom, though its colours are the same
    CHECK_EQ(matchingTheme(kThemes, {1, 2}, {3, 5}), 2);
    CHECK_EQ(matchingTheme(kThemes, {1, 2}, {3, 6}), 0);
    CHECK(appliedTheme(kThemes, 2) == &kThemes[2]);
    CHECK(!appliedTheme(kThemes, 0) && !appliedTheme(kThemes, 3) && !appliedTheme(kThemes, -1));
    int seen = 0;
    for (int index : kVisualThemeMenuOrder) seen |= 1 << index;
    CHECK_EQ(seen, (1 << kVisualThemeCount) - 1);
}

TEST(storedColoursAsColourHas) {
    for (std::uint32_t byte = 0; byte < 256; byte++) {
        const std::uint32_t argb = byte << 24 | (255 - byte) << 16 | (byte * 7 & 255) << 8 | (byte * 13 & 255);
        const Rgba c = Argb{argb}.rgba();
        CHECK(argbPart(argb, ArgbPart::Red) == c.r && argbPart(argb, ArgbPart::Green) == c.g &&
              argbPart(argb, ArgbPart::Blue) == c.b && argbPart(argb, ArgbPart::Alpha) == c.a);
        CHECK_EQ(argbOf(c.r, c.g, c.b, c.a), argb);
    }
    constexpr double nan = std::numeric_limits<double>::quiet_NaN(), inf = std::numeric_limits<double>::infinity();
    for (double v : {-1.0, -0.0, 0.0, 0.5 / 255, 1.5 / 255, 0.4999, 0.5, 1.0, 1.001, 1e300, nan, inf, -inf}) {
        CHECK_EQ(argbOf(v, 0, 1, 0.5), Argb::from({v, 0, 1, 0.5}).value);
    }
}
