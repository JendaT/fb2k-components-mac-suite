#include "album_art/HeroImageSet.h"
#include "common/tests/Check.h"

using namespace jl::album_art;
using jl::SharedBytes;

namespace {

enum { Front, Back, Disc, Icon };

SharedBytes bytes(int n) { return std::make_shared<const jl::Bytes>(jl::Bytes{static_cast<std::uint8_t>(n)}); }
AnyPicture picture(int n) { return std::make_shared<const int>(n); }

struct Panel final : HeroImageSet::Client {
    void decode(int type, SharedBytes b) override { log += "decode " + std::to_string(type) + " of " + std::to_string((*b)[0]) + "; "; }
    void typesChanged() override { log += "types; "; }
    void showPages() override { log += "page " + std::to_string(set.currentPage() + 1) + "/" + std::to_string(set.types().size()) + "; "; }
    void showCover(const AnyPicture& p, HeroTransition t) override {
        log += "cover " + std::to_string(*static_cast<const int*>(p.get())) + (t == HeroTransition::Slideshow ? " slides; " : t == HeroTransition::Step ? " steps; " : " ?; ");
    }
    void restartSlideshow() override { log += "restart; "; }
    bool slideshowMayStep() const override { return gate; }

    std::string told() { return std::exchange(log, {}); }
    // Pictures 10, 11 and so on of these types, whose first is shown.
    void three(const std::vector<int>& types = {Front, Back, Disc}) {
        set.beginFetch();
        set.start(types, types[0], bytes(10), picture(10));
        set.decodeAhead();
        for (std::size_t i = 1; i < types.size(); ++i) set.received(types, types[i], bytes(10 + static_cast<int>(i)));
    }

    std::string log;
    bool gate = true;
    HeroImageSet set{*this};
};

}  // namespace

TEST(nothingIsShownAtFirst) {
    Panel p;
    p.set.step(1);
    p.set.showPage(0);
    p.set.slideshowTick();
    p.set.decodeAhead();
    p.set.decoded(Front, picture(1));
    p.set.received({Front}, Front, bytes(1));                      // no fetch
    p.set.start({Front}, Front, bytes(1), picture(1));
    p.set.noArt();
    CHECK_EQ(p.told(), "");
    CHECK(!p.set.hasArt() && !p.set.startKnown());
    CHECK_EQ(p.set.shownType(), -1);
    p.set.showType(Front);
    CHECK_EQ(p.told(), "restart; ");
}

TEST(theNextPictureIsDecodedAhead) {
    Panel p;
    p.three();
    CHECK_EQ(p.told(), "decode 1 of 11; ");
    CHECK_EQ(p.set.pageNames(), (std::vector<std::string>{"Front Cover", "Back Cover", "Disc"}));
    p.set.decoded(Back, picture(11));
    p.set.step(1);
    CHECK_EQ(p.told(), "restart; page 2/3; cover 11 steps; decode 2 of 12; ");
    p.set.decoded(Disc, picture(12));
    p.set.step(1);                                                 // the front was let go: it is decoded anew
    CHECK_EQ(p.told(), "restart; page 3/3; cover 12 steps; decode 0 of 10; ");
}

TEST(theOthersCanComeFirst) {
    Panel p;
    p.set.beginFetch();
    p.set.received({Front, Back, Disc}, Back, bytes(11));
    p.set.received({Front, Back}, Disc, nullptr);
    CHECK(!p.set.startKnown());
    CHECK_EQ(p.told(), "");
    p.set.start({Front, Back, Disc}, Front, bytes(10), picture(10));
    CHECK(p.set.startKnown());
    CHECK_EQ(p.set.types(), (std::vector<int>{Front, Back}));
    p.set.decodeAhead();
    CHECK_EQ(p.told(), "decode 1 of 11; ");
}

TEST(theStartIsAlwaysOneOfTheTypes) {
    Panel p;
    p.set.beginFetch();
    p.set.received({Front, Disc}, Disc, bytes(12));
    p.set.start({Front, Back, Disc}, Back, bytes(11), picture(11));
    CHECK_EQ(p.set.types(), (std::vector<int>{Front, Back, Disc}));
    CHECK_EQ(p.set.currentPage(), 1u);
}

TEST(quickStepsAddUp) {
    Panel p;
    p.three({Front, Back, Disc, Icon});
    p.told();
    p.set.step(1);
    p.set.step(1);
    p.set.step(1);
    CHECK_EQ(p.told(), "restart; restart; decode 2 of 12; restart; decode 3 of 13; ");
    p.set.decoded(Back, picture(11));
    p.set.decoded(Disc, picture(12));
    CHECK_EQ(p.told(), "");
    p.set.decoded(Icon, picture(13));
    CHECK_EQ(p.told(), "page 4/4; cover 13 steps; ");          // the front, which comes next, is still there
    p.set.step(-5);                                                // around the end more than once
    CHECK_EQ(p.told(), "restart; decode 2 of 12; ");
}

