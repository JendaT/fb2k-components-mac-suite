//
//  NoteLookTests.cpp
//  foo_simplaylist_mac
//
//  What a note between two tracks looks like in each style. The Mac's pixels are in Tests/SimPlaylistViewNotesTests.mm.
//

#include "TestHarness.h"
#include "simplaylist/NoteLook.h"

using namespace jl::simplaylist;
using jl::Rect;
using jl::Role;

namespace {

const std::string kPen = "\u270E\uFE0E ", kWarning = "\u26A0\uFE0E ";

PaintNote painted(const std::string &style, const std::string &words = "Keep this order", bool lost = false,
                  const Rect &row = {0, 100, 400, 22}, double left = 84) {
    const std::optional<PaintNote> note = notePaint({.id = 1, .words = words, .style = style, .lost = lost}, row, left, 1, 15.3);
    CHECK(note.has_value(), "painted");
    return note.value_or(PaintNote{});
}

void testStyles() {
    g_context = "the styles";
    std::string all;
    for (const NoteStyle &style : noteStyles()) all += std::string(style.name) + "=" + style.title + " ";
    CHECK(all == "plain=Plain sticky=Sticky Note heading=Heading highlight=Highlight important=Important quiet=Quiet ", "all of them");
}

void testHeights() {
    g_context = "heights";
    const auto height = [](const char *style, DisplayStyle in, double row, int64_t size, const NoteLook &look = {}) {
        return noteHeight({.style = style, .look = look}, in, row, size, 15.3);
    };
    CHECK_DOUBLE_EQ(height("plain", kDisplayStyleList, 22, 1), 22, "List: a row");
    CHECK_DOUBLE_EQ(height("important", kDisplayStyleRows, 48, 1), 28, "Rows: a heading");
    CHECK_DOUBLE_EQ(height("quiet", kDisplayStyleRows, 48, 2), 32, "a large one");
    CHECK_DOUBLE_EQ(height("sticky", kDisplayStyleList, 22, 1), 2 * 16 + 26, "sticky: two whole lines and the paper around them");
    CHECK_DOUBLE_EQ(height("sticky", kDisplayStyleRows, 48, 1), 58, "in Rows too");
    CHECK_DOUBLE_EQ(height("sticky", kDisplayStyleList, 22, 1, {.lines = 5}), 5 * 16 + 26, "as many as it has");
    CHECK_DOUBLE_EQ(height("sticky", kDisplayStyleList, 22, 1, {.lines = 5, .collapsed = true}), 22, "folded away: a row");
    CHECK_DOUBLE_EQ(height("sticky", kDisplayStyleRows, 48, 1, {.collapsed = true}), 28, "Rows: a heading");
    CHECK_DOUBLE_EQ(height("plain", kDisplayStyleList, 22, 1, {.lines = 5}), 22, "another style has no look");
    CHECK(stickyNoteFont(1) == textFont(13, 500), "in this font");
}

void testLine() {
    g_context = "one line";
    const Ink second{Role::SecondaryText, {}, 0};
    PaintNote note = painted("plain");
    CHECK(note.mark == kPen && note.words == "Keep this order" && note.font == textFont(13), "plain");
    CHECK(note.markInk == second && note.ink == Ink{} && note.fills.empty() && !note.rule && !note.sticky, "nothing under it");
    CHECK(note.left == 84 && note.row == (Rect{0, 100, 400, 22}), "from the covers on");
    const PaintNote later = painted("from a later version");
    CHECK(later.mark == kPen && later.ink == Ink{} && later.fills.empty(), "a style of a later version is plain");

    note = painted("heading");
    CHECK(note.mark.empty() && note.rule && note.font == textFont(13, 600) && note.fills.empty(), "a heading has a rule");

    note = painted("highlight");
    CHECK(note.mark.empty() && note.font == textFont(13) && note.ink == Ink{} && note.left == 92, "a highlight");
    CHECK(note.fills.size() == 1 && note.fills[0].box == (Rect{84, 102, 312, 18}) && note.fills[0].radius == 5 &&
              note.fills[0].mark == (MarkFill{MarkColour::Playing, 0.22, false}), "on yellow, which lets through what is behind");

    note = painted("important");
    CHECK(note.mark.empty() && note.font == textFont(13, 600) && note.ink == Ink{} && note.left == 94, "an important one");
    CHECK(note.fills.size() == 2 && note.fills[0].box == (Rect{84, 102, 312, 18}) && note.fills[0].ink == (Ink{Role::Red, 0.10, 0}) &&
              note.fills[1].box == (Rect{84, 102, 3, 18}) && note.fills[1].ink == (Ink{Role::Red, {}, 0}), "on red, with a bar");

    note = painted("quiet");
    CHECK(note.mark.empty() && note.ink == second && note.fills.empty(), "a quiet one");

    for (const NoteStyle &style : noteStyles()) CHECK(painted(style.name, "x", true, {0, 0, 400, 80}).mark == kWarning, "a lost one is marked");
    CHECK(painted("quiet", "a\nb\r\nc\u0085d\u2028e\u2029f\vg\fh \u2026").words == "a b  c d e f g h \u2026", "each line break is a space");
    CHECK(!notePaint({.words = "x", .style = "plain"}, {0, 0, 88, 22}, 84, 1, 15.3), "no room");
    CHECK(notePaint({.words = "x", .style = "plain"}, {0, 0, 89, 22}, 84, 1, 15.3).has_value(), "a little");
}

using jl::Point;

void testSticky() {
    g_context = "sticky";
    PaintNote note = painted("sticky", "one\ntwo", false, {0, 100, 400, 58});
    CHECK(note.sticky && note.words == "one\ntwo" && note.mark.empty() && note.fills.empty() && !note.rule, "its own lines");
    CHECK(note.font == stickyNoteFont(1), "its font");
    const StickyPaper paper = *note.sticky;
    CHECK(paper.sheet == (std::array{Point{84, 105}, Point{334, 105}, Point{334, 139}, Point{320, 153}, Point{84, 153}, Point{84, 153}}),
          "250 wide, without a corner");
    CHECK(paper.fold == (std::array{Point{334, 139}, Point{320, 139}, Point{320, 153}}), "which is turned up");
    CHECK(paper.sign.size() == 1 && paper.sign[0] == (std::array{Point{322, 114.5}, Point{329, 114.5}}), "a minus at the top right");
    CHECK(paper.lines == (Rect{92, 113, 224, 32}), "two lines, clear of it");
    CHECK(paper.clip == (Rect{84, 100, 255, 58}) && paper.shadow.blur == 3 && paper.writing.empty(), "the shadow stays in the row");
    note = painted("sticky", "x", false, {0, 0, 200, 58});
    CHECK(note.sticky->sheet[1].x == 195, "a narrow panel narrows it");
    CHECK(!notePaint({.words = "x", .style = "sticky"}, {0, 0, 125, 58}, 84, 1, 15.3), "no room");
    CHECK(notePaint({.words = "x", .style = "sticky"}, {0, 0, 126, 58}, 84, 1, 15.3).has_value(), "a little");

    g_context = "sticky, folded away";
    const std::optional<PaintNote> folded =
        notePaint({.words = "one\ntwo", .style = "sticky", .lost = true, .look = {.lines = 5, .collapsed = true}}, {0, 100, 400, 22}, 84, 1, 15.3);
    CHECK(folded && folded->sticky && folded->words == "one two" && folded->mark == kWarning, "on one line");
    if (!folded || !folded->sticky) return;
    const StickyPaper &shut = *folded->sticky;
    CHECK(shut.sheet[0] == (Point{84, 102}) && shut.sheet[2] == (Point{334, 120}) && shut.sheet[3] == shut.sheet[2] && !shut.fold, "a whole sheet");
    CHECK(shut.sign.size() == 2 && shut.sign[0][0] == (Point{322, 111.5}) && shut.sign[1] == (std::array{Point{325.5, 108}, Point{325.5, 115}}), "a plus");
    CHECK(shut.lines == (Rect{92, 103, 224, 16}) && shut.clip == (Rect{84, 100, 255, 22}) && shut.shadow.blur == 1, "in the middle of its row");
}

void testOver() {
    g_context = "over a track";
    const Rect track{0, 100, 400, 22};
    const NoteLook usual, folded{.collapsed = true};
    const Rect paper = stickyPaperOver(track, 84, 400, 1000, usual, 15.3, 0);
    CHECK(paper == (Rect{98, 102, 250, 48}), "at the right, clear of the durations");
    CHECK(stickyPaperOver(track, 84, 400, 1000, usual, 15.3, 1) == (Rect{84, 102, 234, 48}), "beside the one before it, as wide as there is room");
    CHECK(stickyPaperOver(track, 84, 400, 130, usual, 15.3, 0).y == 79, "up from the bottom of the list");
    CHECK(stickyPaperOver(track, 84, 400, 30, usual, 15.3, 0).y == 0, "not over its top");
    CHECK(stickyPaperOver(track, 84, 172, 1000, usual, 15.3, 0).empty() && !stickyPaperOver(track, 84, 173, 1000, usual, 15.3, 0).empty(), "no room");
    const Rect tag = stickyPaperOver(track, 84, 400, 1000, folded, 15.3, 1);
    CHECK(tag == (Rect{292, 102, 26, 18}), "a tag in the track's row");
    CHECK(stickyPaperOver({0, 100, 400, 48}, 84, 400, 1000, folded, 15.3, 0) == (Rect{322, 114, 26, 20}), "no higher than this");
    CHECK(stickyPaperOver(track, 84, 161, 1000, folded, 15.3, 0).empty() && !stickyPaperOver(track, 84, 162, 1000, folded, 15.3, 0).empty(), "no room for one");

    const std::optional<PaintNote> open = stickyPaint({.words = "x", .style = "sticky"}, paper, true, 1, 15.3);
    CHECK(open && open->sticky->sheet[2] == (Point{348, 150}) && open->sticky->sheet[4] == (Point{112, 150}) && open->sticky->sheet[5] == (Point{98, 136}),
          "its corner is at the left");
    CHECK(open && open->sticky->fold == (std::array{Point{98, 136}, Point{112, 136}, Point{112, 150}}) && !open->sticky->clip, "and its shadow falls on the rows");
    CHECK(open && open->sticky->lines == (Rect{112, 110, 218, 32}), "the words are clear of it");
    const std::optional<PaintNote> shut = stickyPaint({.words = "x", .style = "sticky", .lost = true, .look = folded}, tag, true, 1, 15.3);
    CHECK(shut && shut->sticky->writing == (std::vector<Rect>{{298, 107, 14, 1}, {298, 111, 14, 1}, {298, 115, 8, 1}}), "a tag has lines of writing");
    CHECK(shut && shut->words.empty() && shut->mark.empty() && shut->sticky->sign.empty() && !shut->sticky->fold, "and nothing else");
    CHECK(!stickyPaint({.words = "x", .style = "sticky"}, {}, true, 1, 15.3), "nothing without a paper");
}

void testParts() {
    g_context = "what the mouse is on";
    const Rect paper{100, 100, 200, 48};
    const NoteLook open, folded{.collapsed = true};
    const auto part = [&](Point at, bool over = false) { return stickyPartAt(paper, open, over, at); };
    CHECK(part({99, 120}) == NotePart::Beside && part({300, 120}) == NotePart::Beside && part({150, 120}) == NotePart::Body, "the paper");
    CHECK(part({283, 117}) == NotePart::Button && part({281, 117}) == NotePart::Body && part({283, 118}) == NotePart::Body, "its button");
    CHECK(part({287, 135}) == NotePart::Corner && part({101, 147}) == NotePart::Body, "its corner");
    CHECK(part({101, 147}, true) == NotePart::Corner && part({287, 135}, true) == NotePart::Body, "at the left over a track");
    CHECK(stickyPartAt(paper, folded, false, {150, 147}) == NotePart::Button && stickyPartAt(paper, folded, false, {99, 120}) == NotePart::Beside,
          "all of one folded away brings it back");
    CHECK(stickyPartAt({}, open, false, {0, 0}) == NotePart::Beside, "no paper");
}

void testToolTip() {
    g_context = "tool tip";
    CHECK(noteToolTip({.words = "First line\nand second"}) == "First line\nand second", "the whole text");
    CHECK(noteToolTip({.words = "Where?", .lost = true}) == "Where?\n\nThe track this note was next to is no longer here", "and why it's marked");
}

}  // namespace

int main() {
    testStyles();
    testHeights();
    testLine();
    testSticky();
    testOver();
    testParts();
    testToolTip();
    TEST_MAIN_END();
}
