//
//  ActivePlaylistWatchTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "shell/ActivePlaylistWatch.h"

using namespace jl;
using namespace jl::shell;

namespace {

GuidBytes guid(std::uint8_t n) {
    GuidBytes g;
    g.fill(n);
    return g;
}

struct Fixture : ActivePlaylistSource, Log {
    struct Follower : ActivePlaylistFollower {
        Fixture& f;
        std::string name;
        std::function<void()> then;
        Follower(Fixture& owner, std::string n) : f(owner), name(std::move(n)) {}
        void activePlaylistChanged(bool toBrowser, bool on) override {
            f.calls += name + (toBrowser ? "+" : "-") + (on ? "on" : "off") + ";";
            if (then) then();
        }
    };

    std::string calls;
    std::vector<GuidBytes> playlists{guid(1), guid(2), guid(3)};
    std::size_t activeIndex = 0;
    Changed changed;
    std::weak_ptr<void> watchAlive;
    bool watchThrows = false, mouse = false;
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    ShellConfig config{store};
    QuitState quit;
    ManualExecutor executor;
    std::unique_ptr<ActivePlaylistWatch> watcher =
        std::make_unique<ActivePlaylistWatch>(*this, config, quit, *this, executor, [this] { return mouse; });
    Follower a{*this, "a"}, b{*this, "b"};

    Fixture() {
        store->setInt("jl.browsing.enabled", 1);
        store->setString("jl.browsing.owner.browser", "02020202-0202-0202-0202-020202020202");
    }
    std::string take() { return std::exchange(calls, {}); }
    void activate(std::size_t index) {
        const std::size_t before = std::exchange(activeIndex, index);
        if (changed) changed(before, index);
    }

    std::shared_ptr<void> watch(Changed c) override {
        if (watchThrows) throw 5;
        changed = std::move(c);
        auto alive = std::make_shared<int>(0);
        watchAlive = alive;
        return alive;
    }
    std::optional<GuidBytes> guidAt(std::size_t i) override { return i < playlists.size() ? std::optional(playlists[i]) : std::nullopt; }
    std::optional<GuidBytes> active() override { return guidAt(activeIndex); }
    void line(std::string_view t) override { calls += "[" + std::string(t) + "]"; }
};

const std::string kFollowed = "[active playlist: followed for the Browser page]";
const std::string kEnded = "[active playlist: no longer followed]";

}  // namespace

TEST(followedOnlyWhileThereIsAFollower) {
    Fixture f;
    f.watcher->follow(f.a, false);
    CHECK_EQ(f.take(), "");
    f.watcher->follow(f.a, true);
    CHECK_EQ(f.take(), kFollowed);
    f.watcher->follow(f.a, true);
    f.watcher->follow(f.b, true);
    f.watcher->follow(f.a, false);
    CHECK_EQ(f.take(), "");
    CHECK(!f.watchAlive.expired());
    f.watcher->follow(f.b, false);
    CHECK_EQ(f.take(), kEnded);
    CHECK(f.watchAlive.expired());
    f.watcher->follow(f.a, true);
    CHECK_EQ(f.take(), kFollowed);
}

TEST(changesArePassedOnAsThingsAreThen) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.watcher->follow(f.b, true);
    f.take();
    f.activate(1);
    CHECK_EQ(f.take(), "a+on;b+on;");
    f.activate(2);
    CHECK_EQ(f.take(), "a-on;b-on;");
    f.activate(SIZE_MAX);
    CHECK_EQ(f.take(), "a-on;b-on;");
    f.store->setInt("jl.browsing.enabled", 0);
    f.activate(1);
    CHECK_EQ(f.take(), "a-off;b-off;");
    f.store->setInt("jl.browsing.enabled", 1);
    f.store->setString("jl.browsing.owner.browser", "nothing");
    f.activate(1);
    CHECK_EQ(f.take(), "a-on;b-on;");
}

TEST(aFollowerMayStopWhileAnotherIsTold) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.watcher->follow(f.b, true);
    f.take();
    f.a.then = [&] { f.watcher->follow(f.b, false); };
    f.activate(1);
    CHECK_EQ(f.take(), "a+on;");
}

TEST(aChangeDuringADragWaitsForTheMouse) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.take();
    f.mouse = true;
    f.activate(1);
    f.activate(2);
    f.executor.advance(Millis(500));
    CHECK_EQ(f.take(), "");
    f.activate(1);
    f.mouse = false;
    f.executor.advance(Millis(49));
    f.executor.advance(Millis(1));
    CHECK_EQ(f.take(), "a+on;");
    f.executor.advance(Millis(500));
    CHECK_EQ(f.take(), "");  // once
    f.activate(2);
    CHECK_EQ(f.take(), "a-on;");
}

TEST(theMouseIsCheckedDuringTrackingToo) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.take();
    f.executor.setTracking(true);
    f.mouse = true;
    f.activate(1);
    f.mouse = false;
    f.executor.advance(Millis(50));
    CHECK_EQ(f.take(), "a+on;");
}

TEST(backWhereTheDragBegan) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.take();
    f.mouse = true;
    f.activate(1);
    f.activate(0);
    f.mouse = false;
    f.executor.advance(Millis(50));
    CHECK_EQ(f.take(), "[active playlist: back to the one before at mouse-up; pages stay]");
    // The next drag counts from its own start.
    f.mouse = true;
    f.activate(2);
    f.mouse = false;
    f.executor.advance(Millis(50));
    CHECK_EQ(f.take(), "a-on;");
}

TEST(stoppingDropsAWaitingChange) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.mouse = true;
    f.activate(1);
    f.watcher->follow(f.a, false);
    f.watcher->follow(f.a, true);
    f.take();
    f.mouse = false;
    f.executor.advance(Millis(500));
    CHECK_EQ(f.take(), "");
}

TEST(quitting) {
    Fixture f;
    f.watcher->follow(f.a, true);
    f.mouse = true;
    f.activate(1);
    f.take();
    f.quit.begin();
    CHECK_EQ(f.take(), kEnded);
    CHECK(f.watchAlive.expired());
    f.mouse = false;
    f.executor.advance(Millis(500));
    f.activate(2);
    f.watcher->follow(f.a, false);
    f.watcher->follow(f.b, true);
    CHECK_EQ(f.take(), "");
}

TEST(withoutTheCallbackTheNextFollowerTriesAgain) {
    Fixture f;
    f.watchThrows = true;
    f.watcher->follow(f.a, true);
    CHECK_EQ(f.take(), "[active playlist: could not register the playlist callback]");
    f.watchThrows = false;
    f.watcher->follow(f.a, true);
    CHECK_EQ(f.take(), "");
    f.watcher->follow(f.b, true);
    CHECK_EQ(f.take(), kFollowed);
}
