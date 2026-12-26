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
    const std::optional<PaintNote> note = notePaint({.id = 1, .words = words, .style = style, .lost = lost}, row, left, 1);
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
    CHECK_DOUBLE_EQ(noteHeight("plain", kDisplayStyleList, 22, 1, 15.3), 22, "List: a row");
    CHECK_DOUBLE_EQ(noteHeight("important", kDisplayStyleRows, 48, 1, 15.3), 28, "Rows: a heading");
    CHECK_DOUBLE_EQ(noteHeight("quiet", kDisplayStyleRows, 48, 2, 15.3), 32, "a large one");
    CHECK_DOUBLE_EQ(noteHeight("sticky", kDisplayStyleList, 22, 1, 15.3), 3 * 16 + 26, "sticky: three whole lines and the paper around them");
    CHECK_DOUBLE_EQ(noteHeight("sticky", kDisplayStyleRows, 48, 1, 15.3), 74, "in Rows too");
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
    CHECK(!notePaint({.words = "x", .style = "plain"}, {0, 0, 88, 22}, 84, 1), "no room");
    CHECK(notePaint({.words = "x", .style = "plain"}, {0, 0, 89, 22}, 84, 1).has_value(), "a little");
}

void testSticky() {
    g_context = "sticky";
    PaintNote note = painted("sticky", "one\ntwo", false, {0, 100, 400, 74});
    CHECK(note.sticky && note.words == "one\ntwo" && note.mark.empty() && note.fills.empty() && !note.rule, "its own lines");
    CHECK(note.font == stickyNoteFont(1), "its font");
    const StickyPaper &paper = *note.sticky;
    CHECK(paper.sheet[0] == (jl::Point{84, 105}) && paper.sheet[1] == (jl::Point{334, 105}) && paper.sheet[2] == (jl::Point{334, 155}) &&
              paper.sheet[3] == (jl::Point{320, 169}) && paper.sheet[4] == (jl::Point{84, 169}), "250 wide, without a corner");
    CHECK(paper.fold[0] == (jl::Point{334, 155}) && paper.fold[1] == (jl::Point{320, 155}) && paper.fold[2] == (jl::Point{320, 169}), "which is turned up");
    CHECK(paper.lines == (Rect{92, 113, 228, 48}), "three lines");
    CHECK(paper.clip == (Rect{84, 100, 316, 74}), "the shadow stays in the row");
    note = painted("sticky", "x", false, {0, 0, 200, 74});
    CHECK(note.sticky->sheet[1].x == 195, "a narrow panel narrows it");
    CHECK(!notePaint({.words = "x", .style = "sticky"}, {0, 0, 119, 74}, 84, 1), "no room");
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
    testToolTip();
    TEST_MAIN_END();
}
