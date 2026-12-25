#include "simplaylist/RoleBandPlan.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
using namespace jl;
using namespace jl::simplaylist;

TEST(theBand) {
    FixedTextMeasurer text(7, 15);
    RoleBandPlan p = roleBandPlan({400, 28}, ui::SizeVariant::Normal, "Browser", std::nullopt, text);
    CHECK((p.bottomLine == Rect{0, 27, 400, 1}));
    CHECK_EQ(p.text, "Browser");
    CHECK((p.textBox == Rect{8, 6, 384, 15}));                     // 6.5 down to a whole one
    CHECK(p.font.size == 12 && p.font.weight == 600);
    CHECK(roleBandPlan({400, 34}, ui::SizeVariant::Large, "x", std::nullopt, text).font.size == 13);

    const Rect button = roleBandButton({400, 28}, {60, 17});
    CHECK((button == Rect{332, 5, 60, 17}));
    p = roleBandPlan({400, 28}, ui::SizeVariant::Normal, "Browser", button, text);
    CHECK((p.textBox == Rect{8, 6, 316, 15}));

    CHECK(roleBandPlan({400, 28}, ui::SizeVariant::Normal, "", std::nullopt, text).text.empty());
    CHECK(roleBandPlan({16, 28}, ui::SizeVariant::Normal, "Browser", std::nullopt, text).text.empty());
    CHECK((roleBandPlan({17, 28}, ui::SizeVariant::Normal, "Browser", std::nullopt, text).textBox == Rect{8, 6, 1, 15}));
}

TEST(theStack) {
    struct Case { bool band, header; double inset; Rect bandBox, headerBox, list; };
    for (const Case& c : {Case{false, true, 0, {0, 0, 400, 0}, {0, 0, 400, 28}, {0, 28, 400, 272}},
                          {false, false, 0, {0, 0, 400, 0}, {0, 0, 400, 28}, {0, 0, 400, 300}},
                          {true, true, 0, {0, 0, 400, 28}, {0, 28, 400, 28}, {0, 56, 400, 244}},
                          {true, false, 0, {0, 0, 400, 28}, {0, 28, 400, 28}, {0, 28, 400, 272}},
                          {true, true, 30, {0, 30, 400, 28}, {0, 58, 400, 28}, {0, 86, 400, 214}},
                          {true, true, 900, {0, 300, 400, 28}, {0, 328, 400, 28}, {0, 356, 400, -56}}}) {
        const StackFrames f = stackFrames({400, 300}, c.band, c.header, 28, c.inset);
        CHECK(f.band == c.bandBox);
        CHECK(f.header == c.headerBox);
        CHECK(f.list == c.list);
    }
}
