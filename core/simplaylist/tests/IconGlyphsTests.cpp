#include "simplaylist/IconGlyphs.h"
#include "common/tests/Check.h"
using namespace jl::simplaylist;

TEST(theGlyphs) {
    using status::Icon;
    const auto glyph = [](Icon i) { return std::string(iconGlyph(static_cast<std::uint32_t>(i))); };
    CHECK_EQ(glyph(Icon::CircleOpen), "\xE2\x97\x8B");
    CHECK_EQ(glyph(Icon::CircleLeftHalf), "\xE2\x97\x90");
    CHECK_EQ(glyph(Icon::CircleRightHalf), "\xE2\x97\x91");
    CHECK_EQ(glyph(Icon::CircleFilled), "\xE2\x97\x8F");
    CHECK_EQ(glyph(Icon::Warning), "\xE2\x9A\xA0");
    CHECK_EQ(glyph(Icon::Cross), "\xE2\x9C\x95");
    CHECK_EQ(glyph(Icon::Check), "\xE2\x9C\x93");
    CHECK_EQ(glyph(Icon::ArrowRight), "\xE2\x86\x92");
    CHECK(!iconGlyph(0) && !iconGlyph(status::kKnownIconCount) && !iconGlyph(UINT32_MAX));
}
