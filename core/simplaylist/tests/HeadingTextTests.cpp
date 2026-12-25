//
//  HeadingTextTests.cpp
//  foo_simplaylist_mac
//
//  Headings, captions and dimmed brackets over fixtures/heading-text.tsv, which the Mac view answers too
//  (Tests/SimPlaylistViewGeometryTests.mm).
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "FixtureFile.h"
#include "common/Text.h"
#include "simplaylist/HeadingText.h"

#include <cmath>
#include <cstdlib>

using namespace jl::simplaylist;

namespace {

double secondsOf(const std::string &text) {
    return text == "off" ? 0 : text == "nan" ? std::nan("") : text == "inf" ? HUGE_VAL : std::strtod(text.c_str(), nullptr);
}

std::string number(double value) {
    char text[40];
    std::snprintf(text, sizeof text, "%.12g", value);
    return text;
}

std::string fontName(const jl::Font &font) {
    return (font.fixedDigits ? "digits " : font.weight == 600 ? "semibold " : font.weight == 400 ? "regular " : "other ") + number(font.size);
}

std::string inkName(const Ink &ink) {
    if (ink.rgba != 0) {
        char hex[16];
        std::snprintf(hex, sizeof hex, "%08X", (unsigned)ink.rgba);
        return hex;
    }
    return ink == Ink{} ? "text" : ink == kMetadataInk ? "metadata" : ink == Ink{jl::Role::SecondaryText, {}, 0} ? "secondary" : "other";
}

std::string glyph(int icon) {
    return icon == 1 ? "\xE2\x97\x8B" : icon == 5 ? "\xE2\x9A\xA0" : icon == 7 ? "\xE2\x9C\x93" : "";
}

fixture::Fields answer(const fixture::Fields &in) {
    if (in[0] == "dim") {
        std::string runs;
        const std::u16string units = *jl::text::toUtf16(in[1]);
        eachDimmedRun(std::u16string_view(units), [&](size_t begin, size_t end) {
            runs += (runs.empty() ? "" : ",") + std::to_string(begin) + "+" + std::to_string(end - begin);
        });
        return {runs};
    }
    if (in[0] == "caption") return {headingCaption(in[1], secondsOf(in[2]))};
    HeadingParts parts{.title = in[1], .seconds = secondsOf(in[2]), .durationBelow = in[7] == "tile", .badge = in[3]};
    const std::string icon = glyph(std::atoi(in[4].c_str()));
    parts.badgeGlyph = icon;
    parts.badgeRgba = (uint32_t)std::strtoul(in[5].c_str(), nullptr, 16);
    std::string text, runs;
    for (const HeadingRun &run : headingRuns(parts, textFont(std::strtod(in[6].c_str(), nullptr), 600))) {
        if (run.text.empty()) continue;
        text += run.text;
        runs += (runs.empty() ? "" : "|") + std::to_string(jl::text::utf16Length(run.text)) + " " + fontName(run.font) + " " + inkName(run.ink);
    }
    return {text, runs, in[7] == "hover" ? "underlined" : ""};
}

}  // namespace

int main() {
    g_context = "headings";
    fixture::checkTable("heading-text.tsv", 8, answer);
    size_t bytes = 0;
    eachDimmedRun(std::string_view("\xC3\xA1 (\xC3\xA9)"), [&](size_t begin, size_t end) { bytes = begin * 100 + end; });
    CHECK_EQ(bytes, 307, "in UTF-8 the runs are in bytes");
    CHECK(headingRuns({}, textFont(13)).size() == 1, "an empty title is a run too");
    TEST_MAIN_END();
}
