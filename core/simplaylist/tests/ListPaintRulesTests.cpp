//
//  ListPaintRulesTests.cpp
//  foo_simplaylist_mac
//
//  Colours, fonts, corners and places of what List draws. What they make on the Mac is under the component's drawing tests.
//

#include "TestHarness.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/ListPaintRules.h"

#include <numeric>

using namespace jl::simplaylist;
using columns::Presentation;
using jl::Align;
using jl::Font;
using jl::Rect;
using jl::Role;

namespace {

bool is(const Rect &r, double x, double y, double w, double h) {
    const auto near_ = [](double a, double b) { return std::fabs(a - b) < 1e-9; };
    return near_(r.x, x) && near_(r.y, y) && near_(r.w, w) && near_(r.h, h);
}

void testCells() {
    g_context = "cells";
    CHECK(cellTone(Presentation::Credit, false, false, false) == CellTone::Supporting, "a credit");
    CHECK(cellTone(Presentation::Duration, true, false, false) == CellTone::Supporting, "a duration");
    CHECK(cellTone(Presentation::MusicalKey, false, false, false) == CellTone::Metadata, "a key");
    CHECK(cellTone(Presentation::Metadata, false, false, false) == CellTone::Metadata &&
              cellTone(Presentation::Number, false, false, false) == CellTone::Metadata &&
              cellTone(Presentation::SampleRate, false, false, false) == CellTone::Metadata, "other details");
    CHECK(cellTone(Presentation::Title, false, false, false) == CellTone::Text, "a title");
    CHECK(cellTone(Presentation::Number, false, true, true) == CellTone::Text, "the playing mark's cell, whatever it holds");
    CHECK(cellTone(Presentation::Default, false, false, true) == CellTone::Accent, "the queue's position");
    CHECK(cellTone(Presentation::Default, true, false, true) == CellTone::Text, "not on a selected row");
    CHECK(cellInk(CellTone::Metadata, false) == kMetadataInk && cellInk(CellTone::Metadata, true) == (Ink{Role::HighlightText, {}, 0}),
          "a selected row has one text colour");
    CHECK(dimmedInk(true).alpha == 0.78 && dimmedInk(false) == (Ink{Role::SecondaryText, {}, 0}), "brackets");
    CHECK(iconInk(0x11223344, true).rgba == 0x11223344, "a provider's colour");
    CHECK(iconInk(0, true) == (Ink{Role::HighlightText, {}, 0}) && iconInk(0, false) == (Ink{Role::SecondaryText, {}, 0}), "an icon with none");
    CHECK(cellInk(CellTone::Text, false) == Ink{} && cellInk(CellTone::Supporting, false) == (Ink{Role::Text, 0.76, 0}) &&
              cellInk(CellTone::Metadata, false) == (Ink{Role::Text, 0.65, 0}) && cellInk(CellTone::Accent, false) == (Ink{Role::Accent, {}, 0}),
          "the tones");
    CHECK(iconPoint(9.3, 15.6, {80, 100, 16, 22}) == (jl::Point{83, 103}), "centred in the gutter, on whole points from its corner");
    CHECK(queueAccent(columns::Kind::QueuePosition, 1, true) && !queueAccent(columns::Kind::QueuePosition, 0, true) &&
              !queueAccent(columns::Kind::QueuePosition, 1, false) && !queueAccent(columns::Kind::TitleFormat, 1, true),
          "the accent is the queue column's, with a text");
    CHECK(faceFont(cellFace(Presentation::Title), 1) == textFont(13, 500), "a title's font");
    CHECK(faceFont(cellFace(Presentation::SampleRate), 2) == digitFont(14), "a number's");
    CHECK(faceFont(cellFace(Presentation::Credit), 0) == textFont(12), "the rest's");
    CHECK(albumFont(0) == textFont(12, 600) && albumFont(1) == textFont(13, 600), "a heading's");
    CHECK_DOUBLE_EQ(cellTextHeight({.height = 16, .ascent = 12.5, .descent = 3.25, .lineHeight = 17}), 15.75, "a line is as high as its letters may be");
    CHECK(smallFont(2, 500).size == 12 && smallFont(0, 600).size == 11, "a disc's and a caption's");
}

void testText() {
    g_context = "text";
    const Rect cell{100, 10, 80, 16};
    CHECK(cellAlign(columns::Alignment::Left) == Align::Left && cellAlign(columns::Alignment::Center) == Align::Centre &&
              cellAlign(columns::Alignment::Right) == Align::Right, "a column's alignment");
    CHECK(is(textBox(30.2, cell, Align::Left), 100, 10, 31, 16), "whole points wide");
    CHECK(is(textBox(30.2, cell, Align::Centre), 124.5, 10, 31, 16), "centred");
    CHECK(is(textBox(30.2, cell, Align::Right), 149, 10, 31, 16), "right");
    CHECK(is(textBox(200, cell, Align::Right), 100, 10, 80, 16), "cut by its cell");
    CHECK(is(textBox(10, {100, 10, -8, 16}, Align::Left), 100, 10, 0, 16), "a column narrower than its padding");
    const std::vector<std::optional<LinePart>> parts = {LinePart{0, 20}, LinePart{50, 30}, std::nullopt, LinePart{60, 90}, LinePart{72, 95}};
    const auto whole = partBoxes(parts, {40.5, {}}, cell, Align::Right);
    CHECK(is(whole[0], 139, 10, 20, 16) && is(whole[1], 169, 10, 11, 16), "in a text that fits, to the cell's edge at most");
    CHECK(whole[2] == Rect{}, "a part that isn't there");
    const auto cut = partBoxes(parts, {120, CutLine{78, 8}}, cell, Align::Left);
    CHECK(is(cut[1], 130, 10, 20, 16), "before the ellipsis, right to left or not");
    CHECK(is(cut[3], 160, 10, 20, 16), "one that is cut goes to the edge");
    CHECK(cut[4] == Rect{}, "one behind the ellipsis isn't seen");
    CHECK(is(partBoxes(parts, {120, CutLine{78, 8}}, cell, Align::Right)[0], 102, 10, 20, 16), "the cut line's own width aligns it");
    CHECK(partBoxes(parts, {120, {}}, cell, Align::Left)[0] == Rect{}, "no room for the ellipsis");
    CHECK(partBoxes(parts, {120, {}}, {0, 0, 0, 16}, Align::Left).size() == 5, "a rectangle for each, whatever the cell");
}

void testHeadings() {
    g_context = "headings";
    const Rect row{0, 100, 300, 29};
    const auto place = headingPlace({80.5, 16}, row, 88, true, 2);
    CHECK(place && is(place->text, 88, 106.5, 204, 16), "the text may go up to 8 from the end");
    CHECK(place && place->rule && is(*place->rule, 180.5, 114, 111.5, 0.5), "the rule after it, on a whole point");
    CHECK(is(headingBox({80.5, 16}, row, 88), 88, 106.5, 80.5, 16), "the text alone");
    CHECK(!headingPlace({80, 16}, row, 88, false, 1)->rule && !headingPlace({200, 16}, row, 88, true, 1)->rule, "no rule, or no room for it");
    CHECK(!headingPlace({80, 16}, row, 292, true, 1) && headingBox({80, 16}, row, 292) == Rect{}, "no room at all");
    CHECK(is(captionTextBox({50.3, 40.2}, {4, 90, 72, 30}), 14.5, 90, 51, 30), "a caption's lines, centred and cut");
    CHECK(lineThickness(0.5) == 1 && lineThickness(3) == 1.0 / 3, "a line's thickness");
}

void testMarks() {
    g_context = "marks";
    const Rect row{80, 44, 420, 22};
    const auto single = selectionShape(row, true, true, true), middle = selectionShape(row, false, false, true),
               first = selectionShape(row, true, false, false), last = selectionShape(row, false, true, true);
    CHECK(is(single->rounded, 81, 44, 418, 22) && single->radius == 4 && is(*single->shine, 81, 44, 418, 1), "one row");
    CHECK(middle->radius == 0 && is(middle->box, 81, 44, 418, 22) && !middle->shine, "inside a run");
    CHECK(is(first->rounded, 81, 44, 418, 26) && !first->shine, "its first");
    CHECK(is(last->rounded, 81, 40, 418, 26) && is(last->box, 81, 44, 418, 22) && !last->shine, "its last");
    CHECK(!selectionShape({0, 0, 2, 22}, true, true, false), "no room");
    CHECK(is(findOutline(row).line, 82, 45, 416, 20) && findOutline(row).radius == 4 && findOutline(row).width == 2, "find's outline");
    CHECK(is(findRing({0, 0, 100, 100}, true).line, 2, 2, 96, 96) && findRing({0, 0, 100, 100}, false).width == 2, "find's ring");
    CHECK(is(focusRing(row, true).line, 82, 45, 416, 20) && focusRing(row, true).radius == 3 && focusRing(row, true).width == 1 &&
              focusRing(row, false).width == 2, "the focus");
    CHECK(focusInk(true).alpha == 0.55 && focusInk(false).role == Role::Highlight, "its colour");

    const SelectionLook active = selectionLook(true), inactive = selectionLook(false);
    CHECK(active.fill == Role::Highlight && active.black == 0.13 && !active.plainText, "a selection in the key window");
    CHECK(inactive.fill == Role::InactiveHighlight && inactive.black == 0 && inactive.plainText, "in another");
    CHECK(playingFill(false, false) == (MarkFill{MarkColour::Playing, 0.15, true}), "the playing row replaces what is below");
    CHECK(playingFill(false, true) == (MarkFill{MarkColour::Playing, 0.15, false}), "but not album colours");
    CHECK(playingFill(true, false) == (MarkFill{MarkColour::Playing, 0.075, true}) && !playingFill(true, true).replaces, "its echo");
    CHECK(findFill(false) == (MarkFill{MarkColour::Find, 0.28, false}) && findFill(true) == (MarkFill{MarkColour::Find, 0.55, false}), "find's");
    CHECK(dropFill() == (MarkFill{MarkColour::Drop, 1, true}), "the drop mark");
    CHECK_DOUBLE_EQ(kShineAlpha, 0.22, "the line of light on a selection");

    // Two groups of two tracks, a header row each: rows 0 to 5.
    LayoutModel layout;
    layout.itemCount = 4;
    layout.setGroupStarts(std::vector<int64_t>{0, 2});
    layout.rebuildPaddingCache();
    layout.rebuildSubgroupRowCache();
    CHECK(selectionJoins(layout, 1, 0, 1, true, false), "the next row's track");
    CHECK(!selectionJoins(layout, 1, 0, 1, false, false), "not selected");
    CHECK(!selectionJoins(layout, 2, 1, 1, true, false), "a header is between");
    CHECK(!selectionJoins(layout, 1, 0, -1, true, false), "nothing before the first track");
    CHECK(unmappedRowText(layout, 4) == "BLANK r4 g1 rIG1 gS2-4 sg0 pad0 tot6", "a diagnostic");
    CHECK(missingValuesText(12) == "NIL VALUES idx12", "another");

    // Without header rows a row is a track, as in Grid.
    layout.setHeaderDisplayStyle(3);
    layout.rebuildPaddingCache();
    layout.rebuildSubgroupRowCache();
    CHECK(selectionJoins(layout, 1, 1, 1, true, false), "the next group's track is in the next row");
    CHECK(!selectionJoins(layout, 1, 1, 1, true, true) && !selectionJoins(layout, 2, 2, -1, true, true), "an open album ends at its own rows");
    CHECK(selectionJoins(layout, 0, 0, 1, true, true) && !selectionJoins(layout, 0, 0, 1, false, true), "and joins inside");
}

void testCovers() {
    g_context = "covers";
    CHECK(coverRadius(32) == 2.5 && coverRadius(100) == 4.5 && coverRadius(400) == 7, "corners");
    const CoverFinish sheen = coverFinish({10, 20, 100, 100}, 2, true), fine = coverFinish({10, 20, 100, 100}, 0, false);
    CHECK(sheen.edgeWidth == 1 && sheen.edgeAlpha == 0.27 && sheen.edgeWhite == 1 && sheen.sheenEnd->x == 46 && sheen.sheenEnd->y == 46, "glass");
    CHECK(fine.edgeWidth == 2 && fine.edgeAlpha == 0.22 && fine.edgeWhite == 0.5 && !fine.sheenEnd, "the edge alone");
    CHECK_DOUBLE_EQ(kSheenAlpha, 0.19, "the sheen");
    CHECK(coverHasSheen(true, 90) && !coverHasSheen(true, 89) && !coverHasSheen(false, 200), "not on small ones");
    CHECK(is(glowSquare({6, 100, 64, 64}), -106, -12, 288, 288), "the glow");
    CHECK(washFade(500) == 160 && washFade(40) == 40, "the fade");
    const std::vector<uint8_t> mask = glowMask();
    CHECK_EQ(mask.size(), 4096, "64 by 64");
    CHECK_EQ(mask[0], 0, "black in the corner");
    CHECK_EQ(mask[32 * 64 + 32], 255, "white in the middle");
    CHECK_EQ(mask[32 * 64 + 48], 121, "half way out");
    CHECK_EQ(std::accumulate(mask.begin(), mask.end(), 0), 246036, "all of it, as recorded");
    CHECK(std::string(kEmptyListText) == "Playlist is empty" && emptyListFont() == textFont(14), "the empty list");
    CHECK(is({centredText({100, 20}, {0, 50, 300, 200}).x, centredText({100, 20}, {0, 50, 300, 200}).y, 1, 1}, 100, 140, 1, 1), "the empty list's text");
}

}  // namespace

int main() {
    testCells();
    testText();
    testHeadings();
    testMarks();
    testCovers();
    TEST_MAIN_END();
}
