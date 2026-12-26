//
//  HeroLookTests.cpp
//
//  The Hero view's colours, fades and small shapes (album_art/HeroLook.h).
//

#include "album_art/HeroLook.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::album_art;

namespace {

palette::Palette sample() {
    palette::Palette p;
    p.dark.base = {0.1, 0, 0};
    p.dark.text = {0.2, 0, 0};
    p.dark.secondaryText = {0.3, 0, 0};
    p.light.base = {0.6, 0, 0};
    p.light.text = {0.7, 0, 0};
    p.light.secondaryText = {0.8, 0, 0};
    return p;
}
double red(const Paint& p) {
    const Colour* c = std::get_if<Colour>(&p.source);
    return c && p.alpha == 1 && c->value.a == 1 ? c->value.r : -1;
}
bool is(const Paint& p, Role role) { return std::get_if<Role>(&p.source) && std::get<Role>(p.source) == role && p.alpha == 1; }

TEST(coloursOfTheArt) {
    const palette::Palette p = sample();
    const HeroColours dark = heroColours(&p, true, true, true, false), light = heroColours(&p, true, false, false, false), strong = heroColours(&p, true, false, false, true);
    CHECK_EQ(red(*dark.base), 0.1);
    CHECK_EQ(red(dark.title), 0.2);
    CHECK_EQ(red(dark.secondary), 0.3);
    CHECK_EQ(red(*dark.dots), 0.2);
    CHECK_EQ(red(*light.base), 0.6);
    CHECK_EQ(red(light.title), 0.7);
    CHECK_EQ(red(light.secondary), 0.8);
    CHECK_EQ(red(strong.secondary), 0.7);
}

TEST(coloursWithoutArt) {
    const HeroColours track = heroColours(nullptr, true, false, false, false), none = heroColours(nullptr, false, false, false, true), shell = heroColours(nullptr, true, true, true, false);
    CHECK(is(*track.base, Role::Background));
    CHECK(is(track.title, Role::Text));
    CHECK(is(track.secondary, Role::SecondaryText));
    CHECK(!track.dots);
    CHECK(is(none.title, Role::SecondaryText));
    CHECK(!shell.base);
}

TEST(opacities) {
    CHECK_EQ(heroColours(nullptr, true, false, true, false).shadow, 0.45);
    CHECK_EQ(heroColours(nullptr, true, false, false, false).shadow, 0.22);
    CHECK_EQ(heroColours(nullptr, true, false, true, false).hairline, 0.10);
    CHECK_EQ(heroColours(nullptr, true, false, true, true).hairline, 0.25);
}

TEST(fades) {
    CHECK_EQ(heroFade(HeroTransition::None, false).seconds, 0.0);
    CHECK_EQ(heroFade(HeroTransition::Track, false).seconds, 0.30);
    CHECK(heroFade(HeroTransition::Track, false).everything);
    CHECK_EQ(heroFade(HeroTransition::Step, false).seconds, 0.25);
    CHECK(!heroFade(HeroTransition::Step, false).everything);
    CHECK_EQ(heroFade(HeroTransition::Slideshow, false).seconds, 0.60);
    CHECK(!heroFade(HeroTransition::Slideshow, false).everything);
    for (const HeroTransition t : {HeroTransition::Track, HeroTransition::Step, HeroTransition::Slideshow}) CHECK_EQ(heroFade(t, true).seconds, 0.0);
}

TEST(symbol) {
    const HeroRect r = heroSymbolRect({50, 60, 200, 101});
    CHECK_EQ(r.w, 36.0);
    CHECK_EQ(r.h, 36.0);
    CHECK_EQ(r.x, 82.0);
    CHECK_EQ(r.y, 33.0);                                           // 32.5 goes up
}

TEST(noticeUnderTheSymbol) {
    const HeroRect cover{50, 60, 200, 200}, symbol = heroSymbolRect(cover), notice = heroNoticeRect(cover);
    CHECK_EQ(notice.y, symbol.maxY() + 6);
    CHECK_EQ(notice.x, 6.0);
    CHECK_EQ(notice.w, 188.0);
    CHECK(notice.maxY() <= cover.h);
    CHECK(heroNoticeRect({0, 0, 119, 119}).empty());               // too narrow for the words
    CHECK(heroNoticeRect({0, 0, 300, 40}).empty());                // too low
    CHECK(heroNoticeRect({}).empty());
}

TEST(focusRing) {
    HeroLayout l;
    l.coverRadius = 10;
    l.cover = {5, 6, 100, 16};
    HeroRing ring = heroFocusRing(l, 300, 200);
    CHECK_EQ(ring.rect.x, 5.0);
    CHECK_EQ(ring.rect.h, 16.0);
    CHECK_EQ(ring.radius, 8.0);                                    // no more than half the side
    l.cover = {};
    ring = heroFocusRing(l, 300, 200);
    CHECK_EQ(ring.rect.x, 2.0);
    CHECK_EQ(ring.rect.w, 296.0);
    CHECK_EQ(ring.rect.h, 196.0);
    CHECK_EQ(ring.radius, 10.0);
}

}  // namespace
