#include "effects_dsp/TagNumber.h"
#include "common/tests/Check.h"

using jl::effects_dsp::tagNumber;

TEST(theNumberAtTheStart) {
    const std::pair<const char*, float> known[] = {{"3", 3.0f}, {"-2.5", -2.5f}, {"+1.5 st", 1.5f}, {" \t\n7%", 7.0f}, {"0.1", 0.1f},
        {"1,5", 1.0f}, {"1.5.2", 1.5f}, {".5", 0.5f}, {"5.", 5.0f}, {"1e2", 100.0f}, {"1e", 1.0f}, {"-1e-2x", -0.01f}};
    for (const auto& [text, number] : known) CHECK(tagNumber(text) == number);
}

TEST(noNumber) {
    for (const char* text : {"", " ", "abc", ".", "-", "+-1", "- 1", "\xEF\xBB\xBF\x31"}) CHECK(!tagNumber(text));
}

// Nothing limits what a tag can ask for.
TEST(oddNumbersCount) {
    CHECK(tagNumber("0x10") == 16.0f);
    CHECK(tagNumber("inf") == HUGE_VALF);
    CHECK(tagNumber("-INFINITY") == -HUGE_VALF);
    CHECK(tagNumber("1e99") == HUGE_VALF);
    CHECK(tagNumber("-1000") == -1000.0f);
    CHECK(std::isnan(tagNumber("nan").value_or(0)));
}
