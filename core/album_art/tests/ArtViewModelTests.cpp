//
//  ArtViewModelTests.cpp
//
//  Classic's picture and arrows, and where the footer goes
//  (album_art/ArtViewModel.h). The footer itself is FooterModelTests'.
//

#include "album_art/ArtViewModel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

struct Panel : ArtViewModel::Client {
    Size size() const override { return view; }
    void redrawAll() override { events += "all "; }
    void redraw(const Rect& r) override { events += "part " + std::to_string(static_cast<int>(r.x)) + "," + std::to_string(static_cast<int>(r.y)) + "," + std::to_string(static_cast<int>(r.w)) + "," + std::to_string(static_cast<int>(r.h)) + " "; }
    void footerChanged() override { events += "footer "; }
    void footerStateChanged() override { events += "state "; }
    void step(int by) override { events += by < 0 ? "back " : "on "; }
    void closeFooter() override { events += "close "; }
    std::string look() { return std::exchange(events, {}); }
    std::string press(double x, double y) {
        look();
        model.press({x, y});
        return look();
    }
    std::string move(double x, double y) {
        look();
        model.pointerMoved({x, y});
        return look();
    }

    Size view{300, 200};
    std::string events;
    ArtViewModel model{std::make_shared<ManualExecutor>(), std::make_shared<FixedTextMeasurer>(10), *this};
};

struct Ready : Panel {
    Ready() {
        model.setCanStep(-1, true);
        model.setCanStep(1, true);
        model.pointerEntered();
        look();
    }
};

bool same(const Rect& r, double x, double y, double w, double h) { return r == Rect{x, y, w, h}; }

TEST(picture) {
    Panel p;
    CHECK(same(p.model.pictureRect({120, 40}), 0, 50, 300, 100));
    CHECK(same(p.model.pictureRect({40, 80}), 100, 0, 100, 200));
    CHECK(p.model.pictureRect({}).empty());
    p.model.setSquare(true);
    CHECK(same(p.model.pictureRect({40, 20}), 50, 50, 200, 100));
    p.model.footer().showError("No");
    CHECK(same(p.model.artPlace(), 0, 0, 300, 120));
    CHECK(same(p.model.footerRect(), 0, 120, 300, 80));
    CHECK(same(p.model.pictureRect({20, 20}), 90, 0, 120, 120));
    p.model.footer().hide();
    p.view = {200, 300};
    CHECK(same(p.model.pictureRect({20, 20}), 0, 50, 200, 200));   // in the middle of a tall one too
    p.model.footer().showError("No");
    p.view = {300, 60};
    CHECK(same(p.model.artPlace(), 0, 0, 300, 0));
    CHECK(same(p.model.footerRect(), 0, 0, 300, 80));              // the button that closes it can be reached
    CHECK(p.model.pictureRect({20, 20}).empty());
    p.view = {100, 300};
    p.model.footer().showError("Longer than one line of it");      // 4 characters each
    CHECK(same(p.model.artPlace(), 0, 0, 100, 188));
    CHECK(same(p.model.footerRect(), 0, 188, 100, 112));
    p.model.footer().hide();
    CHECK(p.model.footerRect().empty());
}

TEST(placeholder) {
    Panel p;
    CHECK_EQ(p.model.placeholder(), "No Artwork");
    p.model.setTypeName("Disc");
    CHECK_EQ(p.model.placeholder(), "Disc");
    p.model.setTypeName("");
    CHECK_EQ(p.model.placeholder(), "");
    p.model.setDriveMissing(true);
    CHECK_EQ(p.model.placeholder(), "Drive not available");
    p.model.setTypeName("Disc");
    CHECK_EQ(p.model.placeholder(), "Drive not available");
    p.model.setDriveMissing(false);
    CHECK_EQ(p.model.placeholder(), "Disc");
}

TEST(arrows) {
    Panel p;
    p.model.pointerEntered();
    CHECK(p.model.arrows().empty());
    p.model.setCanStep(1, true);
    CHECK_EQ(p.model.arrows().size(), 1u);
    p.model.setCanStep(-1, true);
    const auto both = p.model.arrows();
    CHECK_EQ(both.size(), 2u);
    CHECK_EQ(both[0].direction, -1);
    CHECK(same(both[0].zone, 0, 0, 40, 200));
    CHECK(same(both[1].zone, 260, 0, 40, 200));
    CHECK_NEAR(both[0].shade, 0.28, 1e-12);
    CHECK_NEAR(both[0].chevronOpacity, 0.56, 1e-12);
    CHECK_NEAR(both[0].chevron[1].x, 20 - 16.0 / 3, 1e-12);        // the tip
    CHECK_NEAR(both[1].chevron[1].x, 280 + 16.0 / 3, 1e-12);
    CHECK_EQ(both[1].chevron[0].y, 92.0);
    CHECK_EQ(both[1].chevron[2].y, 108.0);

    CHECK_EQ(p.move(39, 50), "part 0,0,40,200 ");
    CHECK_NEAR(p.model.arrows()[0].shade, 0.42, 1e-12);
    CHECK_NEAR(p.model.arrows()[0].chevronOpacity, 0.7, 1e-12);
    CHECK_EQ(p.move(38, 50), "");
    CHECK_EQ(p.move(261, 50), "part 0,0,40,200 part 260,0,40,200 ");
    p.model.pointerLeft();
    CHECK(p.model.arrows().empty());
    p.move(5, 50);
    p.model.pointerLeft();
    p.model.pointerEntered();
    CHECK_NEAR(p.model.arrows()[0].shade, 0.28, 1e-12);            // not lit until the pointer moves
}

