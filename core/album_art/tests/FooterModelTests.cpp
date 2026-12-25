//
//  FooterModelTests.cpp
//
//  The panel's footer (album_art/FooterModel.h): its states, what goes away by
//  itself, its moving dots, and what is where. The texts here are ten points a
//  character and sixteen high.
//

#include "album_art/FooterModel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

constexpr Size kView{300, 200};                                    // the footer from 120 down, its middle at 160

struct Footer final : FooterModel::Client {
    void footerStateChanged() override { events += "state "; }
    void footerHeightChanged() override { events += "height "; }
    void redrawAll() override { events += "all "; }
    void redrawFooter() override { events += "footer "; }
    std::string look() { return std::exchange(events, {}); }
    std::string after(int ms) {
        executor->advance(Millis(ms));
        return look();
    }
    FooterPlan plan() { return model.plan(kView, text); }
    std::string says() {
        const FooterPlan p = plan();
        return p.texts.empty() ? "" : p.texts[0].text;
    }
    void move(double x, double y) { model.pointerMoved({x, y}, kView, text); }

    std::string events;
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    FixedTextMeasurer text{10};
    FooterModel model{executor, *this};
};

std::vector<FooterThumbnail> pictures(std::size_t n) { return std::vector<FooterThumbnail>(n, {.picture = std::make_shared<int>(1), .size = {40, 20}, .label = "Front"}); }
bool same(const Rect& r, double x, double y, double w, double h) { return r == Rect{x, y, w, h}; }

TEST(whatIsDrawnAgain) {
    Footer f;
    f.model.hide();
    CHECK_EQ(f.look(), "");
    CHECK_EQ(f.model.height(), 0.0);
    CHECK(f.plan().rect.empty());
    f.model.searchStarted();
    CHECK_EQ(f.look(), "state height ");
    CHECK_EQ(f.model.height(), 80.0);
    f.model.searching("Searching A");
    CHECK_EQ(f.look(), "");                                        // the dots show it
    f.model.showThumbnails(pictures(1));
    CHECK_EQ(f.look(), "state footer ");
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.look(), "footer ");
    f.model.showError("No");
    CHECK_EQ(f.look(), "state all ");
    f.model.showError("No");
    CHECK_EQ(f.look(), "all ");
    f.model.hide();
    CHECK_EQ(f.look(), "state height ");
    f.model.showThumbnails(pictures(1));
    CHECK_EQ(f.look(), "state height ");
}

TEST(dots) {
    Footer f;
    f.model.searching("Go");
    CHECK_EQ(f.says(), "Go");
    f.look();
    for (const char* expected : {"Go.", "Go..", "Go...", "Go", "Go."}) {
        CHECK_EQ(f.after(400), "footer ");
        CHECK_EQ(f.says(), expected);
    }
}

TEST(dotsWaitForAMenu) {
    Footer f;
    f.model.searching("Go");
    f.look();
    f.executor->setTracking(true);
    CHECK_EQ(f.after(2000), "");
    CHECK_EQ(f.says(), "Go");
    f.executor->setTracking(false);
    CHECK(f.after(400) != "");
}

TEST(whatStopsTheDots) {
    Footer f;
    f.model.searching("Go");
    f.after(400);
    f.model.searching("On");
    CHECK_EQ(f.says(), "On.");                                     // they go on
    f.model.stopDots();
    CHECK_EQ(f.after(2000), "");
    CHECK_EQ(f.says(), "On");
    f.model.searching("On");
    CHECK_EQ(f.after(400), "footer ");
    f.model.showThumbnails(pictures(1));
    f.look();
    CHECK_EQ(f.after(2000), "");
    f.model.searching("On");
    CHECK_EQ(f.says(), "On");                                      // from the start
}

TEST(words) {
    Footer f;
    f.model.searchStarted();
    CHECK_EQ(f.says(), "Starting search...");
    f.model.searching(std::nullopt);
    CHECK_EQ(f.says(), "Searching");
    f.model.showError(std::nullopt);
    CHECK_EQ(f.says(), "Search failed");
    f.model.showThumbnails(pictures(1));
    CHECK_EQ(f.says(), "1 images found");
    f.model.showThumbnails({});
    CHECK_EQ(f.says(), "");
}

TEST(aPassingErrorGoes) {
    Footer f;
    f.model.showPassingError("A");
    f.look();
    CHECK_EQ(f.after(2000), "");
    f.model.showPassingError("B");                                 // its own three seconds
    f.look();
    CHECK_EQ(f.after(2999), "");
    CHECK_EQ(f.after(1), "state height ");
    CHECK(f.model.state() == FooterState::Idle);
}

TEST(aPassingErrorLeavesOtherThings) {
    Footer f;
    f.model.showPassingError("A");
    f.model.showThumbnails(pictures(1));
    f.look();
    CHECK_EQ(f.after(5000), "");
    CHECK(f.model.state() == FooterState::Thumbnails);
}

