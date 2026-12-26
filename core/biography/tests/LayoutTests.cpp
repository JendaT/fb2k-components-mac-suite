// fixtures/layouts.txt has what the Mac views did, one line each: "kind numbers | numbers". See ViewLayoutTests.mm there.
#include "biography/GalleryStrip.h"
#include "biography/Lightbox.h"
#include "biography/PanelLayout.h"
#include "biography/StatusLayout.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <fstream>
#include <map>
#include <sstream>
using namespace jl;
using namespace jl::biography;

namespace {
using Numbers = std::vector<double>;
struct Line { std::string text; Numbers in, out; };

std::map<std::string, std::vector<Line>> load() {
    std::map<std::string, std::vector<Line>> lines;
    std::ifstream file(JL_FIXTURES "/layouts.txt", std::ios::binary);
    std::string text;
    while (std::getline(file, text)) {
        std::istringstream words(text);
        std::string kind, word;
        words >> kind;
        Line line{text, {}, {}};
        bool after = false;
        while (words >> word) {
            if (word == "|") { after = true; continue; }
            const auto number = num::parseDouble(word);
            CHECK(number.has_value());
            (after ? line.out : line.in).push_back(number.value_or(0));
        }
        lines[kind].push_back(line);
    }
    return lines;
}

const std::vector<Line>& lines(const std::string& kind, std::size_t count) {
    static const auto all = load();
    static const std::vector<Line> none;
    const auto it = all.find(kind);
    const auto& found = it == all.end() ? none : it->second;
    CHECK_EQ(found.size(), count);
    return found;
}

void add(Numbers& out, const Rect& r) { out.insert(out.end(), {r.x, r.y, r.w, r.h}); }
void add(Numbers& out, Point p) { out.insert(out.end(), {p.x, p.y}); }

// A Mac view turns a negative width or height round, and the recorded frames are those of views.
Rect asFrame(Rect r) {
    if (r.w < 0) r = {r.x + r.w, r.y, -r.w, r.h};
    if (r.h < 0) r = {r.x, r.y + r.h, r.w, -r.h};
    return r;
}

void compare(const Numbers& got, const Line& line, double tolerance = 0) {
    CHECK_EQ(got.size(), line.out.size());
    if (got.size() != line.out.size()) { std::printf("  %s\n", line.text.c_str()); return; }
    for (std::size_t i = 0; i < got.size(); ++i) {
        CHECK_NEAR(got[i], line.out[i], tolerance);
        if (std::fabs(got[i] - line.out[i]) > tolerance) std::printf("  number %d of %s\n", static_cast<int>(i), line.text.c_str());
    }
}
}

TEST(emptyAndLoading) {
    for (const auto& [kind, side] : {std::pair{"empty", kEmptyIconSide}, std::pair{"loading", kSpinnerSide}}) {
        for (const Line& l : lines(kind, 10)) {
            const auto layout = pictureAndText({l.in[0], l.in[1]}, side, {l.in[2], l.in[3]});
            Numbers got;
            add(got, layout.picture);
            add(got, layout.text);
            compare(got, l);
        }
    }
}

TEST(messagesInANarrowPanel) {
    CHECK_EQ(messageWidth(220), 196.0);
    CHECK_EQ(messageWidth(10), 0.0);
    const auto layout = pictureAndText({220, 300}, kEmptyIconSide, {messageWidth(220), 48});
    CHECK(layout.text == Rect(12, 96, 196, 48) && layout.picture == Rect(86, 156, 48, 48));
}

TEST(error) {
    for (const Line& l : lines("error", 5)) {
        const auto layout = textAndButton({l.in[0], l.in[1]}, {l.in[2], l.in[3]}, {l.in[4], l.in[5]});
        Numbers got;
        add(got, layout.text);
        add(got, layout.button);
        compare(got, l);
    }
    CHECK(centredStack({100, 100}, {}, 8).empty());
}

