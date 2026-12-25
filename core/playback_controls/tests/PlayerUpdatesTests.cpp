#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "playback_controls/PlayerUpdates.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
struct Panel final : PlayerListener {
    std::string heard;
    void playbackChanged() override { heard += 'p'; }
    void trackChanged() override { heard += 't'; }
    void volumeChanged() override { heard += 'v'; }
    void coverChanged() override { heard += 'c'; }
    std::string take() { return std::exchange(heard, {}); }
};
struct Setup {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    bool playing = true, closing = false;                      // playing: from the start of a track on, before it is open
    int looks = 0;
    PlayerUpdates updates{executor, [this] { looks++; return playing; }, [this] { return closing; }};
};
}

TEST(oneTurnLater) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    const std::pair<void (PlayerUpdates::*)(), const char*> events[] = {
        {&PlayerUpdates::trackStarted, "pt"}, {&PlayerUpdates::paused, "p"},
        {&PlayerUpdates::moved, "t"}, {&PlayerUpdates::volumeChanged, "v"}, {&PlayerUpdates::modesChanged, "p"},
        {&PlayerUpdates::coverChanged, "c"}};
    for (const auto& [event, expected] : events) {
        (s.updates.*event)();
        CHECK_EQ(panel.heard, "");
        s.executor->runMain();
        CHECK_EQ(panel.take(), expected);
    }
    s.updates.volumeChanged();
    s.updates.stopped(false);
    CHECK_EQ(panel.heard, "");
    s.executor->runMain();
    CHECK_EQ(panel.take(), "vpt");
}

TEST(everyShownPanelFollows) {
    Setup s;
    Panel first, second;
    const auto told = [&] {
        s.updates.moved();
        s.executor->runMain();
        return first.take() + "|" + second.take();
    };
    CHECK_EQ(told(), "|");                                     // nobody there yet
    s.updates.follow(first);
    s.updates.follow(second);
    CHECK_EQ(told(), "t|t");
    s.updates.follow(first);                                   // shown again: still told once
    CHECK_EQ(told(), "t|t");
    s.updates.leave(second);                                   // the last one shown goes, the other goes on
    CHECK_EQ(told(), "t|");
    s.updates.leave(second);
    s.updates.leave(first);
    CHECK_EQ(told(), "|");
}

TEST(aPanelThatLeavesWhileItIsTold) {
    Setup s;
    Panel other;
    struct Leaving final : PlayerListener {
        PlayerUpdates& updates;
        PlayerListener& other;
        int told = 0;
        Leaving(PlayerUpdates& u, PlayerListener& o) : updates(u), other(o) {}
        void playbackChanged() override { told++; updates.leave(*this); updates.leave(other); }
        void trackChanged() override { told++; }
        void volumeChanged() override {}
        void coverChanged() override {}
    } panel(s.updates, other);
    Panel stays;
    s.updates.follow(panel);
    s.updates.follow(other);
    s.updates.follow(stays);
    s.updates.stopped(false);
    s.executor->runMain();
    CHECK_EQ(panel.told, 1);
    CHECK_EQ(other.take(), "");
    CHECK_EQ(stays.take(), "pt");
}

TEST(aPanelThatJoinsDuringACall) {
    Setup s;
    Panel other;
    struct Joining final : PlayerListener {
        PlayerUpdates& updates;
        PlayerListener& other;
        Joining(PlayerUpdates& u, PlayerListener& o) : updates(u), other(o) {}
        void playbackChanged() override {}
        void trackChanged() override { updates.follow(other); }
        void volumeChanged() override {}
        void coverChanged() override {}
    } panel(s.updates, other);
    s.updates.follow(panel);
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(other.take(), "");
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(other.take(), "t");
}

TEST(aTrackThatOpensFast) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.updates.starting();
    s.executor->advance(Millis(399));
    CHECK(s.updates.waiting() && !s.updates.opening());
    CHECK_EQ(panel.take(), "");
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK_EQ(panel.take(), "pt");
    CHECK(!s.updates.waiting());
    s.executor->advance(Millis(60000));
    CHECK_EQ(panel.take(), "");
}

TEST(aTrackThatOpensSlowly) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.updates.starting();
    s.executor->advance(Millis(400));
    CHECK(s.updates.opening());
    CHECK_EQ(panel.take(), "pt");

    s.updates.stopped(true);                                   // the user goes on to another one, slow too
    s.updates.starting();
    s.executor->advance(Millis(5000));
    CHECK(s.updates.opening());
    CHECK_EQ(panel.take(), "");
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK(!s.updates.opening() && !s.updates.waiting());
    CHECK_EQ(panel.take(), "pt");
}

