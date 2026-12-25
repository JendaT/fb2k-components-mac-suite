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
    std::string take() { return std::exchange(heard, {}); }
};
struct Setup {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    bool closing = false;
    PlayerUpdates updates{executor, [this] { return closing; }};
};
}

TEST(oneTurnLater) {
    Setup s;
    Panel panel;
    s.updates.follow(panel);
    const std::pair<void (PlayerUpdates::*)(), const char*> events[] = {
        {&PlayerUpdates::trackStarted, "pt"}, {&PlayerUpdates::stopped, "pt"}, {&PlayerUpdates::paused, "p"},
        {&PlayerUpdates::moved, "t"}, {&PlayerUpdates::volumeChanged, "v"}};
    for (const auto& [event, expected] : events) {
        (s.updates.*event)();
        CHECK_EQ(panel.heard, "");
        s.executor->runMain();
        CHECK_EQ(panel.take(), expected);
    }
    s.updates.volumeChanged();
    s.updates.stopped();
    s.executor->runMain();
    CHECK_EQ(panel.take(), "vpt");
}

// Of several panels only the last one shown follows the player, and none after it has gone.
TEST(onlyTheLastPanelShown) {
    Setup s;
    Panel first, second;
    s.updates.moved();
    s.executor->runMain();                                     // nobody there yet

    s.updates.follow(first);
    s.updates.moved();
    s.updates.follow(second);                                  // before its turn: the later one hears it
    s.executor->runMain();
    CHECK_EQ(first.take(), "");
    CHECK_EQ(second.take(), "t");

    s.updates.leave(first);
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(second.take(), "t");

    s.updates.leave(second);
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(first.take(), "");
    CHECK_EQ(second.take(), "");
}

TEST(aPanelThatLeavesWhileItIsTold) {
    Setup s;
    struct Leaving final : PlayerListener {
        PlayerUpdates& updates;
        int told = 0;
        explicit Leaving(PlayerUpdates& u) : updates(u) {}
        void playbackChanged() override { told++; updates.leave(*this); }
        void trackChanged() override { told++; }
        void volumeChanged() override {}
    } panel(s.updates);
    s.updates.follow(panel);
    s.updates.stopped();
    s.executor->runMain();
    CHECK_EQ(panel.told, 1);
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
        PlayerUpdates updates(executor, [] { return false; });
        updates.follow(panel);
        updates.outputChanged();
        executor->runMain();
        updates.moved();
    }
    executor->advance(Millis(1000));
    CHECK_EQ(panel.take(), "v");
}