TEST(panel) {
    for (const Line& l : lines("panel", 40)) {
        const auto layout = panelLayout({l.in[0], l.in[1]}, l.in[2] != 0 ? std::optional(l.in[2]) : std::nullopt, l.in[3] != 0, l.in[4]);
        Numbers got;
        for (const Rect& r : {layout.bottomBar, layout.gallery, layout.text}) add(got, asFrame(r));
        compare(got, l);
        CHECK_EQ(layout.lineWidth, std::max(0.0, l.in[0] - 24));
    }
    CHECK_EQ(kMaxTags, 10);
}

// First the tags go, then the pictures, never the credit.
TEST(lowPanels) {
    const auto roomy = panelLayout({380, 600}, 13, true, 120);
    CHECK(roomy.tags && roomy.gallery == Rect(0, 480, 380, 120) && roomy.text == Rect(0, 60, 380, 420));
    const auto low = panelLayout({280, 200}, 13, true, 120);
    CHECK(!low.tags && low.gallery.h == 0 && low.bottomBar == Rect(0, 0, 280, 34) && low.text == Rect(0, 34, 280, 166));
    const auto lower = panelLayout({280, 214}, 13, true, 120);     // the text has its 60 without the tags
    CHECK(!lower.tags && lower.gallery.h == 120 && lower.text == Rect(0, 34, 280, 60));
    CHECK(panelLayout({280, 240}, 13, true, 120).tags && !panelLayout({280, 239}, 13, true, 120).tags);
    CHECK(panelLayout({280, 213}, 13, false, 120).gallery.h == 0);
    const auto drawer = panelLayout({220, 120}, 26, true, 120);    // the lowest one of JL Shell
    CHECK(!drawer.tags && drawer.gallery.h == 0 && drawer.bottomBar == Rect(0, 0, 220, 46) && drawer.text == Rect(0, 46, 220, 74));
    for (double h = 0; h < 260; ++h) {
        const auto l = panelLayout({220, h}, 26, true, 120);
        CHECK(l.text.h >= 0 && l.text.y == l.bottomBar.h && l.gallery.y == l.text.y + l.text.h && l.gallery.y + l.gallery.h == h);
        CHECK(h < 106 || l.text.h >= 60);
        const auto bar = bottomBarLayout({220, l.bottomBar.h}, 26, l.tags);
        CHECK(bar.credit && bar.credit->y >= 0 && (h < 26 || bar.credit->y + 26 <= l.bottomBar.h));
    }
}

TEST(bottomBar) {
    for (const Line& l : lines("bar", 20)) {
        const auto layout = bottomBarLayout({l.in[0], l.in[1]}, l.in[2] >= 0 ? std::optional(l.in[2]) : std::nullopt, l.in[3] != 0);
        Numbers got;
        if (layout.credit) add(got, asFrame(*layout.credit));
        if (layout.tags) add(got, asFrame(*layout.tags));
        compare(got, l);
    }
}

TEST(creditInTwoLines) {
    CHECK_EQ(creditWidth(220), 196.0);
    CHECK_EQ(creditWidth(20), 60.0);
    const auto layout = panelLayout({220, 400}, 26, true, 120);
    CHECK(layout.bottomBar == Rect(0, 0, 220, 72) && layout.text == Rect(0, 72, 220, 208));
    const auto bar = bottomBarLayout({220, 72}, 26, true);
    CHECK(bar.credit == Rect(12, 38, 196, 26) && bar.tags == Rect(12, 12, 196, 22));
    CHECK_EQ(bottomBarHeight(12, false), bottomBarHeight(14, false));   // one line, whatever the font
}

TEST(logos) {
    CHECK(fittedImage({480, 120}, {120, 100}) == Rect(8, 45, 104, 26));
    CHECK(fittedImage({40, 20}, {120, 100}) == Rect(40, 48, 40, 20));   // never enlarged
}

