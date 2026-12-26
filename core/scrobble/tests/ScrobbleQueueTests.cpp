//
//  ScrobbleQueueTests.cpp
//  foo_jl_scrobble_mac
//
//  Pending, in-flight and duplicate rules, and a long run recorded earlier
//

#include "scrobble/ScrobbleQueue.h"

#include "common/Numbers.h"
#include "common/tests/Check.h"
#include "Fixtures.h"

using namespace jl;
using namespace jl::scrobble;

namespace {

constexpr std::int64_t kNow = 1751000000;

WallTime at(std::int64_t seconds) { return WallTime(std::chrono::seconds(seconds)); }

Track track(const std::string& artist, const std::string& title, std::int64_t timestamp) {
    return makeTrack(artist, title, 180, at(timestamp));
}

std::string artists(const std::vector<Track>& tracks) {
    std::string out;
    for (const Track& t : tracks) out += t.artist;
    return out;
}

ScrobbleQueue abc() {
    ScrobbleQueue q;
    q.enqueue(track("A", "1", kNow));
    q.enqueue(track("B", "2", kNow + 1));
    q.enqueue(track("C", "3", kNow + 2));
    return q;
}

}  // namespace

TEST(fifo) {
    ScrobbleQueue q = abc();
    CHECK_EQ(q.pending().size(), 3);

    const std::vector<Track> batch = q.dequeue(2);
    CHECK_EQ(artists(batch), "AB");
    CHECK_EQ(artists(q.pending()), "C");
    CHECK_EQ(q.inFlightCount(), 2);

    CHECK_EQ(q.dequeue(0).size(), 0);
    CHECK_EQ(q.dequeue(5).size(), 1);
    CHECK_EQ(q.dequeue(5).size(), 0);
    CHECK_EQ(q.inFlightCount(), 3);
}

TEST(submit_and_requeue) {
    ScrobbleQueue q = abc();
    std::vector<Track> batch = q.dequeue(2);
    q.requeue(batch);
    CHECK_EQ(q.inFlightCount(), 0);
    CHECK_EQ(artists(q.pending()), "ABC");

    batch = q.dequeue(3);
    q.markSubmitted(batch, at(kNow + 10));
    CHECK_EQ(q.inFlightCount(), 0);
    CHECK_EQ(q.pending().size(), 0);
}

// A batch that comes back late doesn't end one that is still under way
TEST(two_batches) {
    ScrobbleQueue q = abc();
    const std::vector<Track> first = q.dequeue(1), second = q.dequeue(2);
    q.markSubmitted(first, at(kNow));
    CHECK_EQ(q.inFlightCount(), 2);
    q.requeue(second);
    CHECK_EQ(q.inFlightCount(), 0);
    CHECK_EQ(artists(q.pending()), "BC");
}

// A batch that was discarded or deleted meanwhile doesn't come back, and one that fails by itself lets the others go first
TEST(what_a_failed_batch_returns) {
    ScrobbleQueue q = abc();
    std::vector<Track> batch = q.dequeue(2);
    q.remove({batch[0].submissionId});
    CHECK_EQ(q.inFlightCount(), 1);
    q.requeue(batch);
    CHECK_EQ(artists(q.pending()), "BC");

    q.requeueLast(q.dequeue(1));
    CHECK_EQ(artists(q.pending()), "CB");

    batch = q.dequeue(1);
    q.discardAll();
    q.requeue(batch);
    q.requeueLast(batch);
    CHECK_EQ(q.pending().size() + q.inFlightCount(), 0);
}

TEST(what_is_saved) {
    ScrobbleQueue q = abc();
    const std::vector<Track> batch = q.dequeue(1);
    CHECK_EQ(artists(q.toPersist()), "ABC");            // the one being sent first
    q.markSubmitted(batch, at(kNow));
    CHECK_EQ(artists(q.toPersist()), "BC");
}

// Two tracks with one id, which a file could hold, leave one by one
TEST(shared_id) {
    ScrobbleQueue q;
    Track a = track("A", "1", kNow), b = track("B", "2", kNow);
    b.submissionId = a.submissionId;
    q.replacePending({a, b});
    const std::vector<Track> first = q.dequeue(1);
    q.dequeue(1);
    q.markSubmitted(first, at(kNow));
    CHECK_EQ(q.inFlightCount(), 1);
}

