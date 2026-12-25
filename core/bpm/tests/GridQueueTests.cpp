//
//  GridQueueTests.cpp
//  core/bpm
//

#include "bpm/GridQueue.h"
#include "common/tests/Check.h"

#include <atomic>
#include <thread>
#include <vector>

using namespace jl::bpm;

namespace {

using Queue = GridQueue<int>;

std::vector<int> rest(Queue &queue) {
    std::vector<int> out;
    while (const auto item = queue.next()) {
        out.push_back(*item);
        queue.finished();
    }
    return out;
}

TEST(keys) {
    CHECK_EQ(gridKey("file:///Music/a.flac", 0), "file:///Music/a.flac|0");
    CHECK_EQ(gridKey("", 12), "|12");
}

TEST(inTheOrderAskedFor) {
    Queue queue;
    CHECK(queue.request("a", 1, false));
    CHECK(queue.request("b", 2, false));
    CHECK(queue.request("c", 3, true));
    CHECK(queue.request("d", 4, true));
    CHECK(rest(queue) == (std::vector{ 4, 3, 1, 2 }));
    CHECK(!queue.next());
}

TEST(duplicatesCollapse) {
    Queue queue;
    queue.request("a", 1, false);
    queue.request("b", 2, false);
    queue.request("c", 3, false);
    CHECK(!queue.request("b", 20, false));      // stays where it is, as it is
    CHECK(!queue.request("a", 10, true));       // the first already
    CHECK(!queue.request("c", 30, true));       // moves up, with what came now
    CHECK(rest(queue) == (std::vector{ 30, 1, 2 }));
}

TEST(status) {
    Queue queue;
    CHECK(!queue.status("a"));
    queue.request("a", 1, false);
    queue.request("b", 2, false);
    CHECK(queue.status("a") == GridStatus::Queued);
    CHECK(queue.next() == 1);
    CHECK(queue.status("a") == GridStatus::Analysing);
    CHECK(queue.status("b") == GridStatus::Queued);
    CHECK(!queue.request("a", 1, true));        // in work
    queue.failed("a");
    CHECK(queue.status("a") == GridStatus::Analysing);
    queue.finished();
    CHECK(queue.status("a") == GridStatus::Unavailable);
    CHECK(!queue.request("a", 1, true));        // not again in this session
    CHECK(queue.next() == 2);
    queue.finished();
    CHECK(!queue.status("b"));                  // what is stored decides
    CHECK(queue.request("b", 2, false));        // and it can be asked for again
}

TEST(stop) {
    Queue queue;
    queue.request("a", 1, false);
    queue.request("b", 2, false);
    CHECK(queue.next() == 1);
    queue.stop();
    CHECK(!queue.next());
    CHECK(!queue.status("b"));
    CHECK(queue.status("a") == GridStatus::Analysing);
    CHECK(!queue.request("c", 3, true));
}

TEST(manyThreads) {
    Queue queue;
    std::atomic<bool> asked{ false };
    int added = 0, analysed = 0;
    std::thread worker([&] {
        for (;;) {
            const bool last = asked.load();
            if (const auto item = queue.next()) {
                if (*item % 7 == 0) queue.failed(gridKey("t", static_cast<std::uint32_t>(*item)));
                queue.finished();
                analysed++;
            } else if (last) {
                return;
            }
        }
    });
    for (int round = 0; round < 40; round++) {
        for (int i = 0; i < 100; i++) {
            const std::string key = gridKey("t", static_cast<std::uint32_t>(i));
            if (queue.request(key, i, i % 3 == 0)) added++;
            queue.status(key);
        }
    }
    asked = true;
    worker.join();
    CHECK_EQ(added, analysed);
    CHECK(added >= 100);
    CHECK(queue.status("t|7") == GridStatus::Unavailable);
}

} // namespace