TEST(groundsOfLogos) {
    const auto logo = [](std::initializer_list<std::array<std::uint8_t, 4>> pixels) {
        std::vector<std::uint8_t> all;
        for (const auto& p : pixels) all.insert(all.end(), p.begin(), p.end());
        return needsLightGround(all);
    };
    const std::array<std::uint8_t, 4> black{0, 0, 0, 255}, white{255, 255, 255, 255}, clear{0, 0, 0, 0}, darkBlue{10, 10, 90, 255}, faintWhite{128, 128, 128, 128}, red{220, 30, 30, 255};
    CHECK(logo({black}) && logo({darkBlue}) && logo({clear, clear, black}));
    CHECK(!logo({white}) && !logo({faintWhite}) && !logo({clear}) && !logo({}));
    CHECK(logo({black, black, white}) && !logo({black, white, white}));
    CHECK(!logo({red, white}) && logo({red, black}));
}

TEST(captions) {
    CHECK(captionBand({120, 100}) == Rect(0, 0, 120, 16));
    CHECK(captionText({120, 100}, 12) == Rect(5, 2, 110, 12));
    CHECK(captionBand({120, 10}) == Rect(0, 0, 120, 10));
}

TEST(strip) {
    for (const Line& l : lines("strip", 23)) {
        const auto count = static_cast<std::size_t>(l.in[2]);
        Numbers got;
        for (const Rect& r : stripItems(l.in[1], count)) add(got, r);
        const Size content = stripContentSize({l.in[0], l.in[1]}, count);
        got.insert(got.end(), {content.w, content.h});
        compare(got, l);
    }
    CHECK_EQ(stripHeight(false, 0), 0.0);
    CHECK_EQ(stripHeight(false, 1), 120.0);
    CHECK_EQ(stripHeight(true, 0), 120.0);
    CHECK_EQ(kSkeletonCount, 3);
    CHECK(placeholderIcon({120, 100}) == Rect{48, 38, 24, 24});
}

TEST(keyboardInTheStrip) {
    CHECK(stripFocus(Key::Right, 0, 3) == 1u && stripFocus(Key::Right, 2, 3) == 2u);
    CHECK(stripFocus(Key::Left, 2, 3) == 1u && stripFocus(Key::Left, 0, 3) == 0u);
    CHECK(stripFocus(Key::Home, 2, 3) == 0u && stripFocus(Key::End, 0, 3) == 2u);
    CHECK(!stripFocus(Key::Up, 0, 3) && !stripFocus(Key::Character, 0, 3) && !stripFocus(Key::Right, 0, 0));
}

TEST(wheelOverTheStrip) {
    CHECK(wheelScroll(100, {.dy = -2}, 320, 1000) == 180.0 && wheelScroll(100, {.dy = 1}, 320, 1000) == 60.0);
    CHECK(wheelScroll(100, {.dy = -0.1}, 320, 1000) == 140.0);     // a slow turn
    CHECK(wheelScroll(20, {.dy = 3}, 320, 1000) == 0.0 && wheelScroll(670, {.dy = -3}, 320, 1000) == 680.0);
    CHECK(wheelScroll(0, {.dy = -3}, 320, 320) == 0.0);
    CHECK(!wheelScroll(100, {.dy = -2, .precise = true}, 320, 1000) && !wheelScroll(100, {.dx = 2}, 320, 1000) && !wheelScroll(100, {}, 320, 1000));
}

TEST(fadingEdges) {
    CHECK(stripFades(0, 320, 320) == (StripFades{0, 0}) && stripFades(0, 320, 1000) == (StripFades{0, 24}));
    CHECK(stripFades(300, 320, 1000) == (StripFades{24, 24}) && stripFades(680, 320, 1000) == (StripFades{24, 0}));
    CHECK(stripFades(6, 320, 330) == (StripFades{6, 4}));          // it grows with what is hidden
    CHECK(stripFades(-30, 320, 1000) == (StripFades{0, 24}) && stripFades(5, 0, 100) == (StripFades{0, 0}));
}

