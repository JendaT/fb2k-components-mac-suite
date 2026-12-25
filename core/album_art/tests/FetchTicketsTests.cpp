#include "album_art/FetchTickets.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

#include <stdexcept>

using namespace jl::album_art;
using jl::ManualExecutor;
using jl::Millis;
using jl::ShutdownGate;

namespace {

struct Log { int stopped = 0, released = 0; bool stoppedOnMain = false; };
struct Work {
    Work(Log& l, const ManualExecutor& e, bool f = false) : log(l), executor(e), fails(f) {}
    ~Work() { ++log.released; }
    void stop() {
        ++log.stopped;
        log.stoppedOnMain = log.stoppedOnMain || executor.onMain();
        if (fails) throw std::runtime_error("a notification failed");
    }
    Log& log;
    const ManualExecutor& executor;
    bool fails;
};
using Tickets = FetchTickets<Work>;

TEST(theTaskHoldsThePlace) {
    ShutdownGate gate;
    ManualExecutor executor;
    Tickets tickets(gate, executor);
    Log log;
    {
        auto ticket = tickets.make(log, executor);
        CHECK(static_cast<bool>(*ticket));
        executor.post(jl::Priority::UserInitiated, [ticket] {});
    }
    CHECK_EQ(gate.waitForDrain(Millis(0)), 1u);
    executor.runWorkers();
    CHECK_EQ(gate.waitForDrain(Millis(0)), 0u);
    CHECK_EQ(log.released, 1);
    CHECK_EQ(log.stopped, 0);
}

TEST(closedGateRefuses) {
    ShutdownGate gate;
    ManualExecutor executor;
    Tickets tickets(gate, executor);
    Log log;
    gate.beginShutdown();
    const auto ticket = tickets.make(log, executor);
    CHECK(!*ticket);
    tickets.stopAll();                                             // a refused one isn't in the list
    executor.runAll();
    CHECK_EQ(log.stopped, 0);
}

TEST(aNewerFetchStopsTheOneBefore) {
    ShutdownGate gate;
    ManualExecutor executor;
    Tickets tickets(gate, executor);
    Log first, second;
    auto older = tickets.make(first, executor);
    const auto newer = tickets.make(second, executor);
    tickets.stop({older});
    CHECK_EQ(first.stopped, 0);                                    // not on the caller's thread
    older.reset();
    CHECK_EQ(gate.waitForDrain(Millis(0)), 2u);                    // the stop still holds the place
    executor.runWorkers();
    CHECK_EQ(first.stopped, 1);
    CHECK(!first.stoppedOnMain);
    CHECK_EQ(first.released, 1);
    CHECK_EQ(second.stopped, 0);
    CHECK_EQ(gate.waitForDrain(Millis(0)), 1u);
}

TEST(theQuitStopsAllThatAreOut) {
    ShutdownGate gate;
    ManualExecutor executor;
    Tickets tickets(gate, executor);
    Log gone, failing, last;
    tickets.make(gone, executor);
    auto a = tickets.make(failing, executor, true);
    auto b = tickets.make(last, executor);
    gate.beginShutdown();
    tickets.stopAll();
    tickets.stopAll();                                             // each is stopped once
    a.reset();
    b.reset();
    CHECK_EQ(gate.waitForDrain(Millis(0)), 2u);
    executor.runWorkers();
    CHECK_EQ(gone.stopped, 0);
    CHECK_EQ(failing.stopped, 1);                                  // and what it threw goes nowhere
    CHECK_EQ(last.stopped, 1);
    CHECK_EQ(gate.waitForDrain(Millis(0)), 0u);
    tickets.stopAll();
    executor.runAll();
    CHECK_EQ(last.stopped, 1);
}

}  // namespace
