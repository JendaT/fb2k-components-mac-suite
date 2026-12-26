//
//  HeroViewModelTests.cpp
//
//  What the Hero view shows, and when its slideshow steps
//  (album_art/HeroViewModel.h). The rules of the layout and of the gate have
//  their own tests.
//

#include "album_art/HeroViewModel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

struct View final : HeroViewModel::Client {
    HeroViewModel::Surroundings surroundings() const override { return around; }
    void slideshowTick() override {
        ++ticks;
        if (onTick) onTick();
    }
    int after(int ms) {
        executor->advance(Millis(ms));
        return std::exchange(ticks, 0);
    }

    HeroViewModel::Surroundings around{.inWindow = true, .windowVisible = true};
    int ticks = 0;
    Task onTick;
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    HeroViewModel model{executor, *this};
    FixedTextMeasurer text{10};
};

void show(HeroViewModel& m, std::size_t pages) {
    m.showArt(true, 1.0);
    m.setPages(std::vector<std::string>(pages, "Front"), 0);
}

TEST(content) {
    View v;
    HeroViewModel& m = v.model;
    CHECK(!m.hasTrack());
    CHECK(!m.showCover(2));                                        // nothing to show it with
    CHECK(m.setText({"Title", "Artist", "Album"}));
    CHECK(!m.setText({"Title", "Artist", "Album"}));
    show(m, 3);
    CHECK(m.hasArt() && m.hasTrack());
    CHECK_EQ(m.pages().size(), 3u);

    m.layOut(400, 400, v.text);
    CHECK_NEAR(m.layout().cover.w / m.layout().cover.h, 1.0, 0.01);
    CHECK_EQ(m.layout().dotCount, 3);
    CHECK(m.showCover(2));
    m.layOut(400, 400, v.text);
    CHECK_NEAR(m.layout().cover.w / m.layout().cover.h, 2.0, 0.02);

    m.showArt(false, std::nullopt);                                // a track without a picture
    CHECK(!m.hasArt() && m.hasTrack());
    CHECK(m.pages().empty());
    m.layOut(400, 400, v.text);
    CHECK_NEAR(m.layout().cover.w / m.layout().cover.h, 1.0, 0.01);
    CHECK(!m.layout().showDots);

    show(m, 2);
    m.showNoTrack();
    CHECK(!m.hasArt() && !m.hasTrack());
    CHECK(m.pages().empty());
    CHECK(m.text() == (HeroText{"Not Playing", "", ""}));
}

TEST(whatAScreenReaderSays) {
    View v;
    v.model.showNoTrack();
    CHECK_EQ(v.model.spokenCover(), "");
    v.model.showArt(true, 1.0);
    CHECK_EQ(v.model.spokenCover(), "Cover");
    v.model.setPages({"Front Cover", "Disc"}, 1);
    CHECK_EQ(v.model.spokenCover(), "Disc");
    v.model.showArt(false, std::nullopt);
    CHECK_EQ(v.model.spokenCover(), "No Artwork");
}

TEST(artNeedsACover) {
    View v;
    v.model.showArt(true, std::nullopt);
    CHECK(!v.model.hasArt());
    v.model.showArt(false, 2.0);                                   // a cover without its colours is shown, but not stepped through
    CHECK(!v.model.hasArt());
    v.model.setPages({"A", "B"}, 1);
    CHECK(!v.model.layOut(400, 400, v.text).showArrows);
}

TEST(aLongTitleGetsTwoLines) {
    View v;
    show(v.model, 1);
    v.model.setText({"Short", "", ""});
    CHECK_EQ(v.model.layOut(1000, 700, v.text).titleLines, 1);
    v.model.setText({std::string(200, 'x'), "", ""});
    CHECK_EQ(v.model.layOut(1000, 700, v.text).titleLines, 2);
    CHECK_EQ(v.model.layOut(400, 400, v.text).titleLines, 1);      // only in a large view
    const double room = v.model.layOut(1000, 700, v.text).textWidth;
    v.model.setText({std::string(static_cast<std::size_t>(room / 10), 'x'), "", ""});
    CHECK_EQ(v.model.layOut(1000, 700, v.text).titleLines, 1);     // it just fits
}

