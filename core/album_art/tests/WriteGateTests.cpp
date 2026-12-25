#include "album_art/WriteGate.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

#include <atomic>
#include <thread>

using namespace jl;
using jl::album_art::WriteGate;

namespace {

struct Setup {
    ManualExecutor executor;
    WriteGate gate{executor.makeLane("files", Priority::Utility)};
    void run() { executor.runLane("files"); }
};
struct Flag {
    void set() { std::lock_guard lock(mutex); on = true; changed.notify_all(); }
    bool wait(int ms = 20000) { std::unique_lock lock(mutex); return changed.wait_for(lock, std::chrono::milliseconds(ms), [this] { return on; }); }
    std::mutex mutex;
    std::condition_variable changed;
    bool on = false;
};

TEST(inTurn) {
    Setup s;
    std::string order;
    for (const char c : {'a', 'b'}) s.gate.post([&order, c](WriteGate::Turn& turn) { if (turn.begin()) order += c; });
    CHECK_EQ(order, "");
    s.run();
    CHECK_EQ(order, "ab");
}

TEST(quitBeforeItsTurn) {
    Setup s;
    bool ran = false;
    const auto held = std::make_shared<int>(1);
    s.gate.post([&ran, held](WriteGate::Turn&) { ran = true; });
    s.gate.close();
    CHECK_EQ(held.use_count(), 1);
    s.gate.post([&ran](WriteGate::Turn&) { ran = true; });         // and one that comes later
    s.run();
    CHECK(!ran);
}

// The job runs on another thread, as the lane's.
TEST(quitDuringAWriteWaitsForIt) {
    Setup s;
    Flag writing, mayEnd;
    std::atomic<bool> aborted = false, written = false, closed = false;
    s.gate.post([&](WriteGate::Turn& turn) {
        turn.abortBy([&] { aborted = true; });
        CHECK(turn.begin());
        writing.set();
        CHECK(mayEnd.wait());
        written = true;
    });
    std::thread lane([&] { s.run(); });
    CHECK(writing.wait());
    std::thread quit([&] { s.gate.close(); CHECK(written); closed = true; });
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
    CHECK(!closed);
    mayEnd.set();
    quit.join();
    lane.join();
    CHECK(!aborted);
}

TEST(quitAbortsOneThatWaits) {
    Setup s;
    Flag waiting, aborted;
    bool begun = true;
    s.gate.post([&](WriteGate::Turn& turn) {
        turn.abortBy([&] { aborted.set(); });
        waiting.set();
        CHECK(aborted.wait());
        begun = turn.begin();
    });
    std::thread lane([&] { s.run(); });
    CHECK(waiting.wait());
    s.gate.close();
    lane.join();
    CHECK(!begun);
}

// The quit comes while a job looks around, before it says what ends its waiting.
TEST(aWaitThatStartsTooLate) {
    Setup s;
    Flag inside;
    int aborts = 0;
    s.gate.post([&](WriteGate::Turn& turn) {
        inside.set();
        while (turn.begin()) std::this_thread::sleep_for(std::chrono::milliseconds(1));
        turn.abortBy([&] { ++aborts; });
    });
    std::thread lane([&] { s.run(); });
    CHECK(inside.wait());
    s.gate.close();
    lane.join();
    CHECK_EQ(aborts, 1);
}

TEST(anEarlierJobsAbortIsForgotten) {
    Setup s;
    int aborts = 0;
    s.gate.post([&](WriteGate::Turn& turn) { turn.abortBy([&] { ++aborts; }); });
    s.run();
    s.gate.close();
    CHECK_EQ(aborts, 0);
}

}  // namespace
