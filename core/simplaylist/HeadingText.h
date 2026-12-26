//
//  HeadingText.h
//  foo_simplaylist_mac
//
//  What a group's heading says and in which fonts and colours, and which part of a text is in brackets.
//

#pragma once

#include "simplaylist/ListPaintRules.h"

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Before the first column's text, and Rows' title, in the playing row and in its echo.
inline constexpr const char *kPlayingMark = "\xE2\x96\xB6 ";
inline constexpr const char *kEchoMark = "\xE2\x96\xB7 ";

// Whole seconds as m:ss or h:mm:ss. No number, or one below 0, reads as 0; more than an int holds as the most it holds.
std::string durationText(double seconds);

struct HeadingRun {
    std::string text;
    Font font;
    Ink ink;
};

struct HeadingParts {
    std::string_view title;
    double seconds = 0;           // above 0 to show it
    bool durationBelow = false;   // on a line of its own, as under Grid's covers
    std::string_view badge;       // a provider's, empty for none
    std::string_view badgeGlyph;
    uint32_t badgeRgba = 0;       // 0xRRGGBBAA, 0 for the default
};

// In order, on one line or wrapped by whoever draws them. The first is the title, even an empty one.
std::vector<HeadingRun> headingRuns(const HeadingParts &parts, const Font &titleFont);

// The title and its duration, which a small cover's caption may have no room for: the tool tip's text.
std::string headingCaption(std::string_view title, double seconds);

// Calls run(begin, end) for each run of characters in () or [], brackets included. The two are counted by themselves; one that
// closes nothing is in a run too, and one that is never closed goes on to the end.
template <class Char, class Run>
void eachDimmedRun(std::basic_string_view<Char> text, Run run) {
    size_t round = 0, square = 0, begin = 0;
    bool dimmed = false;
    for (size_t i = 0; i < text.size(); i++) {
        const Char c = text[i];
        const bool opens = c == '(' || c == '[', closes = c == ')' || c == ']';
        if (c == '(') round++;
        if (c == '[') square++;
        const bool dim = opens || closes || round > 0 || square > 0;
        if (c == ')' && round > 0) round--;
        if (c == ']' && square > 0) square--;
        if (dim && !dimmed) begin = i;
        if (!dim && dimmed) run(begin, i);
        dimmed = dim;
    }
    if (dimmed) run(begin, text.size());
}

JL_COMPONENT_END