TEST(arrows) {
    View v;
    show(v.model, 2);
    v.model.layOut(400, 400, v.text);
    CHECK(!v.model.arrowsShown());
    CHECK(v.model.setPointerOverCover(true));
    CHECK(!v.model.setPointerOverCover(true));
    CHECK(v.model.arrowsShown());
    v.model.layOut(100, 100, v.text);                              // too small for them
    CHECK(!v.model.arrowsShown());
    show(v.model, 1);
    v.model.layOut(400, 400, v.text);
    CHECK(!v.model.arrowsShown());
}

TEST(theSlideshowSteps) {
    View v;
    show(v.model, 2);
    CHECK_EQ(v.model.slideshowInterval(), 10.0);
    CHECK_EQ(v.after(30000), 0);                                   // it is off at first
    v.model.setSlideshowOn(true);
    CHECK_EQ(v.after(9999), 0);
    CHECK_EQ(v.after(1), 1);
    CHECK_EQ(v.after(20000), 2);
    v.model.setSlideshowInterval(3);
    CHECK_EQ(v.after(3000), 1);
    v.model.setSlideshowInterval(0);
    CHECK_EQ(v.after(999), 0);                                     // never faster than a second
    CHECK_EQ(v.after(1), 1);
}

TEST(aDragDoesNotHoldIt) {
    View v;
    show(v.model, 2);
    v.model.setSlideshowOn(true);
    v.executor->setTracking(true);                                 // of a control, or a menu that isn't the view's
    CHECK_EQ(v.after(10000), 1);
}

TEST(pagesWithoutArtDoNotStep) {
    View v;
    v.model.showArt(false, 2.0);
    v.model.setPages({"A", "B"}, 0);
    v.model.setSlideshowOn(true);
    CHECK(!v.model.slideshowMayRun());
    CHECK_EQ(v.after(30000), 0);
}

TEST(whatStartsTheIntervalAgain) {
    View v;
    show(v.model, 2);
    v.model.setSlideshowOn(true);
    v.after(6000);
    v.model.setSlideshowInterval(10);                              // the same: goes on
    v.model.evaluateSlideshow();
    v.model.setPages({"A", "B", "C"}, 1);
    CHECK_EQ(v.after(4000), 1);
    v.after(6000);
    v.model.restartSlideshow();
    CHECK_EQ(v.after(9999), 0);
    CHECK_EQ(v.after(1), 1);
    v.after(6000);
    v.model.setPointerOverCover(true);
    CHECK_EQ(v.after(30000), 0);
    v.model.setPointerOverCover(false);
    CHECK_EQ(v.after(9999), 0);
    CHECK_EQ(v.after(1), 1);
}

TEST(whatHoldsIt) {
    View v;
    show(v.model, 2);
    v.model.setSlideshowOn(true);
    const auto holds = [&](const std::function<void(bool)>& set) {
        set(true);
        CHECK(!v.model.slideshowMayRun());
        CHECK_EQ(v.after(30000), 0);
        set(false);
        CHECK(v.model.slideshowMayRun());
        CHECK_EQ(v.after(10000), 1);
    };
    holds([&](bool on) { v.model.setFooterIdle(!on); });
    holds([&](bool on) { v.model.setMenuOpen(on); });
    holds([&](bool on) { v.model.setOtherMenuOpen(on); });
    holds([&](bool on) { v.around.inWindow = !on; v.model.evaluateSlideshow(); });
    holds([&](bool on) { v.around.hidden = on; v.model.evaluateSlideshow(); });
    holds([&](bool on) { v.around.windowVisible = !on; v.model.evaluateSlideshow(); });
    holds([&](bool on) { v.around.sheetAttached = on; v.model.evaluateSlideshow(); });
    holds([&](bool on) { show(v.model, on ? 1 : 2); });
}

TEST(itLooksAgainAtEachStep) {
    View v;
    show(v.model, 2);
    v.model.setSlideshowOn(true);
    v.around.hidden = true;                                        // and nobody says so
    CHECK_EQ(v.after(10000), 0);
    v.around.hidden = false;
    CHECK_EQ(v.after(30000), 0);                                   // it has stopped until the next look
    v.model.evaluateSlideshow();
    CHECK_EQ(v.after(10000), 1);
}

TEST(stopping) {
    View v;
    show(v.model, 2);
    v.model.setSlideshowOn(true);
    v.model.stopSlideshow();
    CHECK(!v.model.slideshowOn());
    v.model.restartSlideshow();
    CHECK_EQ(v.after(30000), 0);
    v.model.setSlideshowOn(true);
    v.onTick = [&] { v.model.stopSlideshow(); };                   // in the middle of a step
    CHECK_EQ(v.after(30000), 1);
}

}  // namespace
