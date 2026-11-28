#include "../../../shared/Tests/TestHarness.h"
#include "../src/Core/NowPlayingCore.h"

#include <cmath>

using namespace nowplaying;

static double lum(RGB c) { return luminance(c); }

static bool near(RGB a, RGB b, double eps) {
    return std::fabs(a.r - b.r) <= eps && std::fabs(a.g - b.g) <= eps && std::fabs(a.b - b.b) <= eps;
}

int main() {
    g_context = "luminance";
    CHECK(std::fabs(lum({1, 1, 1}) - 1.0) < 1e-9, "white is 1");
    CHECK(std::fabs(lum({0, 1, 0}) - 0.7152) < 1e-9, "Rec.709 green weight");

    g_context = "backgroundTint";
    CHECK(lum(backgroundTint({1, 1, 1})) <= 0.20, "white sleeve -> dark grey");
    CHECK(lum(backgroundTint({0.9, 0.2, 0.1})) <= 0.20, "bright red darkened");
    auto t = backgroundTint({0.9, 0.2, 0.1});
    CHECK(t.r > t.g && t.r > t.b, "red keeps its hue");
    CHECK(lum(backgroundTint({0, 0, 0})) >= 0.02, "pure black lifted slightly");
    // (The brief's sample {0.15,0.25,0.30} has luminance 0.232, above the 0.20
    // ceiling, so a genuinely dark slate is used for the "unchanged" case.)
    auto d = backgroundTint({0.10, 0.18, 0.22});
    CHECK(near(d, {0.10, 0.18, 0.22}, 0.001), "already dark: unchanged");
    auto s = backgroundTint({0.15, 0.25, 0.30});
    CHECK(lum(s) <= 0.20 && s.b > s.g && s.g > s.r, "slightly too bright: darkened, hue kept");
    auto nb = backgroundTint({0.01, 0.0, 0.005});
    CHECK(lum(nb) >= 0.02 && lum(nb) <= 0.20, "near-black lifted into range");
    auto bluish = backgroundTint({0.0, 0.0, 0.004});
    CHECK(bluish.b > bluish.r && bluish.b > bluish.g, "near-black keeps hue when lifted");
    auto w = backgroundTint({1, 1, 1});
    CHECK(near(w, {w.r, w.r, w.r}, 1e-9), "white stays neutral grey");
    auto oob = backgroundTint({2.0, -1.0, 0.5});
    CHECK(oob.r >= 0 && oob.r <= 1 && oob.g >= 0 && oob.g <= 1 && oob.b >= 0 && oob.b <= 1, "clamps input");

    g_context = "coverColour";
    {
        unsigned char white[4 * 4];
        for (int i = 0; i < 16; i++) white[i] = 255;
        auto c = coverColour(white, 4);
        CHECK(near(c, {1, 1, 1}, 1e-9), "all white -> white");
    }
    {
        // Three white border pixels and one red one: the saturated pixel dominates.
        unsigned char px[] = {255, 255, 255, 255,  255, 255, 255, 255,  255, 255, 255, 255,  230, 30, 20, 255};
        auto c = coverColour(px, 4);
        CHECK(c.r > c.g + 0.2 && c.r > c.b + 0.2, "red wins over a white border");
    }
    {
        // Premultiplied half-alpha red counts as red, not dark red.
        unsigned char px[] = {100, 0, 0, 128};
        auto c = coverColour(px, 1);
        CHECK(c.r > 0.75 && c.g < 0.01, "unpremultiplies");
    }
    {
        unsigned char clear[] = {0, 0, 0, 0,  0, 0, 0, 0};
        auto c = coverColour(clear, 2);
        CHECK(near(c, {0, 0, 0}, 1e-9), "fully transparent -> black");
        CHECK(near(coverColour(nullptr, 0), {0, 0, 0}, 1e-9), "no pixels -> black");
    }

    TEST_MAIN_END();
}