TEST(duplicates) {
    ScrobbleQueue q;
    q.enqueue(track("A", "Song", kNow));
    CHECK(q.isDuplicate(track("A", "Song", kNow + 59), at(kNow + 59)));
    CHECK(q.isDuplicate(track("A", "Song", kNow - 59), at(kNow)));
    CHECK(!q.isDuplicate(track("A", "Song", kNow + 60), at(kNow + 60)));
    CHECK(!q.isDuplicate(track("A", "Other", kNow), at(kNow)));
    CHECK(!q.isDuplicate(Track(), at(kNow)));

    const std::vector<Track> batch = q.dequeue(1);
    CHECK(!q.isDuplicate(track("A", "Song", kNow), at(kNow)));      // in flight
    q.markSubmitted(batch, at(kNow + 5));
    CHECK(q.isDuplicate(track("A", "Song", kNow + 30), at(kNow + 30)));
    CHECK(q.isDuplicate(track("A", "Song", kNow), at(kNow + 30 * 60)));
    // Forgotten after 30 minutes, for good
    CHECK(!q.isDuplicate(track("A", "Song", kNow), at(kNow + 30 * 60 + 1)));
    CHECK(!q.isDuplicate(track("A", "Song", kNow), at(kNow)));
}

TEST(timestamps_of_a_damaged_file) {
    ScrobbleQueue q;
    q.enqueue(track("A", "Song", 0));
    Track first = track("A", "Song", 0);
    first.timestamp = INT64_MIN;
    q.replacePending({first});
    first.timestamp = INT64_MAX;
    CHECK(!q.isDuplicate(first, at(kNow)));
}

TEST(remove_and_replace) {
    ScrobbleQueue q = abc();
    q.remove({q.pending()[0].submissionId, q.pending()[2].submissionId, "none"});
    CHECK_EQ(artists(q.pending()), "B");
    q.remove({});
    CHECK_EQ(q.pending().size(), 1);

    q.replacePending({track("X", "9", kNow)});
    CHECK_EQ(artists(q.pending()), "X");
}

// queue.txt: an operation and its arguments, "=", its result, the pending ids, the number in flight
TEST(recorded_run) {
    const auto lines = fixtureLines("queue.txt");
    CHECK_EQ(lines.size(), 557);
    ScrobbleQueue q;
    std::vector<std::vector<Track>> flying;
    const auto ids = [](const std::vector<Track>& tracks) {
        std::vector<std::string> all;
        for (const Track& t : tracks) all.push_back(t.submissionId);
        return all.empty() ? "-" : joined(all, ",");
    };
    const auto landed = [&](const std::string& wanted) {
        for (auto it = flying.begin(); it != flying.end(); ++it) {
            if (ids(*it) != wanted) continue;
            const std::vector<Track> batch = *it;
            flying.erase(it);
            return batch;
        }
        CHECK(false);
        return std::vector<Track>();
    };
    for (const auto& f : lines) {
        const std::string& op = f.at(0);
        std::string result = "-";
        const auto when = [&] { return fromUnixSeconds(num::parseDouble(f.at(1)).value()); };
        if (op == "add") {
            Track t = track(f.at(2), f.at(3), num::parseInt(f.at(4)).value());
            t.submissionId = f.at(5);
            result = q.isDuplicate(t, when()) ? "duplicate" : "queued";
            if (result == "queued") q.enqueue(t);
        } else if (op == "take") {
            const std::vector<Track> batch = q.dequeue(static_cast<std::size_t>(num::parseInt(f.at(1)).value()));
            if (!batch.empty()) flying.push_back(batch);
            result = ids(batch);
        } else if (op == "submitted") {
            q.markSubmitted(landed(f.at(2)), when());
        } else if (op == "requeue") {
            q.requeue(landed(f.at(1)));
        } else if (op == "remove") {
            std::set<std::string> gone;
            for (const std::string_view id : text::split(f.at(1), ",")) gone.emplace(id);
            q.remove(gone);
        } else {
            CHECK(false);
        }
        CHECK_EQ(result, f.at(f.size() - 3));
        CHECK_EQ(ids(q.pending()), f.at(f.size() - 2));
        CHECK_EQ(std::to_string(q.inFlightCount()), f.back());
    }
}