// As it is, not as it should be: map defects 3, 5 and 6
TEST(anErrorThatNeverGoes) {
    Footer f;
    f.model.showError("Insufficient metadata for search");
    f.look();
    CHECK_EQ(f.after(3600000), "");
    CHECK(f.model.state() == FooterState::Error);
}
TEST(anErrorThatGoesWithAnEarlierOne) {
    Footer f;
    f.model.showPassingError("A");
    f.after(2000);
    f.model.showError("B");
    f.after(1000);
    CHECK(f.model.state() == FooterState::Idle);
    f.model.showPassingError("A");
    f.model.searchStarted();                                       // only a search saves it
    f.model.showError("B");
    f.after(5000);
    CHECK(f.model.state() == FooterState::Error);
}
TEST(aWordTakesThePicturesAway) {
    Footer f;
    f.model.showThumbnails(pictures(3));
    f.model.searching("3 images found");
    CHECK(f.model.state() == FooterState::Searching);
    CHECK(f.model.thumbnails().empty());
}
// What a source didn't deliver, beside what the others did
TEST(aNoteOnTheCount) {
    Footer f;
    f.model.searchStarted();
    f.model.setNote("T is late.");                                 // the small pictures are still on their way
    CHECK_EQ(f.says(), "Starting search...");
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.says(), "2 images found. T is late.");
    f.look();
    f.model.setNote("T is late, and U.");                          // too long for both
    CHECK_EQ(f.look(), "footer ");
    CHECK_EQ(f.says(), "T is late, and U.");
    CHECK(same(f.plan().texts[0].box, 65, 126, 170, 16));

    f.model.searchStarted();
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.says(), "2 images found");
    f.model.setNote("T is late.");
    f.model.hide();
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.says(), "2 images found");
}

TEST(layoutOfASearch) {
    Footer f;
    f.model.searching("Go");
    const FooterPlan p = f.plan();
    CHECK(same(p.rect, 0, 120, 300, 80));
    CHECK(same(p.line, 0, 120, 300, 1));
    CHECK_EQ(p.texts.size(), 2u);
    CHECK(same(p.texts[0].box, 140, 144, 20, 16));
    CHECK_EQ(p.texts[0].size, 11.0);
    CHECK_EQ(p.texts[0].opacity, 0.7);
    CHECK_EQ(p.texts[1].text, "Cancel");
    CHECK(same(p.texts[1].box, 120, 162, 60, 16));
    CHECK_EQ(p.texts[1].size, 10.0);
    CHECK(p.texts[1].underlined && p.texts[1].role == Role::Text && p.texts[1].opacity == 0.5);
}

TEST(cancel) {
    Footer f;
    const auto hit = [&](double x, double y) { return f.model.cancelAt({x, y}, kView, f.text); };
    CHECK(!hit(150, 170));
    f.model.searching("Go");
    CHECK(hit(114, 158));
    CHECK(!hit(113.9, 170));
    CHECK(!hit(150, 157.9));
    CHECK(hit(185.9, 181.9));
    CHECK(!hit(186, 170));
    CHECK(!hit(150, 182));
    f.look();
    f.move(150, 170);
    CHECK_EQ(f.look(), "footer ");
    CHECK(f.plan().texts[1].role == Role::Accent);
    CHECK_EQ(f.plan().texts[1].opacity, 1.0);
    f.move(151, 170);
    CHECK_EQ(f.look(), "");
    f.model.showError("No");
    CHECK(!hit(150, 170));
    f.model.searching("Go");
    CHECK(f.plan().texts[1].role == Role::Text);                   // until the pointer moves
}

TEST(layoutOfAnError) {
    Footer f;
    f.model.showError("No");
    const FooterPlan p = f.plan();
    CHECK_EQ(p.texts.size(), 1u);
    CHECK(same(p.texts[0].box, 140, 152, 20, 16));
    CHECK(p.texts[0].role == Role::Red);
    CHECK_EQ(p.texts[0].opacity, 1.0);
}

TEST(layoutOfThumbnails) {
    Footer f;
    std::vector<FooterThumbnail> three = pictures(3);
    three[1].size = {};
    three[2].label.reset();
    f.model.showThumbnails(three);
    const FooterPlan p = f.plan();
    CHECK(same(p.texts[0].box, 80, 126, 140, 16));
    CHECK_EQ(p.thumbnails.size(), 3u);
    CHECK(same(p.thumbnails[0].box, 70, 142, 48, 48));
    CHECK(same(p.thumbnails[0].fitted, 70, 154, 48, 24));
    CHECK(same(p.thumbnails[0].label->box, 66, 192, 56, 12));
    CHECK_EQ(p.thumbnails[0].label->size, 8.0);
    CHECK_EQ(p.thumbnails[0].label->opacity, 0.5);
    CHECK(same(p.thumbnails[1].box, 126, 142, 48, 48));
    CHECK(p.thumbnails[1].fitted.empty());
    CHECK(!p.thumbnails[2].label);
    CHECK(p.thumbnails[0].picture == three[0].picture);
}

TEST(pointingAtThumbnails) {
    Footer f;
    f.model.showThumbnails(pictures(3));
    const auto at = [&](double x, double y) { return f.model.thumbnailAt({x, y}, kView); };
    CHECK(at(70, 142) == 0u);
    CHECK(at(117.9, 189.9) == 0u);
    CHECK(!at(118, 150));
    CHECK(at(126, 150) == 1u);
    CHECK(!at(80, 141.9));
    CHECK(!at(80, 190));
    f.look();
    f.move(130, 150);
    CHECK_EQ(f.look(), "footer ");
    CHECK(f.plan().thumbnails[1].lit && !f.plan().thumbnails[0].lit);
    f.model.showThumbnails(pictures(3));
    CHECK(f.plan().thumbnails[1].lit);
    f.model.hide();
    f.model.showThumbnails(pictures(3));
    CHECK(!f.plan().thumbnails[1].lit);
}

}  // namespace
