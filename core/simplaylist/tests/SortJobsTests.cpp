//
//  SortJobsTests.cpp
//  foo_simplaylist_mac
//
//  Header sorts with their lane, the workers and main run by hand: an answer, a cancel at each point, and a quit.
//

#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "simplaylist/SortJobs.h"

using namespace jl::simplaylist;

namespace {

constexpr char kLane[] = "foo_simplaylist.header_sort";

struct Box {
    jl::ManualExecutor executor;
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quit{gate};
    SortJobs jobs{executor, quit, [](const char *, const std::function<void()> &body) {
                      body();
                      return true;
                  }};
    int alive = 0, aborts = 0, sorted = 0;
    std::function<void()> whileSorting;
    std::vector<std::optional<std::vector<size_t>>> answers;

    struct Work final : SortWork {
        Box &box;
        bool fails, aborted = false;
        Work(Box &b, bool f) : box(b), fails(f) { box.alive++; }
        ~Work() override { box.alive--; }
        Order order() override {
            box.sorted++;
            if (box.whileSorting) box.whileSorting();
            if (fails || aborted) return nullptr;
            return std::make_shared<std::vector<size_t>>(std::vector<size_t>{1, 0});
        }
        void abort() override {
            CHECK(!box.executor.onMain(), "an abort goes off main");
            box.aborts++;
            aborted = true;
        }
        bool isAborted() const override { return aborted; }
    };
    SortJobPtr start(bool fails = false) {
        return jobs.start(std::make_unique<Work>(*this, fails), [this](auto order) { answers.push_back(std::move(order)); });
    }
    size_t inside() { return gate.waitForDrain(jl::Millis(0)); }
};
const std::vector<size_t> kOrder{1, 0};

}  // namespace

int main() {
    {
        g_context = "an order";
        Box box;
        const SortJobPtr job = box.start(), failing = box.start(true);
        CHECK(job && box.answers.empty() && box.inside() == 2, "out, each with a place");
        box.executor.runLane(kLane);
        CHECK(box.alive == 0 && box.inside() == 0 && box.answers.empty(), "worked out, and nothing held on the way to main");
        box.executor.runMain();
        CHECK(box.answers.size() == 2 && box.answers[0] == kOrder && !box.answers[1], "the order, and none for a failure");
        job->cancel();
        box.executor.runAll();
        CHECK(box.answers.size() == 2 && box.aborts == 0, "a cancel after its answer does nothing");
    }
    {
        g_context = "a cancel";
        Box box;
        const SortJobPtr queued = box.start();
        queued->cancel();
        queued->cancel();
        CHECK(box.answers.empty() && box.aborts == 0, "nothing inside the call");
        box.executor.runWorkers();
        CHECK_EQ(box.aborts, 1, "aborted once");
        box.executor.runAll();
        CHECK(box.sorted == 0 && box.answers.size() == 1 && !box.answers[0], "never sorted, and answered with none");

        const SortJobPtr back = box.start();
        box.executor.runLane(kLane);
        back->cancel();
        box.executor.runAll();
        CHECK(box.answers.size() == 2 && !box.answers[1], "with its order on the way: none");
        CHECK_EQ(box.aborts, 1, "and nothing left to abort");
    }
    {
        g_context = "a quit";
        Box box;
        auto command = std::make_shared<int>();
        const std::weak_ptr<int> held = command;
        box.jobs.start(std::make_unique<Box::Work>(box, false), [&box, command](auto order) { box.answers.push_back(order); });
        command.reset();
        const SortJobPtr second = box.start();
        CHECK_EQ(box.inside(), 2, "a quit's wait covers both");
        box.gate.beginShutdown();
        box.jobs.stopForQuit();
        CHECK(held.expired(), "what the commands gave goes at once");
        second->cancel();
        box.executor.runAll();
        CHECK(box.aborts == 2 && box.sorted == 0 && box.alive == 0 && box.inside() == 0, "both aborted and gone");
        CHECK(box.answers.empty(), "no answer");
        CHECK(!box.start() && box.alive == 0, "no more sorts");
    }
    {
        g_context = "a quit with an order on its way";
        Box box;
        box.start();
        box.executor.runLane(kLane);
        box.gate.beginShutdown();
        box.executor.runMain();
        CHECK(box.answers.empty(), "no answer");
        box.jobs.stopForQuit();
        box.executor.runAll();
        CHECK(box.answers.empty() && box.aborts == 0, "nor after the stop");
    }
    TEST_MAIN_END();
}