TEST(thumbnailsToLoad) {
    for (const Line& l : lines("loads", 20)) {
        const auto items = stripItems(l.in[1], static_cast<std::size_t>(l.in[2]));
        Numbers got;
        for (std::size_t i = 0; i < items.size(); ++i)
            if (loadsThumbnail(items[i], {0, 0, l.in[0], l.in[1]})) got.push_back(static_cast<double>(i));
        compare(got, l);
    }
    const auto items = stripItems(120, 12);
    CHECK(loadsThumbnail(items[2], {2 * 128 + 12 + 120 + 255, 0, 100, 120}));   // scrolled: also what lies behind
    CHECK(!loadsThumbnail(items[2], {2 * 128 + 12 + 120 + 256, 0, 100, 120}));
    CHECK(!loadsThumbnail(items[0], {0, 0, 100, 0}));                           // nothing is in sight in a strip without height
}

TEST(whenThumbnailsAreAskedFor) {
    ThumbnailLoads loads;
    const MonoTime start = std::chrono::hours(1);
    CHECK(loads.begin("a", start) && loads.begin("b", start));
    CHECK(!loads.begin("a", start + std::chrono::hours(1)));       // under way, or there
    loads.failed("a", start);
    CHECK(!loads.begin("a", start + std::chrono::seconds(9)));
    CHECK(loads.begin("a", start + std::chrono::seconds(10)));
    CHECK(!loads.begin("a", start + std::chrono::seconds(30)));
    CHECK(!loads.begin("b", start + std::chrono::seconds(30)));
    // Again and again: 20, 40, 80, 160 seconds, and never more than 300.
    CHECK(!loads.retryAt("a") && !loads.retryAt("c"));
    for (const int wait : {20, 40, 80, 160, 300, 300, 300}) {
        loads.failed("a", start);
        CHECK(loads.retryAt("a") == start + std::chrono::seconds(wait));
        CHECK(loads.begin("a", start + std::chrono::seconds(wait)));
        CHECK(!loads.retryAt("a"));
    }
    loads.clear();
    CHECK(loads.begin("a", start));
    loads.failed("a", start);
    CHECK(loads.retryAt("a") == start + std::chrono::seconds(10));
    loads.clear();
    CHECK(loads.begin("a", start));
    loads.failed("b", start);                                      // late, for a picture that isn't in the strip any more
    CHECK(loads.begin("b", start));
}

TEST(crop) {
    for (const Line& l : lines("crop", 7)) {
        Numbers got;
        add(got, thumbnailCrop({l.in[0], l.in[1]}, {l.in[2], l.in[3]}));
        compare(got, l, 1e-9);
    }
}

TEST(clickOrDrag) {
    for (const Line& l : lines("tap", 8)) CHECK_EQ(isClick({l.in[0], l.in[1]}, {l.in[2], l.in[3]}), l.out[0] != 0);
}

TEST(lightboxLayout) {
    for (const Line& l : lines("image", 18)) {
        LightboxLayout layout;
        layout.update({l.in[0], l.in[1]}, Size{l.in[2], l.in[3]});
        Numbers got;
        add(got, layout.image());
        compare(got, l);
    }
    for (const Line& l : lines("arrows", 3)) {
        LightboxLayout layout;
        layout.update({l.in[0], l.in[1]}, std::nullopt);
        Numbers got;
        add(got, layout.leftArrow());
        add(got, layout.rightArrow());
        for (const Point p : arrowPoints(layout.leftArrow(), true)) add(got, p);
        for (const Point p : arrowPoints(layout.rightArrow(), false)) add(got, p);
        compare(got, l);
    }
    for (const Line& l : lines("busy", 3)) {
        Numbers got;
        add(got, messageAt({l.in[0], l.in[1]}, {l.in[2], l.in[3]}));
        compare(got, l);
    }
    for (const Line& l : lines("counter", 3)) {
        Numbers got;
        add(got, counterAt({l.in[0], l.in[1]}, {l.in[2], l.in[3]}));
        compare(got, l);
    }
}