TEST(clicks) {
    Ready p;
    CHECK_EQ(p.press(39.9, 50), "back ");
    CHECK_EQ(p.press(40, 50), "");
    CHECK_EQ(p.press(260, 50), "");
    CHECK_EQ(p.press(260.1, 50), "on ");
    p.model.pointerLeft();
    CHECK_EQ(p.press(5, 50), "");
    p.model.pointerEntered();
    p.model.setCanStep(-1, false);
    CHECK_EQ(p.press(5, 50), "");
    CHECK_EQ(p.press(295, 50), "on ");
}

TEST(overTheFooter) {
    Ready p;
    p.model.footer().showError("No");
    CHECK_EQ(p.look(), "state footer ");
    CHECK_EQ(p.press(5, 119), "back ");
    CHECK_EQ(p.move(5, 119), "part 0,0,40,120 ");
    CHECK_EQ(p.press(5, 120), "");                                 // no arrow is there
    CHECK_EQ(p.press(295, 190), "");
    CHECK_EQ(p.move(5, 120), "part 0,0,40,120 ");
}

TEST(escape) {
    Ready p;
    const KeyInput escape{.key = Key::Escape};
    CHECK(!p.model.key(escape));
    for (const bool hero : {false, true}) {
        p.model.setHero(hero);
        p.model.footer().searching("Go");
        p.look();
        CHECK(p.model.key(escape));
        CHECK_EQ(p.look(), "close ");
        CHECK(!p.model.key({.key = Key::Space}));
        p.model.footer().showError("No");
        CHECK(p.model.key(escape));
        p.model.footer().hide();
        CHECK(!p.model.key(escape));
    }
}

TEST(spoken) {
    Panel p;
    CHECK_EQ(p.model.spokenPicture(true), "Cover");
    CHECK_EQ(p.model.spokenPicture(false), "No Artwork");
    p.model.setTypeName("Back Cover");
    CHECK_EQ(p.model.spokenPicture(true), "Back Cover");
    CHECK_EQ(p.model.spokenPicture(false), "Back Cover, No Artwork");
    p.model.setDriveMissing(true);
    CHECK_EQ(p.model.spokenPicture(false), "Drive not available");
}

TEST(underTheHeroView) {
    Ready p;
    p.move(5, 50);
    p.model.setHero(true);
    CHECK(p.model.arrows().empty());
    p.model.setCanStep(-1, true);
    CHECK(!p.model.canStep(-1));
    p.look();
    p.model.pointerLeft();
    p.model.pointerEntered();
    CHECK_EQ(p.look(), "");
    CHECK_EQ(p.press(5, 50), "");
}

TEST(noArrowIsLitBackInClassic) {
    for (const double x : {5.0, 295.0}) {
        Ready p;
        p.move(x, 50);
        p.model.setHero(true);
        p.model.setHero(false);
        p.model.setCanStep(-1, true);
        p.model.setCanStep(1, true);
        p.model.pointerEntered();
        for (const auto& arrow : p.model.arrows()) CHECK_NEAR(arrow.shade, 0.28, 1e-12);
    }
}

// As it is, not as it should be
TEST(enteredUnderTheHeroView) {
    Panel p;
    p.model.setHero(true);
    p.model.pointerEntered();
    p.model.setHero(false);
    p.model.setCanStep(-1, true);
    CHECK(p.model.arrows().empty());
    CHECK_EQ(p.press(5, 50), "back ");
}
TEST(backInClassic) {
    Ready p;
    p.model.setHero(true);
    p.model.setHero(false);
    p.model.setCanStep(-1, true);
    CHECK(p.model.arrows().empty());                               // not to be seen, but there
    CHECK_EQ(p.press(5, 50), "back ");
    p.model.pointerEntered();
    CHECK_EQ(p.model.arrows().size(), 1u);
}
TEST(anArrowStaysLit) {
    Ready p;
    p.move(5, 50);
    p.model.setCanStep(-1, false);
    p.model.setCanStep(-1, true);
    CHECK_NEAR(p.model.arrows()[0].shade, 0.42, 1e-12);
}

}  // namespace
