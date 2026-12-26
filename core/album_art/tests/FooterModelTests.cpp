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

constexpr double kWidth = 300;

struct Footer final : FooterModel::Client {
    void footerStateChanged() override { events += "state "; }
    void footerChanged() override { events += "footer "; }
    std::string look() { return std::exchange(events, {}); }
    std::string after(int ms) {
        executor->advance(Millis(ms));
        return look();
    }
    FooterPlan plan(double width = kWidth) { return model.plan(width, text); }
    std::string says() {
        const FooterPlan p = plan();
        return p.message ? p.message->text : "";
    }

    std::string events;
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    FixedTextMeasurer text{10};
    FooterModel model{executor, *this};
};

std::vector<FooterThumbnail> pictures(std::size_t n) { return std::vector<FooterThumbnail>(n, {.picture = std::make_shared<int>(1), .size = {40, 20}, .label = "Front", .spoken = "Front Cover, S"}); }
bool same(const Rect& r, double x, double y, double w, double h) { return r == Rect{x, y, w, h}; }

TEST(whatIsTold) {
    Footer f;
    f.model.hide();
    CHECK_EQ(f.look(), "");
    CHECK_EQ(f.model.height(kWidth, f.text), 0.0);
    f.model.searchStarted();
    CHECK_EQ(f.look(), "state footer ");
    CHECK_EQ(f.model.height(kWidth, f.text), 80.0);
    f.model.searching("Searching A");
    CHECK_EQ(f.look(), "footer ");
    f.model.showThumbnails(pictures(1));
    CHECK_EQ(f.look(), "state footer ");
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.look(), "footer ");
    f.model.showError("No");
    CHECK_EQ(f.look(), "state footer ");
    f.model.showError("No, too");
    CHECK_EQ(f.look(), "footer ");
    f.model.hide();
    CHECK_EQ(f.look(), "state footer ");
    f.model.hide();
    CHECK_EQ(f.look(), "");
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
    f.look();
    CHECK_EQ(f.after(2000), "");
    CHECK_EQ(f.says(), "On");
    f.model.searching("On");
    f.look();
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
    CHECK_EQ(f.after(1), "state footer ");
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

TEST(aClosedErrorTakesNothingAlong) {
    Footer f;
    f.model.showPassingError("A");
    f.after(2000);
    f.model.hide();
    f.model.showError("B");
    f.look();
    CHECK_EQ(f.after(5000), "");
    CHECK(f.model.state() == FooterState::Error);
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
    f.model.setNote("T: late.");                                 // the small pictures are still on their way
    CHECK_EQ(f.says(), "Starting search...");
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.says(), "2 images found. T: late.");
    f.look();
    f.model.setNote("T is late, and U.");                          // too long for both
    CHECK_EQ(f.look(), "footer ");
    CHECK_EQ(f.says(), "T is late, and U.");
    CHECK(same(f.plan().message->box, 28, 4, 244, 16));

    f.model.searchStarted();
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.says(), "2 images found");
    f.model.setNote("T: late.");
    f.model.hide();
    f.model.showThumbnails(pictures(2));
    CHECK_EQ(f.says(), "2 images found");
}

TEST(layoutOfASearch) {
    Footer f;
    f.model.searching("Go");
    FooterPlan p = f.plan();
    CHECK_EQ(p.height, 80.0);
    CHECK(same(p.message->box, 28, 19, 244, 16));
    CHECK_EQ(p.message->size, 11.0);
    CHECK(p.message->role == Role::SecondaryText);
    CHECK(same(p.cancel, 116, 41, 68, 20));
    CHECK(same(p.close, 276, 4, 20, 20));
    CHECK(p.strip.empty() && p.thumbnails.empty());

    f.model.searching("Twenty-two characters.");                   // with the dots one more than fit into 244 points
    f.look();
    p = f.plan();
    CHECK(same(p.message->box, 28, 11, 244, 32));
    f.after(1200);
    CHECK_EQ(f.says(), "Twenty-two characters....");
    CHECK(f.plan().message->box == p.message->box && f.plan().cancel == p.cancel);   // nothing jumps
}

TEST(layoutOfAnError) {
    Footer f;
    f.model.showError("No");
    FooterPlan p = f.plan();
    CHECK(same(p.message->box, 28, 32, 244, 16));
    CHECK(p.message->role == Role::Red);
    CHECK(p.cancel.empty());
    CHECK(same(p.close, 276, 4, 20, 20));

    f.model.showError("Cover Art Archive didn't answer in time.");
    p = f.plan(180);                                               // 12 characters a line
    CHECK(same(p.message->box, 28, 8, 124, 64));
    CHECK_EQ(p.height, 80.0);
    f.model.showError(std::string(60, 'x'));
    p = f.plan(180);
    CHECK(same(p.message->box, 28, 8, 124, 80));
    CHECK_EQ(p.height, 96.0);
    f.model.showError(std::string(6000, 'x'));
    p = f.plan(180);
    CHECK_EQ(p.message->most, 6);
    CHECK(same(p.message->box, 28, 8, 124, 96));
    CHECK_EQ(f.plan(10).message->box.w, 40.0);
}

TEST(layoutOfThumbnails) {
    Footer f;
    std::vector<FooterThumbnail> three = pictures(3);
    three[1].size = {};
    three[2].label.reset();
    f.model.showThumbnails(three);
    const FooterPlan p = f.plan();
    CHECK(same(p.message->box, 28, 4, 244, 16));
    CHECK_EQ(p.message->size, 10.0);
    CHECK(same(p.strip, 0, 20, 300, 63));
    CHECK_EQ(p.height, 83.0);
    CHECK_EQ(p.row, 300.0);
    CHECK_EQ(p.thumbnails.size(), 3u);
    CHECK(same(p.thumbnails[0].box, 70, 3, 48, 48));
    CHECK(same(p.thumbnails[0].fitted, 70, 15, 48, 24));
    CHECK(same(p.thumbnails[0].label->box, 66, 52, 56, 11));
    CHECK_EQ(p.thumbnails[0].label->size, 8.0);
    CHECK_EQ(p.thumbnails[0].spoken, "Front Cover, S");
    CHECK(same(p.thumbnails[1].box, 126, 3, 48, 48));
    CHECK(p.thumbnails[1].fitted.empty());
    CHECK(!p.thumbnails[2].label);
    CHECK(p.thumbnails[0].picture == three[0].picture);

    f.model.showThumbnails({});
    CHECK(!f.plan().close.empty());                                // it can be closed all the same
}

// Ten pictures are 552 points wide.
TEST(theRowScrolls) {
    Footer f;
    f.model.showThumbnails(pictures(10));
    for (const double width : {180.0, 240.0, 567.0}) {
        const FooterPlan p = f.plan(width);
        CHECK_EQ(p.strip.w, width);
        CHECK_EQ(p.row, 568.0);
        CHECK_EQ(p.thumbnails.front().box.x, 8.0);
        CHECK_EQ(p.thumbnails.back().box.right(), 560.0);
    }
    const FooterPlan p = f.plan(600);
    CHECK_EQ(p.row, 600.0);
    CHECK_EQ(p.thumbnails.front().box.x, 24.0);
}

}  // namespace
