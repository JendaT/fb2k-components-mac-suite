//
//  HeroLayoutTests.cpp
//
//  The Hero view's geometry (album_art/HeroLayout.h): the mode and size class at
//  the edges of each threshold, then a sweep of sizes, aspects, image counts
//  and text that checks the rules hold everywhere: the cover is never
//  stretched or cropped, text never overlaps it and keeps the shadow rule's
//  distance, dots only with two or more images, rects on 0.5 pt, the same
//  input gives the same output. Last the rough sizes the design gave for a
//  sidebar, a middle-column page and a wide page.
//

#include "album_art/HeroLayout.h"
#include "common/tests/Check.h"

#include <cmath>
#include <cstdio>
#include <cstring>

using namespace jl::album_art;

namespace {

HeroLayoutInput input(double w, double h, double aspect = 1, int pages = 1) {
    HeroLayoutInput in;
    in.width = w;
    in.height = h;
    in.imageAspect = aspect;
    in.pageCount = pages;
    return in;
}

HeroMode modeOf(double w, double h) { return heroLayout(input(w, h)).mode; }
HeroClass classOf(double w, double h) { return heroLayout(input(w, h)).sizeClass; }

bool onHalf(double v) { return std::fabs(v * 2 - std::round(v * 2)) < 1e-9; }
bool rectOnHalf(const HeroRect& r) { return onHalf(r.x) && onHalf(r.y) && onHalf(r.w) && onHalf(r.h); }

bool intersects(const HeroRect& a, const HeroRect& b) {
    if (a.empty() || b.empty()) return false;
    return a.x < b.maxX() && b.x < a.maxX() && a.y < b.maxY() && b.y < a.maxY();
}

bool sameRect(const HeroRect& a, const HeroRect& b) {
    return a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h;
}

bool sameLayout(const HeroLayout& a, const HeroLayout& b) {
    return a.mode == b.mode && a.sizeClass == b.sizeClass && sameRect(a.cover, b.cover) && sameRect(a.title, b.title) &&
           sameRect(a.artist, b.artist) && sameRect(a.album, b.album) && sameRect(a.dots, b.dots) &&
           sameRect(a.arrowPrevious, b.arrowPrevious) && sameRect(a.arrowNext, b.arrowNext) &&
           sameRect(a.backdrop, b.backdrop) && a.coverRadius == b.coverRadius && a.shadowRadius == b.shadowRadius &&
           a.textWidth == b.textWidth && a.showDots == b.showDots && a.showArrows == b.showArrows &&
           a.textHidden == b.textHidden;
}

TEST(modes) {
    // Row
    CHECK(modeOf(220, 110) == HeroMode::Row);  // 220x110 is a row
    CHECK(modeOf(320, 160) == HeroMode::Row);  // 320x160 is a row
    CHECK(modeOf(1200, 40) == HeroMode::Row);  // a 40 pt strip is a row
    CHECK(modeOf(219, 100) == HeroMode::Tiny);  // 219 wide is too narrow for a row
    CHECK(modeOf(319, 160) != HeroMode::Row);  // W < 2H is not a row
    CHECK(modeOf(400, 161) != HeroMode::Row);  // H > 160 is not a row
    // Tiny
    CHECK(modeOf(119, 300) == HeroMode::Tiny);  // W < 120 is tiny
    CHECK(modeOf(200, 119) == HeroMode::Tiny);  // H < 120 and W < 2H is tiny
    CHECK(modeOf(120, 120) == HeroMode::Stacked);  // 120x120 is stacked
    CHECK(modeOf(0, 0) == HeroMode::Tiny);  // nothing is tiny
    // Classes
    CHECK(classOf(299, 500) == HeroClass::Small);  // W < 300 is small
    CHECK(classOf(500, 299) == HeroClass::Small);  // H < 300 is small
    CHECK(classOf(300, 300) == HeroClass::Medium);  // 300x300 is medium
    CHECK(classOf(639, 440) == HeroClass::Medium);  // 639 wide is medium
    CHECK(classOf(640, 439) == HeroClass::Medium);  // 439 tall is medium
    CHECK(classOf(640, 440) == HeroClass::Large);  // 640x440 is large
    // SideBySide
    CHECK(modeOf(560, 400) == HeroMode::SideBySide);  // 560x400 is side by side
    CHECK(modeOf(559, 399) == HeroMode::Stacked);  // 559 wide is stacked
    CHECK(modeOf(560, 401) == HeroMode::Stacked);  // W < 1.4H is stacked
    CHECK(modeOf(1100, 640) == HeroMode::SideBySide);  // a wide page is side by side
    CHECK(modeOf(580, 299) == HeroMode::Stacked);  // small is never side by side
    HeroLayoutInput noText = input(1100, 640);
    noText.hasTitle = noText.hasArtist = noText.hasAlbum = false;
    CHECK(heroLayout(noText).mode == HeroMode::Stacked);  // with no text at all the cover is centred
}

TEST(margins) {
    CHECK_EQ(heroLayout(input(240, 300)).margin, 14);  // sidebar margin
    CHECK_EQ(heroLayout(input(150, 150)).margin, 12);  // margin floor 12
    CHECK_EQ(heroLayout(input(1600, 1200)).margin, 32);  // margin cap 32
    CHECK_EQ(heroLayout(input(100, 100)).margin, 8);  // tiny margin 8
    CHECK_EQ(heroLayout(input(400, 40)).margin, 6);  // row margin floor 6
    CHECK_EQ(heroLayout(input(400, 150)).margin, 12);  // row margin cap 12
    const HeroLayout large = heroLayout(input(1100, 640));
    CHECK_EQ(large.titleFont.size, 30);  // large title 30
    CHECK(large.titleFont.weight == HeroWeight::Bold);  // large title bold
    CHECK_EQ(large.artistFont.size, 18);  // large artist 18
    CHECK(large.artistFont.weight == HeroWeight::Medium);  // large artist medium
    const HeroLayout medium = heroLayout(input(440, 560));
    CHECK_EQ(medium.titleFont.size, 20);  // medium title 20
    CHECK_EQ(medium.albumFont.size, 13);  // medium album 13
    const HeroLayout narrow = heroLayout(input(240, 300));
    CHECK_EQ(narrow.titleFont.size, 14);  // small title 14
    const HeroLayout row = heroLayout(input(400, 80));
    CHECK_EQ(row.titleFont.size, 13);  // row title 13
    CHECK(!row.album.empty());  // row keeps the album from 72 tall
    CHECK(heroLayout(input(400, 71)).album.empty());  // row drops the album under 72
}

TEST(titleLines) {
    HeroLayoutInput in = input(1100, 640);
    const HeroLayout one = heroLayout(in);
    in.titleLines = 2;
    const HeroLayout two = heroLayout(in);
    CHECK_EQ(one.titleLines, 1);  // one line by default
    CHECK_EQ(two.titleLines, 2);  // large gives a second line when asked
    CHECK_EQ(two.title.h, 72);  // two lines of 36
    CHECK_EQ(two.album.maxY(), one.album.maxY());  // the block's bottom stays level with the cover's
    HeroLayoutInput mediumTwo = input(440, 560);
    mediumTwo.titleLines = 2;
    CHECK_EQ(heroLayout(mediumTwo).titleLines, 1);  // medium keeps one line
}

TEST(dotsAndArrows) {
    const HeroLayout one = heroLayout(input(440, 560, 1, 1));
    const HeroLayout three = heroLayout(input(440, 560, 1, 3));
    CHECK(!one.showDots);  // no dots with one image
    CHECK(!one.showArrows);  // no arrows with one image
    CHECK(three.showDots);  // dots with three images
    CHECK(three.showArrows);  // arrows with three images
    CHECK_EQ(three.dotCount, 3);  // three dots
    CHECK_EQ(three.dots.w, 42);  // three dots 14 apart
    CHECK_EQ(three.dots.h, 14);  // dots row 14 tall
    CHECK_EQ(three.dots.y - three.cover.maxY(), 10);  // dots 10 under the cover
    CHECK(std::fabs(three.dots.midX() - three.cover.midX()) <= 0.5);  // dots centred on the cover
    // the dots row takes room from a cover its height limits
    CHECK(heroLayout(input(440, 480, 1, 3)).cover.h < heroLayout(input(440, 480, 1, 1)).cover.h);
    const HeroRect d1 = heroDotRect(three, 1);
    CHECK_EQ(d1.w, 14);  // dot target 14 wide
    CHECK_EQ(d1.x, three.dots.x + 14);  // second dot 14 along
    CHECK(heroDotRect(three, 3).empty());  // no fourth dot
    CHECK(heroDotRect(one, 0).empty());  // no dot without dots
    const HeroLayout narrow = heroLayout(input(240, 300, 1, 2));
    CHECK_EQ(narrow.dots.y - narrow.cover.maxY(), 8);  // dots 8 under the cover in small
    CHECK_EQ(three.arrowPrevious.x, three.cover.x + 10);  // previous arrow 10 inside
    CHECK_EQ(three.arrowNext.maxX(), three.cover.maxX() - 10);  // next arrow 10 inside
    CHECK_EQ(three.arrowPrevious.w, 28);  // arrow 28
    CHECK(std::fabs(three.arrowPrevious.midY() - three.cover.midY()) <= 0.5);  // arrows centred on the cover
    CHECK(!heroLayout(input(400, 100, 1, 3)).showDots);  // no dots in a row
    CHECK(!heroLayout(input(400, 100, 1, 3)).showArrows);  // no arrows in a row
    CHECK(!heroLayout(input(110, 110, 1, 3)).showDots);  // no dots when tiny
    CHECK(!heroLayout(input(140, 170, 1, 3)).showArrows);  // no arrows on a cover under 120
}

TEST(hiddenText) {
    CHECK(heroLayout(input(100, 100)).textHidden);  // tiny hides the text
    const HeroLayout cramped = heroLayout(input(200, 125));
    CHECK(cramped.mode == HeroMode::Stacked);  // 200x125 is stacked
    CHECK(cramped.textHidden);  // a cover under 48 drops the text
    CHECK(cramped.title.empty());  // no title rect when hidden
    CHECK(!heroLayout(input(240, 300)).textHidden);  // a sidebar keeps its text
    HeroLayoutInput titleOnly = input(440, 560);
    titleOnly.hasArtist = titleOnly.hasAlbum = false;
    const HeroLayout t = heroLayout(titleOnly);
    CHECK(t.artist.empty() && t.album.empty());  // empty lines collapse
    CHECK(!t.title.empty());  // the title stays
    HeroLayoutInput noArtist = input(440, 560);
    noArtist.hasArtist = false;
    const HeroLayout na = heroLayout(noArtist);
    CHECK_EQ(na.album.y, na.title.maxY() + 2);  // the album moves up under the title
}

TEST(roughSizes) {
    const HeroLayout sidebar = heroLayout(input(240, 300));
    CHECK(sidebar.mode == HeroMode::Stacked && sidebar.sizeClass == HeroClass::Small);  // sidebar: stacked small
    CHECK(sidebar.cover.w >= 185 && sidebar.cover.w <= 210);  // sidebar cover about 190-210
    const HeroLayout page = heroLayout(input(440, 560));
    CHECK(page.mode == HeroMode::Stacked && page.sizeClass == HeroClass::Medium);  // page: stacked medium
    CHECK(page.cover.w >= 380 && page.cover.w <= 392);  // page cover about 388
    const HeroLayout wide = heroLayout(input(1100, 640));
    CHECK(wide.mode == HeroMode::SideBySide && wide.sizeClass == HeroClass::Large);  // wide: side by side large
    CHECK(wide.cover.w >= 490 && wide.cover.w <= 510);  // wide cover about 500
    CHECK_EQ(wide.cover.maxX(), 1100 - wide.margin);  // the cover's right edge at W - m
    CHECK_EQ(wide.title.x, wide.margin);  // text starts at m
    CHECK(wide.align == HeroAlign::Left);  // side by side is left-aligned
    CHECK(page.align == HeroAlign::Center);  // stacked is centred
    CHECK_EQ(wide.album.maxY(), wide.cover.maxY());  // text bottom level with the cover's
    CHECK(wide.textWidth <= 520);  // text column at most 520
    printf("  sidebar 240x300: cover %.1f, page 440x560: cover %.1f, wide 1100x640: cover %.1f\n", sidebar.cover.w,
           page.cover.w, wide.cover.w);
}

TEST(backdrop) {
    const HeroLayout wide = heroLayout(input(1100, 640));
    CHECK_EQ(wide.backdrop.w, wide.backdrop.h);  // square
    CHECK(std::fabs(wide.backdrop.midX() - wide.cover.midX()) <= 0.5);  // centred on the cover (x)
    CHECK(std::fabs(wide.backdrop.midY() - wide.cover.midY()) <= 0.5);  // centred on the cover (y)
    CHECK(wide.backdrop.w >= 0.9 * 1100 - 0.5);  // at least 0.9 of the longer side
    CHECK(wide.backdrop.w >= 1.6 * wide.cover.w - 0.5);  // at least 1.6 covers
}

// Every rule, across sizes, aspects, image counts and text.
TEST(sweep) {
    const double aspects[] = {0.4, 0.75, 1.0, 1.333, 2.0, 3.5};
    int layouts = 0, stretched = 0, cropped = 0, overlaps = 0, shadow = 0, offHalf = 0, dots = 0, nondeterministic = 0;
    for (double w = 40; w <= 1700; w += 37) {
        for (double h = 30; h <= 1250; h += 29) {
            for (double aspect : aspects) {
                for (int pages : {1, 2, 5}) {
                    for (int text = 0; text < 4; ++text) {
                        HeroLayoutInput in = input(w, h, aspect, pages);
                        in.hasArtist = text != 1;
                        in.hasAlbum = text != 2;
                        in.titleLines = text == 3 ? 2 : 1;
                        const HeroLayout L = heroLayout(in);
                        ++layouts;
                        const HeroRect& c = L.cover;
                        if (c.empty()) continue;
                        // Never stretched: the cover's aspect is the image's within 0.5 pt.
                        if (std::fabs(c.w - c.h * aspect) > 0.5 + 1e-9 && std::fabs(c.h - c.w / aspect) > 0.5 + 1e-9) {
                            ++stretched;
                        }
                        // Never cropped: inside the bounds less the margins (0.25 for the rounding).
                        const double m = L.margin;
                        if (c.x < m - 0.25 || c.y < m - 0.25 || c.maxX() > w - m + 0.25 || c.maxY() > h - m + 0.25) {
                            ++cropped;
                        }
                        const double below = std::ceil(L.shadowRadius + L.shadowOffsetY);
                        const double beside = std::ceil(L.shadowRadius);
                        for (const HeroRect* t : {&L.title, &L.artist, &L.album}) {
                            if (t->empty()) continue;
                            if (intersects(*t, c)) ++overlaps;
                            const bool isBelow = t->y >= c.maxY();
                            const bool isLeft = t->maxX() <= c.x;
                            const bool isRight = t->x >= c.maxX();
                            bool ok = false;
                            if (isBelow) ok = t->y - c.maxY() >= below - 0.5;
                            if (isLeft) ok = ok || c.x - t->maxX() >= beside - 0.5;
                            if (isRight) ok = ok || t->x - c.maxX() >= beside - 0.5;
                            if (!ok) ++shadow;
                        }
                        for (const HeroRect* r : {&L.cover, &L.title, &L.artist, &L.album, &L.dots,
                                                  &L.arrowPrevious, &L.arrowNext, &L.backdrop}) {
                            if (!rectOnHalf(*r)) ++offHalf;
                        }
                        if (L.showDots != (pages >= 2 && (L.mode == HeroMode::Stacked ||
                                                          L.mode == HeroMode::SideBySide))) {
                            ++dots;
                        }
                        if (L.showDots && intersects(L.dots, c)) ++overlaps;
                        if (!sameLayout(L, heroLayout(in))) ++nondeterministic;
                    }
                }
            }
        }
    }
    printf("  %d layouts\n", layouts);
    CHECK_EQ(stretched, 0);  // never stretched
    CHECK_EQ(cropped, 0);  // never cropped
    CHECK_EQ(overlaps, 0);  // text and dots never overlap the cover
    CHECK_EQ(shadow, 0);  // text keeps the shadow rule's distance
    CHECK_EQ(offHalf, 0);  // rects on 0.5 pt
    CHECK_EQ(dots, 0);  // dots only with two or more images, stacked or side by side
    CHECK_EQ(nondeterministic, 0);  // same input, same output
}

TEST(badInput) {
    HeroLayoutInput in = input(NAN, 300, 0);
    const HeroLayout L = heroLayout(in);
    CHECK(L.mode == HeroMode::Tiny);  // NaN width is tiny
    in = input(400, 400, -2);
    const HeroLayout square = heroLayout(in);
    CHECK_EQ(square.cover.w, square.cover.h);  // a bad aspect is square
    in = input(400, 400, INFINITY);
    CHECK_EQ(heroLayout(in).cover.w, heroLayout(in).cover.h);  // an infinite aspect is square
}

}  // namespace
