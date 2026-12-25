//
//  RequestHandleTests.cpp
//
//  The request handle's state machine, driven by event tables: a request
//  delivers exactly once, gives its slot back exactly once, refuses attempts
//  after a cancel, and reports cancelled whenever a cancel came before the
//  ending. Then the operation handle, and a concurrency run of cancel against
//  finish.
//

#include "tidal/RequestHandle.h"
#include "common/tests/Check.h"
#include <atomic>
#include <string>
#include <thread>
#include <vector>

using namespace jl::tidal;

namespace {

struct FakeTask final : CancellableTask {
    std::atomic<int> cancelCount{0};
    void cancel() override { ++cancelCount; }
};

struct FakeChild final : Cancellable {
    std::atomic<int> cancelCount{0};
    void cancel() override { ++cancelCount; }
    bool isCancelled() const override { return cancelCount > 0; }
};

enum Event { Acquire, Begin1, Begin2, Cancel, Finish };

struct Row {
    const char* name;
    std::vector<Event> events;
    // Expected return of each Acquire / Begin, in order of appearance.
    std::vector<bool> proceeds;
    int deliveries;          // finishes that said deliver
    int slotReleases;        // finishes that said releaseSlot
    bool deliveredCancelled; // the delivering finish said asCancelled
    RequestState finalState;
    bool cancelled;
    int task1Cancels;
    int task2Cancels;
};

const Row kRows[] = {
    {"plain success", {Acquire, Begin1, Finish},
     {true, true}, 1, 1, false, RequestState::Done, false, 0, 0},
    {"retry registers the new task", {Acquire, Begin1, Begin2, Finish},
     {true, true, true}, 1, 1, false, RequestState::Done, false, 0, 0},
    {"cancel while queued: slot back at once, cancelled", {Cancel, Acquire, Finish},
     {false}, 1, 1, true, RequestState::Done, true, 0, 0},
    {"cancel between slot and first attempt", {Acquire, Cancel, Begin1, Finish},
     {true, false}, 1, 1, true, RequestState::Done, true, 0, 0},
    {"cancel in flight aborts the task", {Acquire, Begin1, Cancel, Finish},
     {true, true}, 1, 1, true, RequestState::Done, true, 1, 0},
    {"cancel during a retry aborts only the current task", {Acquire, Begin1, Begin2, Cancel, Finish},
     {true, true, true}, 1, 1, true, RequestState::Done, true, 0, 1},
    {"cancel in the retry wait refuses the next attempt", {Acquire, Begin1, Cancel, Begin2, Finish},
     {true, true, false}, 1, 1, true, RequestState::Done, true, 1, 0},
    {"cancel twice is one cancel", {Acquire, Begin1, Cancel, Cancel, Finish},
     {true, true}, 1, 1, true, RequestState::Done, true, 1, 0},
    {"cancel after the ending is a no-op", {Acquire, Begin1, Finish, Cancel},
     {true, true}, 1, 1, false, RequestState::Done, false, 0, 0},
    {"second finish delivers nothing, releases nothing", {Acquire, Begin1, Finish, Finish},
     {true, true}, 1, 1, false, RequestState::Done, false, 0, 0},
    {"data that arrives after a cancel is still cancelled", {Acquire, Begin1, Cancel, Finish, Finish},
     {true, true}, 1, 1, true, RequestState::Done, true, 1, 0},
    {"ending before any slot releases nothing", {Finish},
     {}, 1, 0, false, RequestState::Done, false, 0, 0},
    {"late slot after the ending is still given back", {Finish, Acquire, Finish},
     {false}, 1, 1, false, RequestState::Done, false, 0, 0},
    {"no attempt after the ending", {Acquire, Finish, Begin1},
     {true, false}, 1, 1, false, RequestState::Done, false, 0, 0},
};

// The row's name goes in front of both sides, so a failure says which one it was.
std::string named(const Row& row, int value) { return std::string(row.name) + ": " + std::to_string(value); }

void runRow(const Row& row) {
    RequestHandle h;
    const auto t1 = std::make_shared<FakeTask>();
    const auto t2 = std::make_shared<FakeTask>();
    std::vector<bool> proceeds;
    int deliveries = 0, releases = 0;
    bool deliveredCancelled = false;
    for (Event e : row.events) {
        switch (e) {
            case Acquire: proceeds.push_back(h.slotAcquired()); break;
            case Begin1: proceeds.push_back(h.beginAttempt(t1)); break;
            case Begin2: proceeds.push_back(h.beginAttempt(t2)); break;
            case Cancel: h.cancel(); break;
            case Finish: {
                const RequestEnding end = h.finish();
                if (end.deliver) {
                    ++deliveries;
                    deliveredCancelled = end.asCancelled;
                }
                if (end.releaseSlot) ++releases;
                break;
            }
        }
    }
    CHECK_EQ(named(row, proceeds == row.proceeds), named(row, true));
    CHECK_EQ(named(row, deliveries), named(row, row.deliveries));
    CHECK_EQ(named(row, releases), named(row, row.slotReleases));
    CHECK_EQ(named(row, deliveredCancelled), named(row, row.deliveredCancelled));
    CHECK_EQ(named(row, int(h.state())), named(row, int(row.finalState)));
    CHECK_EQ(named(row, h.isCancelled()), named(row, row.cancelled));
    CHECK_EQ(named(row, t1->cancelCount), named(row, row.task1Cancels));
    CHECK_EQ(named(row, t2->cancelCount), named(row, row.task2Cancels));
}

template <class Work> void onThreads(int count, Work work) {
    std::vector<std::thread> threads;
    for (int i = 0; i < count; ++i) threads.emplace_back(work, i);
    for (std::thread& t : threads) t.join();
}

}

