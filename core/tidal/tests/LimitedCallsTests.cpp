//
//  LimitedCallsTests.cpp
//

#include "common/tests/Check.h"
#include "tidal/LimitedCalls.h"
#include <thread>

using namespace jl;
using namespace jl::tidal;

/// Calls that the test answers.
struct Calls {
    std::vector<std::size_t> made;
    std::vector<Task> open;
    int ends = 0;

    void make(std::size_t count, std::size_t limit) {
        makeLimitedCalls(count, limit, [this](std::size_t i, Task answered) { made.push_back(i); open.push_back(std::move(answered)); }, [this] { ++ends; });
    }
    void answer(std::size_t which) {
        const Task answered = std::move(open[which]);
        open.erase(open.begin() + static_cast<std::ptrdiff_t>(which));
        answered();
    }
};

TEST(noMoreThanTheLimit) {
    Calls c;
    c.make(5, 2);
    CHECK_EQ(c.made.size(), 2u);
    c.answer(1);
    CHECK_EQ(c.made.size(), 3u);
    c.answer(0);
    c.answer(0);
    CHECK((c.made == std::vector<std::size_t>{0, 1, 2, 3, 4}));
    CHECK_EQ(c.ends, 0);
    c.answer(1);
    CHECK_EQ(c.ends, 0);
    c.answer(0);
    CHECK_EQ(c.ends, 1);
}

TEST(nothingToCall) {
    Calls c;
    c.make(0, 4);
    CHECK_EQ(c.ends, 1);
}

TEST(answersAtOnce) {
    // Enough to run out of stack if each answer started the next call inside it.
    std::size_t made = 0;
    int ends = 0;
    makeLimitedCalls(200'000, 4, [&](std::size_t i, Task answered) { CHECK_EQ(i, made); ++made; answered(); }, [&] { ++ends; });
    CHECK_EQ(made, 200'000u);
    CHECK_EQ(ends, 1);
}

TEST(answersOnManyThreads) {
    for (int round = 0; round < 50; ++round) {
        std::atomic<int> open{0}, most{0}, ends{0};
        std::vector<int> answers(40);
        std::mutex mutex;
        std::vector<std::thread> threads;
        std::atomic<int> sum{0};
        makeLimitedCalls(
            answers.size(), 4,
            [&](std::size_t i, Task answered) {
                const int now = ++open;
                for (int seen = most; seen < now && !most.compare_exchange_weak(seen, now);) {}
                const std::lock_guard lock(mutex);
                threads.emplace_back([&, i, answered = std::move(answered)] { answers[i] = 1; --open; answered(); });
            },
            [&] {
                for (const int one : answers) sum += one;
                ++ends;
            });
        while (ends == 0) std::this_thread::yield();
        // The last answer came, so no thread is added any more.
        for (std::thread &thread : threads) thread.join();
        CHECK_EQ(sum.load(), 40);
        CHECK_EQ(ends.load(), 1);
        CHECK(most <= 4);
    }
}
