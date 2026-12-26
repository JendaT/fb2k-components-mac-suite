#include "simplaylist/FileInfoText.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "common/Text.h"
using namespace jl;
using namespace std::string_literals;
using namespace jl::simplaylist;
using namespace jl::simplaylist::fileinfo;

namespace {
constexpr auto kNormal = ui::SizeVariant::Normal;
FileInfoText textOf(const FileInfoView& v, double letter = 10) {
    FixedTextMeasurer m(letter);
    return fileInfoText(v, kNormal, m);
}
std::string copiedOf(const FileInfoText& t, std::vector<TextRange> r) { return t.copied(r); }
// The selected part of the text's own UTF-16 units; ASCII texts only.
TextRange rangeOf(const FileInfoText& t, std::string_view part) {
    const auto at = t.text.find(part);
    CHECK(at != std::string::npos);
    return {text::utf16Length(std::string_view(t.text).substr(0, at)), text::utf16Length(part)};
}
FileInfoView plain() { return {.caption = "Selected", .sections = {{"Metadata", {{"TITLE", {"Song"}}, {"ARTIST", {"A", "B"}}}}, {"Location", {{"Path", {"/a"}}}}}, .finderPath = "/a"}; }
}

TEST(theTextAndItsRuns) {
    const FileInfoText t = textOf(plain());
    CHECK_EQ(t.text, "Metadata\nTITLE\tSong\nARTIST\tA\u2028B\nLocation\nPath\t/a");
    struct Want { RunKind kind; size_t at, length; ParagraphLook look; };
    const ParagraphLook row{.after = 3, .indent = 72};              // ARTIST is 60 wide, and 12 more
    const Want want[] = {{RunKind::Title, 0, 9, {.after = 4}}, {RunKind::Name, 9, 6, row}, {RunKind::Value, 15, 5, row}, {RunKind::Name, 20, 7, row}, {RunKind::Value, 27, 4, row},
                         {RunKind::Title, 31, 9, {.before = 10, .after = 4}}, {RunKind::Name, 40, 5, row}, {RunKind::Value, 45, 2, row}};
    CHECK_EQ(t.runs.size(), std::size(want));
    for (size_t i = 0; i < std::min(t.runs.size(), std::size(want)); ++i) {
        CHECK(t.runs[i].kind == want[i].kind && t.runs[i].paragraph == want[i].look);
        CHECK((t.runs[i].range == TextRange{want[i].at, want[i].length}));
    }
    CHECK(t.cuts.empty());
}
TEST(theNameColumnIsWithinItsLimits) {
    const auto indent = [](double letter) { return textOf(plain(), letter).runs[1].paragraph.indent; };
    CHECK_EQ(indent(1), 60.0);
    CHECK_EQ(indent(8.51), 64.0);                                  // 51.06, rounded up
    CHECK_EQ(indent(100), 172.0);
}
TEST(theNoticeAndNothing) {
    FileInfoView v{.notice = "Tag info not loaded yet", .emptyText = ""};
    FileInfoText t = textOf(v);
    CHECK_EQ(t.text, "Tag info not loaded yet");
    CHECK(t.runs.size() == 1 && t.runs[0].kind == RunKind::Notice && (t.runs[0].paragraph == ParagraphLook{.after = 6}));
    v.sections = {{"Location", {}}};
    t = textOf(v);
    CHECK(t.runs.size() == 2 && t.runs[1].paragraph.before == 10);
    t = textOf({});
    CHECK(t.text.empty() && t.runs.empty());
    CHECK_EQ(copiedOf(t, {{0, 5}}), "");
}
TEST(aValueStaysInItsParagraph) {
    struct Case { std::string value, shown; };
    for (const Case& c : {Case{"a\r\nb\nc\rd\te", "a\u2028b\u2028c\u2028d e"}, {"a\n\nb", "a\u2028\u2028b"}, {"\r\n", "\u2028"}, {"\xFF bad", ""}, {"a\0b"s, "a\0b"s},
                          // A line break under a combining mark stays, as the Mac's text search takes the two for one character.
                          {"a\n\u0301b\nc", "a\n\u0301b\u2028c"}, {"a\t\u0301", "a\t\u0301"}, {"a\n\u00E9", "a\u2028\u00E9"}}) {
        CHECK_EQ(textOf({.sections = {{"T", {{"n", {c.value}}}}}}).text, "T\nn\t" + c.shown);
    }
}
TEST(copying) {
    const FileInfoText t = textOf(plain());
    CHECK_EQ(copiedOf(t, {rangeOf(t, "ARTIST\tA\u2028B\nLoc")}), "ARTIST\tA\nB\nLoc");
    CHECK_EQ(copiedOf(t, {rangeOf(t, "on"), {3, 0}, rangeOf(t, "Path")}), "on\nPath");
    CHECK_EQ(copiedOf(t, {{0, SIZE_MAX}}), "Metadata\nTITLE\tSong\nARTIST\tA\nB\nLocation\nPath\t/a");
    CHECK_EQ(copiedOf(t, {{45, SIZE_MAX}}), "/a");
    CHECK_EQ(copiedOf(t, {{47, 1}, {SIZE_MAX, 5}}), "");
    const FileInfoText wide = textOf({.sections = {{"T", {{"n", {"\U0001F3B5x\u00E9"}}}}}});
    CHECK_EQ(copiedOf(wide, {{4, 2}}), "\U0001F3B5");
    CHECK_EQ(copiedOf(wide, {{6, 2}}), "x\u00E9");
}
TEST(aCutValueIsCopiedWhole) {
    const std::string first(kShownValueLimit + 1, 'x'), second = std::string(kShownValueLimit, 'y') + "\n\tz";
    const FileInfoText t = textOf({.sections = {{"T", {{"n", {first, second, "end"}}}}}});
    CHECK(t.cuts.size() == 2 && t.cuts[0].whole == first && t.cuts[1].whole == second);
    const TextRange more = rangeOf(t, " (1 more character)");
    CHECK_EQ(more.at, 4 + kShownValueLimit);
    CHECK(t.cuts[0].range.at == 4 && t.cuts[0].range.end() == more.end());
    CHECK_EQ(copiedOf(t, {{0, 5}}), "T\nn\t" + first);
    CHECK_EQ(copiedOf(t, {{more.at + 2, 1}}), first);
    CHECK_EQ(copiedOf(t, {{more.end() - 1, 3}}), first + "\n" + second);
    CHECK_EQ(copiedOf(t, {{more.end(), 1}}), "\n");
    CHECK_EQ(copiedOf(t, {{5, 1}, {9, 1}}), first + "\n" + first);  // two selected parts of one value: twice
    CHECK_EQ(copiedOf(t, {{0, SIZE_MAX}}), "T\nn\t" + first + "\n" + second + "\nend");
}
TEST(looks) {
    CHECK(sizeVariantOf(-4) == ui::SizeVariant::Compact && sizeVariantOf(1) == kNormal && sizeVariantOf(9) == ui::SizeVariant::Large);
    const double rows[] = {12, 13, 14}, titles[] = {11, 12, 13};
    for (int i = 0; i < 3; ++i) {
        const auto size = sizeVariantOf(i);
        CHECK_EQ(fontOf(RunKind::Value, size).size, rows[i]);
        CHECK(fontOf(RunKind::Notice, size).italic && fontOf(RunKind::Notice, size).size == rows[i]);
        CHECK(captionFont(size).size == titles[i] && captionFont(size).weight == 0);
        CHECK(fontOf(RunKind::Title, size).size == titles[i] && fontOf(RunKind::Title, size).weight == 600);
    }
    CHECK(emptyTextFont().size == 13 && emptyTextFont().weight == 0);
    CHECK(colourOf(RunKind::Title) == Role::Text && colourOf(RunKind::Value) == Role::Text);
    for (const auto k : {RunKind::Name, RunKind::More, RunKind::Notice}) CHECK(colourOf(k) == Role::SecondaryText);
}
TEST(whatShows) {
    PartsShown p = partsShown(plain(), true);
    CHECK(p.topRow && p.text && !p.emptyText && p.copyAll && p.showFile);
    p = partsShown(plain(), false);
    CHECK(!p.topRow && p.text && p.showFile);
    p = partsShown({.caption = "Playing"}, true);
    CHECK(p.topRow && !p.copyAll && !p.showFile);
    p = partsShown({.emptyText = "No track"}, true);
    CHECK(!p.topRow && !p.text && p.emptyText && !p.copyAll && !p.showFile);
}
TEST(places) {
    PartPlaces p = placeParts({360, 400}, kNormal, true, 13.2, 16);
    CHECK((p.topRow == Rect{0, 0, 360, 28}) && (p.copyAll == Rect{331, 3, 22, 22}) && (p.showFile == Rect{305, 3, 22, 22}));
    CHECK((p.caption == Rect{10, 7, 291, 14}) && (p.separator == Rect{0, 28, 360, 1}) && (p.text == Rect{0, 29, 360, 371}));
    CHECK((p.emptyText == Rect{10, 192, 340, 16}));
    p = placeParts({360, 400}, kNormal, false, 14, 15.5);
    CHECK((p.text == Rect{0, 0, 360, 400}) && p.separator.h == 0 && (p.emptyText == Rect{10, 192.25, 340, 16}));
    p = placeParts({30, 10}, ui::SizeVariant::Large, true, 14, 40);
    CHECK(p.caption.w == 0 && p.text.h == 0 && p.emptyText.y == 0 && emptyTextWidth(5) == 0);
}
TEST(theMenu) {
    std::vector<MenuItem> m = contextMenu(false, false);
    CHECK_EQ(m.size(), 5u);
    CHECK(m[0].title == "Copy" && !m[0].enabled && m[1].title == "Copy All" && m[1].enabled && m[2].title == "Copy Path" && m[2].enabled);
    CHECK(m[3].kind == MenuItem::Kind::Separator && m[4].title == "Show in Finder" && !m[4].enabled && m[4].id == static_cast<int>(Action::ShowFile));
    m = contextMenu(true, true, "Show in Explorer");
    CHECK(m[0].enabled && m[4].enabled && m[4].title == "Show in Explorer");
}
