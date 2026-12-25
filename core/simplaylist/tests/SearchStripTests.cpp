#include "simplaylist/SearchStrip.h"
#include "simplaylist/BrowsingPrefs.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/LocalScope.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace std::string_literals;
using namespace jl::simplaylist;

namespace {
struct Controls final : SearchStripControls {
    double promptWidth = 0;
    Size button(size_t, bool second) override { return second ? Size{60, 16} : Size{80, 16}; }
    double textHeight(size_t) override { return 14; }
    double promptHeight(size_t, double width) override { promptWidth = width; return width < 200 ? 28.5 : 14; }
    Size styleIcons() override { return {90, 18}; }
};
SearchStripLine source(std::string text, int64_t tag) { return {.text = std::move(text), .tag = tag}; }
SearchStripLine prompt() { return {.text = "Turn on?", .action = "Turn On", .tag = -3, .secondAction = "Not Now", .secondTag = -4, .prompt = true}; }
}

TEST(linesAndButtons) {
    Controls c;
    SearchStrip s;
    CHECK(s.heightFor(300, c) == 0 && s.place(300, c).lines.empty() && !s.border({300, 0}));
    s.lines = {source("Local", 0), source("Radio", 1)};
    s.lines[1].action = "Retry";
    s.lines[1].toolTip = "Why";
    CHECK_EQ(s.heightFor(300, c), 48.0);
    SearchStripPlaces p = s.place(300, c);
    CHECK((p.lines[0].text == Rect{12, 7, 276, 14}) && !p.lines[0].button && !p.lines[0].toolTip);
    CHECK((p.lines[1].button == Rect{208, 26, 80, 16}) && (p.lines[1].text == Rect{12, 27, 190, 14}) && (p.lines[1].toolTip == Rect{0, 24, 300, 20}));
    CHECK((s.border({300, 48}) == Rect{0, 47, 300, 1}));
    p = s.place(60, c);                                            // no room: from the inset, narrower
    CHECK((p.lines[1].button == Rect{12, 26, 36, 16}) && p.lines[1].text.w == 0);
}
TEST(theFirstLinesRightEnd) {
    Controls c;
    SearchStrip s{.lines = {source("Local", 0), source("Radio", 1)}};
    s.lines[0].toolTip = "Note";
    CHECK((s.place(300, c).spinner == Rect{274, 7, 14, 14}));
    s.styleIcons = true;
    SearchStripPlaces p = s.place(300, c);
    CHECK(p.lines[0].text.w == 180 && p.lines[1].text.w == 276 && (p.lines[0].toolTip == Rect{0, 4, 204, 20}));
    CHECK((p.styleIcons == Rect{198, 5, 90, 18}) && p.spinner.x == 178);
    s.spinning = true;
    CHECK_EQ(s.place(300, c).lines[0].text.w, 160.0);
    CHECK(!s.place(90, c).lines[0].toolTip && s.place(90, c).styleIcons.x == 12);
}
TEST(aPrompt) {
    Controls c;
    SearchStrip s{.lines = {source("Local", 0), prompt()}};
    CHECK_EQ(s.heightFor(300, c), 8 + 20 + 14 + 26.0);
    SearchStripPlaces p = s.place(300, c);
    CHECK((p.lines[1].text == Rect{12, 24, 276, 14}) && (p.lines[1].button == Rect{208, 44, 80, 16}) && (p.lines[1].secondButton == Rect{142, 44, 60, 16}));
    CHECK_EQ(s.heightFor(200, c), 8 + 20 + 29 + 26.0);
    s = {.lines = {prompt()}, .styleIcons = true};                 // first: short of the icons
    s.place(300, c);
    CHECK_EQ(c.promptWidth, 180.0);
    s.heightFor(10, c);
    CHECK_EQ(c.promptWidth, 1.0);
    SearchStripLine odd = source("Radio", 1);
    odd.secondAction = "Never";
    CHECK(!SearchStrip::hasSecondButton(odd));
}
TEST(clicks) {
    Controls c;
    const SearchStrip s{.lines = {source("Local", 0), source("Notice", -1), prompt(), source("Radio", 3)}};
    const auto at = [&](double x, double y) { return s.sourceAt({x, y}, 300, c); };
    CHECK(at(0, 4) == 0 && at(299, 23.9) == 0 && !at(5, 24) && !at(5, 50) && at(5, 84) == 3);
    CHECK(!at(5, 3.9) && !at(-1, 10) && !at(300, 10) && !at(5, 104));
    SearchStrip zero{.lines = {prompt()}};                         // a prompt is no source, whatever its number
    zero.lines[0].tag = 0;
    CHECK(!zero.sourceAt({5, 10}, 300, c));
    CHECK(s.lineAt({5, 24}, 300, c) == 1u && s.lineAt({5, 60}, 300, c) == 2u);
}
TEST(theLitLine) {
    SearchStrip s{.lines = {source("Local", 0), source("Radio: 2 tracks \u21B5", 1)}};
    CHECK(!s.litLineSpoken());
    s.lines[1].lit = true;
    CHECK(s.litLineSpoken() == "Radio: 2 tracks");
    s.lines[1].text = "Radio \u00B7 \u21B5 to show";
    CHECK(s.litLineSpoken() == "Radio \u00B7 Return to show");
    s.lines[1].text = "\u21B5";
    CHECK(s.litLineSpoken() == "Return");
    CHECK(SearchStrip::fontOf(s.lines[1]).weight == 500 && SearchStrip::fontOf(s.lines[0]).weight == 0 && SearchStrip::fontOf(s.lines[0]).role == FontRole::Small);
    CHECK(SearchStrip::buttonFont() == SearchStrip::fontOf(s.lines[0]));
    CHECK(SearchStrip::colourOf(s.lines[1]) == Role::Text && SearchStrip::colourOf(s.lines[0]) == Role::SecondaryText);
}
TEST(theStyleIcons) {
    static_assert(kDisplayStyleList == 0 && kDisplayStyleRows == 1 && kDisplayStyleGrid == 2 && std::size(kSearchStyleIcons) == kSearchStyleIconCount);
    CHECK(searchStyleIconOf(0) == 0 && searchStyleIconOf(2) == 2 && !searchStyleIconOf(-1) && !searchStyleIconOf(3));
    CHECK(kSearchStyleIcons[kDisplayStyleGrid].name == "Grid"s && kSearchStyleIcons[kDisplayStyleRows].toolTip == "Show the search view as Rows"s);
}
TEST(theMenu) {
    auto m = searchStripMenu(SearchMode::Preview, true);
    CHECK_EQ(m.size(), 6u);
    CHECK(m[0].command == SearchStripCommand::Preview && m[0].title == kSearchModeItems[0] && m[0].checked && m[0].toolTip.empty());
    CHECK(m[1].command == SearchStripCommand::Instant && !m[1].checked && m[1].toolTip == kSearchModeHint);
    CHECK(m[2].command == SearchStripCommand::None && m[4].command == SearchStripCommand::None);
    CHECK(m[3].command == SearchStripCommand::SplitLocal && m[3].checked && m[3].title == kSplitLocalTitle && m[3].toolTip == kSplitLocalToolTip);
    CHECK(m[5].command == SearchStripCommand::Preferences && !m[5].checked && m[5].title == "SimPlaylist Preferences\u2026");
    m = searchStripMenu(SearchMode::Instant, false);
    CHECK(!m[0].checked && m[1].checked && !m[3].checked);
}