TEST(aStepBackToTheShownOneCancelsTheWait) {
    Panel p;
    p.three();
    p.told();
    p.set.step(1);
    p.set.step(-1);
    p.set.decoded(Back, picture(11));
    CHECK_EQ(p.told(), "restart; restart; ");
    CHECK_EQ(p.set.shownType(), Front);
}

TEST(aStepWaitsForBytes) {
    Panel p;
    p.set.beginFetch();
    p.set.start({Front, Back, Disc}, Front, bytes(10), picture(10));
    p.set.showPage(2);
    CHECK_EQ(p.told(), "restart; ");
    p.set.received({Front, Back, Disc}, Disc, bytes(12));
    CHECK_EQ(p.told(), "decode 2 of 12; ");
    p.set.decoded(Disc, picture(12));
    CHECK_EQ(p.told(), "page 3/3; cover 12 steps; ");
}

TEST(aMissingOrBrokenTypeGoes) {
    Panel p;
    p.three();
    p.told();
    p.set.step(1);
    p.set.decoded(Back, nullptr);
    CHECK_EQ(p.told(), "restart; types; page 1/2; decode 2 of 12; ");
    p.set.decoded(Disc, picture(12));                              // the step has been given up
    CHECK_EQ(p.told(), "");
    p.set.received({Front, Disc}, Icon, nullptr);
    CHECK_EQ(p.told(), "");
    p.set.received({Front}, Disc, nullptr);
    CHECK_EQ(p.told(), "types; page 1/1; ");
    p.set.received({}, Front, nullptr);                            // but not the shown one
    CHECK_EQ(p.set.types(), std::vector<int>{Front});
    p.set.step(1);
    p.set.slideshowTick();
    CHECK_EQ(p.told(), "");
}

TEST(slideshow) {
    Panel p;
    p.three();
    p.told();
    p.set.slideshowTick();
    p.set.slideshowTick();                                         // still waits
    CHECK_EQ(p.told(), "");
    p.set.decoded(Back, picture(11));
    CHECK_EQ(p.told(), "page 2/3; cover 11 slides; decode 2 of 12; ");
    p.set.slideshowTick();
    p.gate = false;                                                // the pointer came over the cover, say
    p.set.decoded(Disc, picture(12));
    CHECK_EQ(p.told(), "");
    p.gate = true;
    p.set.slideshowTick();
    CHECK_EQ(p.told(), "page 3/3; cover 12 slides; decode 0 of 10; ");
}

TEST(aStepGoesOnFromTheShownOneAndNotFromTheSlideshows) {
    Panel p;
    p.three();
    p.told();
    p.set.slideshowTick();
    p.set.step(1);
    p.set.decoded(Back, picture(11));
    CHECK_EQ(p.told(), "restart; page 2/3; cover 11 steps; decode 2 of 12; ");
}

TEST(theOldPicturesStayUntilTheNewStart) {
    Panel p;
    p.three();
    p.told();
    const auto old = p.set.artSet();
    p.set.beginFetch();
    CHECK(p.set.hasArt() && !p.set.startKnown());
    CHECK_EQ(p.set.artSet(), old);
    p.set.received({Front, Back}, Back, bytes(21));                // of the new ones: doesn't touch the old
    p.set.step(2);
    CHECK_EQ(p.told(), "restart; decode 2 of 12; ");
    p.set.start({Front, Back}, Front, bytes(20), picture(20));
    CHECK(p.set.artSet() != old);
    p.set.decodeAhead();
    CHECK_EQ(p.told(), "decode 1 of 21; ");
}

TEST(noArt) {
    Panel p;
    p.three();
    p.told();
    const auto old = p.set.artSet();
    p.set.beginFetch();
    p.set.noArt();
    CHECK(p.set.startKnown() && !p.set.hasArt());
    CHECK(p.set.artSet() != old);
    p.set.received({Front, Back}, Back, bytes(21));                // the start was broken; the others don't stand in for it
    p.set.step(1);
    CHECK_EQ(p.told(), "");
    CHECK(p.set.types().empty());
}

// As it is: a decode that a new fetch overtook is dropped, and until that fetch's start image is there nobody asks for it again.
TEST(aDroppedDecodeIsNotAskedForAgain) {
    Panel p;
    p.three();
    CHECK_EQ(p.told(), "decode 1 of 11; ");
    p.set.beginFetch();
    p.set.step(1);
    p.set.step(-1);
    p.set.step(1);
    CHECK_EQ(p.told(), "restart; restart; restart; ");
}

TEST(clearShownKeepsTheFetch) {
    Panel p;
    p.three();
    p.set.beginFetch();
    p.set.clearShown();
    CHECK(!p.set.hasArt() && p.set.types().empty());
    p.told();
    p.set.start({Front, Back}, Front, bytes(31), picture(31));
    CHECK(p.set.hasArt());
    p.set.received({Front, Back}, Back, bytes(32));                // of the same fetch
    CHECK_EQ(p.set.pageNames().size(), 2u);
}
