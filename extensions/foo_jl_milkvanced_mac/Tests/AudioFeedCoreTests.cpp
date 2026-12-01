#include "TestHarness.h"
#include "../src/Core/AudioFeedCore.h"
#include <vector>

int main() {
    g_context = "downmix";
    std::vector<float> o; float mono[] = {0.5f, -0.25f}; milk::downmixToStereo(mono, 2, 1, o);
    CHECK(o == std::vector<float>({0.5f, 0.5f, -0.25f, -0.25f}), "mono duplicated");
    float six[] = {1, 0, 1, 0, 1, 0}; milk::downmixToStereo(six, 1, 6, o);
    CHECK(o.size() == 2, "six size"); CHECK(o[0] == 1.0f, "six L"); CHECK(o[1] == 0.0f, "six R");
    float loud[] = {3.0f, -3.0f}; milk::downmixToStereo(loud, 1, 2, o);
    CHECK(o[0] == 1.0f, "clamp hi"); CHECK(o[1] == -1.0f, "clamp lo");
    milk::downmixToStereo(nullptr, 0, 2, o); CHECK(o.empty(), "empty");
    milk::downmixToStereo(mono, 2, 0, o); CHECK(o.empty(), "zero channels");
    float nanIn[] = {__builtin_nanf(""), 0.5f}; milk::downmixToStereo(nanIn, 1, 2, o);
    CHECK(o[0] == 0.0f, "nan -> 0"); CHECK(o[1] == 0.5f, "other side kept");
    float inf4[] = {__builtin_inff(), 0.25f, -__builtin_inff(), 0.25f}; milk::downmixToStereo(inf4, 1, 4, o);
    CHECK(o.size() == 2 && o[0] >= -1.0f && o[0] <= 1.0f && o[1] >= -1.0f && o[1] <= 1.0f, "inf-inf finite in range");
    CHECK(o[0] == o[0], "no nan");
    TEST_MAIN_END();
}