TEST(requestHandleTable) {
    for (const Row& row : kRows) runRow(row);
}

TEST(statesOnTheWay) {
    RequestHandle h;
    CHECK(h.state() == RequestState::Queued);
    h.slotAcquired();
    CHECK(h.state() == RequestState::Running);
    h.cancel();
    CHECK(h.state() == RequestState::Cancelled);
    h.finish();
    CHECK(h.state() == RequestState::Done);

    RequestHandle queued;
    queued.cancel();
    CHECK(queued.state() == RequestState::Cancelled);
}

// A task whose destructor comes back into the handle: it would deadlock under the lock.
TEST(tasksDieOutsideTheLock) {
    struct Reentrant final : CancellableTask {
        explicit Reentrant(RequestHandle& h) : handle(h) {}
        ~Reentrant() override { handle.isCancelled(); }
        void cancel() override { handle.isCancelled(); }
        RequestHandle& handle;
    };
    RequestHandle h;
    h.slotAcquired();
    CHECK(h.beginAttempt(std::make_shared<Reentrant>(h)));
    CHECK(h.beginAttempt(std::make_shared<Reentrant>(h)));
    CHECK(h.finish().deliver);
    RequestHandle cancelled;
    cancelled.slotAcquired();
    CHECK(cancelled.beginAttempt(std::make_shared<Reentrant>(cancelled)));
    cancelled.cancel();
    CHECK(cancelled.isCancelled());
}

TEST(operationWithoutHandler) {
    OperationHandle op;
    const auto a = std::make_shared<FakeChild>();
    const auto b = std::make_shared<FakeChild>();
    CHECK(op.addChild(a));
    CHECK(op.addChild(nullptr));
    op.cancel();
    CHECK(op.isCancelled());
    CHECK(!op.isFinished());
    CHECK_EQ(a->cancelCount.load(), 1);
    CHECK(!op.addChild(b));                 // a child added after the cancel is refused
    CHECK_EQ(b->cancelCount.load(), 1);     // and cancelled at once
    op.cancel();
    CHECK_EQ(a->cancelCount.load(), 1);

    const OperationEnding first = op.finish();
    CHECK(first.first);
    CHECK(first.asCancelled);
    const OperationEnding second = op.finish();
    CHECK(!second.first);
    CHECK(!second.asCancelled);
}

TEST(operationWithHandler) {
    int handled = 0;
    OperationHandle op([&handled] { ++handled; });
    const auto a = std::make_shared<FakeChild>();
    op.addChild(a);
    op.cancel();
    CHECK_EQ(handled, 1);
    CHECK(op.isFinished());                 // the handler claims the ending
    CHECK_EQ(a->cancelCount.load(), 1);
    op.cancel();
    CHECK_EQ(handled, 1);
    CHECK(!op.finish().first);

    int late = 0;
    OperationHandle done([&late] { ++late; });
    const OperationEnding ending = done.finish();
    CHECK(ending.first);
    CHECK(!ending.asCancelled);
    done.cancel();
    CHECK_EQ(late, 0);
    CHECK(!done.isCancelled());
}

TEST(endingReleasesChildren) {
    const auto child = std::make_shared<FakeChild>();
    OperationHandle op;
    op.addChild(child);
    CHECK_EQ(child.use_count(), 2);
    op.finish();
    CHECK_EQ(child.use_count(), 1);
    CHECK(op.addChild(child));              // after the ending a child is neither kept nor cancelled
    CHECK_EQ(child.use_count(), 1);
    CHECK_EQ(child->cancelCount.load(), 0);
}

// Cancel and finish race on many threads. Whatever wins, the completion is
// delivered once and the slot comes back once.
TEST(cancelFinishRace) {
    const int kRounds = 500;
    int badDeliveries = 0, badReleases = 0, badEndings = 0;
    for (int round = 0; round < kRounds; ++round) {
        RequestHandle h;
        h.slotAcquired();
        h.beginAttempt(std::make_shared<FakeTask>());
        std::atomic<int> deliveries{0}, releases{0};
        onThreads(4, [&](int i) {
            if (i % 2 == 0) {
                h.cancel();
            } else {
                const RequestEnding end = h.finish();
                deliveries += end.deliver;
                releases += end.releaseSlot;
            }
        });
        badDeliveries += deliveries != 1;
        badReleases += releases != 1;

        std::atomic<int> endings{0};
        OperationHandle op([&endings] { ++endings; });
        onThreads(4, [&](int i) {
            if (i % 2 == 0) op.cancel();
            else endings += op.finish().first;
        });
        badEndings += endings != 1;
    }
    CHECK_EQ(badDeliveries, 0);
    CHECK_EQ(badReleases, 0);
    CHECK_EQ(badEndings, 0);
}