TEST(lightboxClicks) {
    for (const Line& l : lines("click", 128)) {
        LightboxLayout layout;
        const Point at{l.in[6], l.in[7]};
        const bool left = l.in[4] != 0, right = l.in[5] != 0;
        CHECK(layout.click(at, left, right) == LightboxAction::Close);          // before the first update
        layout.update({l.in[0], l.in[1]}, l.in[2] > 0 ? std::optional(Size{l.in[2], l.in[3]}) : std::nullopt);
        const LightboxAction action = layout.click(at, left, right);
        CHECK_EQ(static_cast<int>(action), l.out[0]);
        const bool onArrow = action == LightboxAction::Previous || action == LightboxAction::Next;
        CHECK(layout.arrowAt(at, left, right) == (onArrow ? action : LightboxAction::None));
    }
}

TEST(lightboxCredit) {
    const Size area{1440, 900};
    CHECK_EQ(LightboxLayout::creditWidth(area), 1280.0);
    CHECK_EQ(LightboxLayout::creditWidth({220, 300}), 100.0);
    LightboxLayout layout;
    layout.update(area, Size{640, 480}, Size{1280, 30});           // it fits without making room
    CHECK(layout.image() == Rect(400, 229, 640, 480) && layout.credit() == Rect(80, 191, 1280, 30));
    CHECK(layout.click({720, 200}, true, true) == LightboxAction::Credit);
    CHECK(layout.click({720, 225}, true, true) == LightboxAction::Close);
    layout.update(area, Size{2000, 2000}, Size{1280, 30});         // the counter and the upper margin stay free
    CHECK(layout.credit().y == 40 && layout.image().y == 78 && layout.image().bottom() == 860);
    layout.update(area, std::nullopt, Size{1280, 30});             // nobody's picture while the next one loads
    CHECK(layout.credit().empty());
    CHECK(layout.click({720, 50}, true, true) == LightboxAction::Close);
}

TEST(lightboxWhileLoading) {
    LightboxLayout layout;
    layout.update({1440, 900}, Size{640, 480});
    const Rect before = layout.image();
    layout.update({1440, 900}, std::nullopt);
    CHECK(layout.image() == before);
    CHECK(layout.click({720, 450}, true, true) == LightboxAction::None);
}

TEST(lightboxKeys) {
    using enum LightboxAction;
    CHECK(lightboxKey(Key::Left, true, true) == Previous);
    CHECK(lightboxKey(Key::Left, false, true) == None);
    CHECK(lightboxKey(Key::Right, true, true) == Next);
    CHECK(lightboxKey(Key::Right, true, false) == None);
    CHECK(lightboxKey(Key::Escape, false, false) == Close);
    CHECK(lightboxKey(Key::Space, true, true) == None);
}

TEST(lightboxPosition) {
    using Indexes = std::vector<std::size_t>;
    LightboxPosition p(9, 3);
    CHECK_EQ(p.index(), 2);
    CHECK_EQ(p.counter(), "3 / 3");
    CHECK(p.hasPrevious() && !p.hasNext() && !p.next());
    CHECK(p.neighbours() == Indexes{1});
    CHECK(p.previous());
    CHECK_EQ(p.counter(), "2 / 3");
    CHECK(p.neighbours() == (Indexes{0, 2}));
    CHECK(p.previous() && !p.previous());
    CHECK_EQ(p.index(), 0);
    CHECK(p.neighbours() == Indexes{1});
    CHECK(p.next());
    CHECK_EQ(p.index(), 1);

    LightboxPosition none(0, 0);
    CHECK(!none.hasPrevious() && !none.hasNext() && !none.next() && none.neighbours().empty());
    CHECK_EQ(LightboxPosition(0, 1).counter(), "1 / 1");
}

TEST(way_back) {
    const BackLayout none = backLayout({320, 400}, false), some = backLayout({320, 400}, true);
    CHECK(none.rest == jl::Rect(0, 0, 320, 400));
    CHECK(some.button == jl::Rect(12, 376, 296, 24) && some.rest == jl::Rect(0, 0, 320, 376));
    const BackLayout low = backLayout({10, 10}, true);             // nothing negative
    CHECK(low.button == jl::Rect(12, 0, 0, 10) && low.rest == jl::Rect(0, 0, 10, 0));
}
