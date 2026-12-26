#include "queue_manager/PanelReload.h"
#include "common/Observers.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include <stdexcept>

using namespace jl;
using namespace jl::queue_manager;

namespace {
struct Panel {
    Panel(const std::shared_ptr<ManualExecutor>& executor, ObserverList<>& changes)
        : reload(executor, [this] { ++reloads; }), token(changes.add([this] { reload.queueChanged(); })) {}
    int reloads = 0;
    PanelReload reload;
    ObserverList<>::Token token;
};
struct Fixture {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    ObserverList<> changes;
    int failures = 0;
    void change(int times) { for (int i = 0; i < times; ++i) changes.notify(); }
    std::function<void()> failed() { return [this] { ++failures; }; }
};
}

TEST(aBurstIsOneReload) {
    Fixture f;
    Panel p(f.executor, f.changes);
    f.change(20);
    CHECK_EQ(p.reloads, 0);
    f.executor->advance(Millis(49));
    CHECK_EQ(p.reloads, 0);
    f.executor->advance(Millis(1));
    CHECK_EQ(p.reloads, 1);
    f.executor->advance(Millis(1000));
    CHECK_EQ(p.reloads, 1);
}

TEST(eachChangeStartsTheDelayAgain) {
    Fixture f;
    Panel p(f.executor, f.changes);
    for (int i = 0; i < 10; ++i) {
        f.change(1);
        f.executor->advance(Millis(40));
    }
    CHECK_EQ(p.reloads, 0);
    f.executor->advance(Millis(10));
    CHECK_EQ(p.reloads, 1);
    f.change(1);
    f.executor->advance(Millis(50));
    CHECK_EQ(p.reloads, 2);
}

TEST(ownRebuildReloadsOnceAndAtOnce) {
    Fixture f;
    Panel p(f.executor, f.changes);
    bool before = false;
    p.reload.rebuild([&] { f.change(8); before = p.reloads == 0; }, f.failed());
    CHECK(before);
    CHECK_EQ(p.reloads, 1);
    f.executor->advance(Millis(1000));
    CHECK_EQ(p.reloads, 1);
    CHECK_EQ(f.failures, 0);
}

TEST(otherPanelsHearARebuild) {
    Fixture f;
    Panel own(f.executor, f.changes), other(f.executor, f.changes);
    own.reload.rebuild([&] { f.change(8); }, f.failed());
    CHECK_EQ(other.reloads, 0);
    f.executor->advance(Millis(50));
    CHECK_EQ(own.reloads, 1);
    CHECK_EQ(other.reloads, 1);
}

TEST(aRebuildLeavesAnEarlierReloadWaiting) {
    Fixture f;
    Panel p(f.executor, f.changes);
    f.change(1);
    f.executor->advance(Millis(30));
    p.reload.rebuild([&] { f.change(8); }, f.failed());
    CHECK_EQ(p.reloads, 1);
    f.executor->advance(Millis(20));
    CHECK_EQ(p.reloads, 2);
}

TEST(aRebuildThatThrowsDoesNotSilenceThePanel) {
    Fixture f;
    Panel p(f.executor, f.changes);
    int reloadsWhenTold = -1;
    p.reload.rebuild([&] { f.change(2); throw std::runtime_error("no queue"); }, [&] { reloadsWhenTold = p.reloads; });
    CHECK_EQ(reloadsWhenTold, 0);
    CHECK_EQ(p.reloads, 1);
    p.reload.rebuild([] { throw 1; }, f.failed());                 // the SDK's exceptions needn't be std::exception
    CHECK_EQ(f.failures, 1);
    CHECK_EQ(p.reloads, 2);
    f.change(1);
    f.executor->advance(Millis(50));
    CHECK_EQ(p.reloads, 3);
}

TEST(aPanelRemovedWhileItWaits) {
    Fixture f;
    Panel stays(f.executor, f.changes);
    int reloads = 0;
    {
        PanelReload gone(f.executor, [&] { ++reloads; });
        const auto token = f.changes.add([&] { gone.queueChanged(); });
        f.change(3);
    }
    f.executor->advance(Millis(50));
    CHECK_EQ(reloads, 0);
    CHECK_EQ(stays.reloads, 1);
    f.change(1);
    f.executor->advance(Millis(50));
    CHECK_EQ(reloads, 0);
    CHECK_EQ(stays.reloads, 2);
}

TEST(waitsForMenusAndDrags) {
    Fixture f;
    Panel p(f.executor, f.changes);
    f.executor->setTracking(true);
    f.change(1);
    f.executor->advance(Millis(500));
    CHECK_EQ(p.reloads, 0);
    f.executor->setTracking(false);
    f.executor->advance(Millis(0));
    CHECK_EQ(p.reloads, 1);
}

TEST(nothingAfterItStops) {
    Fixture f;
    Panel p(f.executor, f.changes);
    f.change(1);
    p.reload.stop();
    f.executor->advance(Millis(50));
    CHECK_EQ(p.reloads, 0);                                        // the one that waited
    f.change(1);
    f.executor->advance(Millis(50));
    CHECK_EQ(p.reloads, 0);
    bool changed = false;
    p.reload.rebuild([&] { changed = true; }, f.failed());
    CHECK(changed);
    CHECK_EQ(p.reloads, 0);
}
