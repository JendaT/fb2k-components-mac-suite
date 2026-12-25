//
//  ShellPaletteTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/ShellPalette.h"

using namespace jl;
using namespace jl::shell;

TEST(canvas) {
    CHECK(canvasColour(true) == (Rgba{0x19 / 255.0, 0x1B / 255.0, 0x20 / 255.0, 1}));
    CHECK(canvasColour(false) == (Rgba{0xE2 / 255.0, 0xE4 / 255.0, 0xE9 / 255.0, 1}));
}

TEST(panelsAreOpaqueOnlyInRefined) {
    EffectiveLook look;
    look.look = Look::Solid;
    CHECK_EQ(panelAlpha(look), 1.0);
    look.clear = true;
    CHECK_EQ(panelAlpha(look), 1.0);
    look.look = Look::Glass;
    CHECK_EQ(panelAlpha(look), 0.40);
    look.clear = false;
    CHECK_EQ(panelAlpha(look), 0.62);
}

TEST(hairlines) {
    CHECK(hairlineColour(false, false, false) == (Rgba{0, 0, 0, 0.07}));
    CHECK(hairlineColour(true, false, false) == (Rgba{1, 1, 1, 0.08}));
    CHECK(hairlineColour(false, false, true) == (Rgba{0, 0, 0, 0.10}));
    CHECK(hairlineColour(true, false, true) == (Rgba{1, 1, 1, 0.12}));
    for (const bool clear : {false, true}) {
        CHECK(hairlineColour(false, true, clear) == (Rgba{0, 0, 0, 0.25}));
        CHECK(hairlineColour(true, true, clear) == (Rgba{1, 1, 1, 0.25}));
    }
}

TEST(buttonWells) {
    CHECK(buttonWell(false, false) == (ButtonWell{0.055, 0.12}));
    CHECK(buttonWell(true, false) == (ButtonWell{0.15, 0.23}));
    CHECK(buttonWell(false, true) == (ButtonWell{0.055, 0.52}));
    CHECK(buttonWell(true, true) == (ButtonWell{0.15, 0.52}));
}

TEST(sheenAndTint) {
    CHECK(headerSheen(true) == (HeaderSheen{0.095, -105}));
    CHECK(headerSheen(false) == (HeaderSheen{0.042, -90}));
    CHECK(glassTint()[0] == (Rgba{0.23, 0.52, 0.89, 0.21}));
    CHECK(glassTint()[1] == (Rgba{0.39, 0.37, 0.76, 0.09}));
    CHECK(glassTint()[2] == (Rgba{0.86, 0.49, 0.29, 0.17}));
}