// A missing file or a dead stream: no new track, with a report of the stop or without.
TEST(aTrackThatNeverOpens) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.updates.starting();
    s.executor->advance(Millis(1000));
    panel.take();
    s.updates.stopped(false);
    s.executor->runMain();
    CHECK(!s.updates.opening() && !s.updates.waiting());
    CHECK_EQ(panel.take(), "pt");

    s.looks = 0;
    s.updates.starting();
    s.executor->advance(Millis(120000));                       // a server that takes its time
    CHECK(s.updates.opening());
    CHECK_EQ(panel.take(), "pt");
    CHECK_EQ(s.looks, 120);
    s.playing = false;
    s.executor->advance(Millis(999));
    CHECK(s.updates.opening());
    s.executor->advance(Millis(1));
    CHECK(!s.updates.opening() && !s.updates.waiting());
    CHECK_EQ(panel.take(), "pt");
    s.executor->advance(Millis(5000));
    CHECK_EQ(s.looks, 121);                                    // and no more of them
}

TEST(stoppedForAnother) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.playing = false;
    s.updates.stopped(true);
    s.executor->advance(Millis(999));
    CHECK(s.updates.waiting() && !s.updates.opening());        // nothing started yet
    CHECK_EQ(panel.take(), "");
    s.executor->advance(Millis(1));
    CHECK(!s.updates.waiting());
    CHECK_EQ(panel.take(), "pt");
}

TEST(openingWhileClosing) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.updates.starting();
    s.executor->runMain();
    s.closing = true;
    s.executor->advance(Millis(60000));
    CHECK_EQ(panel.take(), "");

    s.closing = false;
    s.updates.starting();
    s.executor->runMain();
    s.updates.quit();
    s.executor->advance(Millis(60000));
    CHECK_EQ(panel.take(), "");
}

TEST(anotherOutput) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.updates.outputChanged();
    CHECK_EQ(panel.heard, "");
    s.executor->runMain();
    CHECK_EQ(panel.take(), "v");
    s.executor->advance(Millis(300));
    s.updates.outputChanged();
    s.executor->advance(Millis(199));
    CHECK_EQ(panel.take(), "v");
    s.executor->advance(Millis(1));
    CHECK_EQ(panel.take(), "v");                               // the first one's second look
    s.executor->advance(Millis(299));
    CHECK_EQ(panel.take(), "");
    s.executor->advance(Millis(1));
    CHECK_EQ(panel.take(), "v");
    s.executor->advance(Millis(5000));
    CHECK_EQ(panel.take(), "");
}

TEST(noSecondLookWhileClosing) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    s.updates.outputChanged();
    s.executor->runMain();
    s.closing = true;
    s.executor->advance(Millis(1000));
    CHECK_EQ(panel.take(), "v");

    s.closing = false;
    s.updates.outputChanged();
    s.executor->runMain();
    s.updates.quit();
    s.executor->advance(Millis(1000));
    CHECK_EQ(panel.take(), "v");
}

TEST(postedAndThenGone) {
    const auto executor = std::make_shared<ManualExecutor>();
    Panel panel;
    {
        PlayerUpdates updates(executor, [] { return true; }, [] { return false; });
        updates.follow(panel);
        updates.outputChanged();
        executor->runMain();
        updates.moved();
    }
    executor->advance(Millis(1000));
    CHECK_EQ(panel.take(), "v");
}

TEST(manyChangesOfPlaylists) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    for (int i = 0; i < 5000; i++) s.updates.playlistsChanged();
    s.executor->advance(Millis(100));
    for (int i = 0; i < 5000; i++) s.updates.playlistsChanged();   // the edit goes on, a turn later
    s.executor->advance(Millis(149));
    CHECK_EQ(panel.take(), "");
    s.executor->advance(Millis(1));
    CHECK_EQ(panel.take(), "t");
    s.executor->advance(Millis(5000));
    CHECK_EQ(panel.take(), "");
    s.updates.playlistsChanged();                              // and the next one tells again
    s.executor->advance(Millis(250));
    CHECK_EQ(panel.take(), "t");
    s.updates.playlistsChanged();
    s.updates.quit();
    s.executor->advance(Millis(5000));
    CHECK_EQ(panel.take(), "");
}

TEST(infoOfAStream) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    for (int i = 0; i < 25; i++) {
        s.updates.infoChanged();
        s.executor->advance(Millis(100));
    }
    CHECK_EQ(panel.take(), "tt");
    s.executor->advance(Millis(5000));
    CHECK_EQ(panel.take(), "t");
    s.updates.infoChanged();
    s.executor->advance(Millis(500));
    s.updates.moved();                                         // told with the time
    s.executor->advance(Millis(5000));
    CHECK_EQ(panel.take(), "t");
    s.updates.infoChanged();
    s.executor->runMain();
    s.closing = true;
    s.executor->advance(Millis(5000));
    CHECK_EQ(panel.take(), "");
}

TEST(aNumberForEachTrack) {
    Setup s;
    const auto after = [&](auto report) {
        const unsigned before = s.updates.track();
        report();
        s.executor->runMain();
        return s.updates.track() != before;
    };
    CHECK(after([&] { s.updates.trackStarted(); }));
    CHECK(!after([&] { s.updates.moved(); s.updates.paused(); s.updates.modesChanged(); }));
    CHECK(after([&] { s.updates.stopped(true); }));
    CHECK(after([&] { s.updates.stopped(false); }));
}
