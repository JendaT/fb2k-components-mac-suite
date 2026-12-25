//
//  SubmitterTests.cpp
//  foo_jl_scrobble_mac
//
//  One service's queue: what happens to every play when the server accepts,
//  fails, rejects, or answers too late
//

#include "FakeWorld.h"

using namespace fake;
using Outcome = SubmitResult::Outcome;

namespace {

/// Holds every request until the test answers it
struct HeldBackend final : Backend {
    std::size_t batch = 50;
    double oldest = 0;
    std::vector<std::string> sent;
    std::vector<SubmitDone> waiting;
    std::size_t lastCount = 0;
    SubmitDone nowPlaying;

    std::size_t maxBatch() const override { return batch; }
    double maxTrackAge() const override { return oldest; }
    void submit(const std::vector<Track>& tracks, SubmitDone done) override {
        std::string titles;
        for (const Track& t : tracks) titles += (titles.empty() ? "" : " ") + t.title;
        sent.push_back(titles);
        lastCount = tracks.size();
        waiting.push_back(std::move(done));
    }
    void sendNowPlaying(const Track&, SubmitDone done) override { nowPlaying = std::move(done); }

    void answer(const SubmitResult& result) {
        const SubmitDone done = waiting.at(0);
        waiting.erase(waiting.begin());
        done(result);
    }
    void answer(Outcome outcome, std::optional<ApiError> error = {}) { answer(SubmitResult::failed(outcome, std::move(error))); }
    void accept() { answer(SubmitResult::acceptedCount(static_cast<std::int64_t>(lastCount), 0)); }
};

struct Rig {
    World w;
    HeldBackend backend;
    std::size_t dropped = 0, signIns = 0;
    QueueStore queue{w.clock, w.executor, w.file};
    Submitter submitter{backend, queue, TokenBucket(5, 100, w.clock->wall()), w.clock, w.executor,
                        {[] {}, [](std::int64_t, std::int64_t) {}, [this] { ++signIns; }, [this](std::size_t count, const auto&) { dropped += count; }}};

    Track play(const std::string& title, std::int64_t secondsAgo) { return track({"Artist", title, 180, secondsAgo}, w.clock->wall()); }
    void submit(const std::string& title, std::int64_t secondsAgo) { submitter.submit(play(title, secondsAgo)); }
    std::size_t saved() const { return w.file->held ? w.file->held->size() : 0; }
    std::string last() const { return backend.sent.empty() ? "" : backend.sent.back(); }
    /// How long it sleeps, to the second
    int sleeps() {
        const std::size_t before = backend.sent.size();
        int seconds = 0;
        while (backend.sent.size() == before && seconds < 4000) {
            w.advance(1);
            ++seconds;
        }
        return seconds;
    }
};

/// Three plays queued while signed out, then connected: one batch of three
struct Batch : Rig {
    Batch() {
        submitter.setConnection(Connection::NeedsSignIn);
        submit("1", 900);
        submit("2", 600);
        submit("3", 300);
        submitter.setConnection(Connection::Active);
    }
};

} // namespace

TEST(connection) {
    Rig r;
    r.submit("1", 300);
    CHECK_EQ(r.queue.pendingCount(), 0);                // not connected
    r.submitter.setConnection(Connection::NeedsSignIn);
    r.submit("1", 300);
    r.submit("1", 300);                                 // the same play
    CHECK_EQ(r.queue.pendingCount(), 1);
    CHECK_EQ(r.backend.sent.size(), 0);
    r.submitter.setConnection(Connection::Active);
    CHECK_EQ(r.backend.sent.size(), 1);
    CHECK_EQ(r.queue.inFlightCount(), 1);
    r.backend.accept();
    CHECK_EQ(r.queue.pendingCount() + r.queue.inFlightCount(), 0);
    CHECK_EQ(r.submitter.sessionCount(), 1);
    r.submit("1", 300);
    CHECK_EQ(r.backend.sent.size(), 1);                 // accepted already
}

TEST(retry) {
    Batch r;
    r.backend.answer(Outcome::Retry);
    CHECK_EQ(r.queue.pendingCount(), 3);
    CHECK_EQ(r.queue.inFlightCount(), 0);
    CHECK(r.submitter.state() == SubmitterState::Sleeping);
    r.submit("4", 100);
    CHECK_EQ(r.backend.sent.size(), 1);                 // waits for the retry too
    CHECK_EQ(r.sleeps(), 5);
    CHECK_EQ(r.last(), "1 2 3 4");
    SubmitResult slow = SubmitResult::failed(Outcome::Retry, {});
    slow.retryAfter = 77;
    r.backend.answer(slow);
    CHECK_EQ(r.sleeps(), 77);                           // the server's delay, when longer
    r.backend.accept();
    CHECK_EQ(r.queue.pendingCount(), 0);
    CHECK_EQ(r.dropped, 0);
}

TEST(rejected_batch) {
    Batch r;
    r.backend.answer(Outcome::Drop);
    CHECK_EQ(r.dropped, 0);
    CHECK_EQ(r.last(), "1");                            // one by one now
    r.backend.answer(Outcome::Drop);
    r.backend.accept();
    r.backend.accept();
    CHECK_EQ(r.dropped, 1);                             // only the rejected one
    CHECK_EQ(r.queue.pendingCount(), 0);
    CHECK_EQ(r.submitter.sessionCount(), 2);
}

TEST(saved_while_the_queue_keeps_changing) {
    Rig r;
    r.submitter.setConnection(Connection::NeedsSignIn);
    for (int i = 0; i < 5; i++) {
        r.submit(std::to_string(i), 900 - i);
        r.w.advance(0.5);
    }
    CHECK(r.saved() >= 4);
}

TEST(split) {
    Batch r;
    r.backend.answer(Outcome::Split);
    CHECK_EQ(r.last(), "1");
    r.backend.accept();
    r.backend.answer(Outcome::Drop);
    r.backend.answer(Outcome::Retry);
    r.sleeps();
    CHECK_EQ(r.last(), "3");                            // still alone after a retry
    r.backend.accept();
    CHECK_EQ(r.dropped, 1);
    CHECK_EQ(r.queue.pendingCount() + r.queue.inFlightCount(), 0);
    CHECK_EQ(r.submitter.sessionCount(), 2);
    CHECK_EQ(r.backend.sent.size(), 5);
}

// It can't be split: waits instead of looping
TEST(split_of_a_single_play) {
    Rig r;
    r.submitter.setConnection(Connection::Active);
    r.submit("1", 300);
    r.backend.answer(Outcome::Split);
    CHECK(r.submitter.state() == SubmitterState::Sleeping);
    CHECK_EQ(r.queue.pendingCount(), 1);
}

TEST(credentials) {
    Batch r;
    r.backend.answer(Outcome::NeedsSignIn);
    CHECK(r.submitter.connection() == Connection::NeedsSignIn);
    CHECK_EQ(r.signIns, 1);
    CHECK_EQ(r.queue.pendingCount(), 3);
    r.submit("4", 100);
    CHECK_EQ(r.queue.pendingCount(), 4);
    r.submitter.setConnection(Connection::Active);
    CHECK_EQ(r.last(), "1 2 3 4");
    r.submitter.sendNowPlaying(r.play("5", 0));
    r.backend.nowPlaying(SubmitResult::failed(Outcome::NeedsSignIn, {}));
    CHECK(r.submitter.connection() == Connection::NeedsSignIn);
}

TEST(pause) {
    Batch r;
    r.backend.answer(Outcome::Pause);
    CHECK(r.submitter.state() == SubmitterState::Paused);
    CHECK_EQ(r.queue.pendingCount(), 3);
    r.submitter.sendNowPlaying(r.play("5", 0));
    CHECK(!r.backend.nowPlaying);
    CHECK_EQ(r.sleeps(), 1800);
    CHECK_EQ(r.backend.sent.size(), 2);
}

TEST(failed_after_disconnecting) {
    Batch r;
    r.submitter.setConnection(Connection::None);
    r.backend.answer(Outcome::Retry);
    CHECK_EQ(r.queue.pendingCount(), 3);
    r.w.advance(400);
    CHECK_EQ(r.backend.sent.size(), 1);
}

TEST(discarded_plays_do_not_come_back) {
    Batch r;
    r.submitter.setConnection(Connection::None);
    r.submitter.discardQueue();
    r.backend.answer(Outcome::Retry);
    CHECK_EQ(r.queue.pendingCount(), 0);
}

TEST(reconnected_while_a_batch_is_on_its_way) {
    Batch r;
    r.submitter.setConnection(Connection::None);
    r.submitter.setConnection(Connection::Active);
    CHECK_EQ(r.backend.sent.size(), 1);                 // not sent twice
    r.submit("4", 100);
    r.backend.answer(Outcome::Retry);                   // the old one
    CHECK(r.submitter.state() == SubmitterState::Processing);
    r.backend.accept();
    CHECK_EQ(r.last(), "1 2 3");                        // again, on the new connection
}

TEST(a_wait_of_the_old_connection) {
    Batch r;
    r.backend.answer(Outcome::Retry);
    r.submitter.setConnection(Connection::None);
    r.submitter.setConnection(Connection::Active);
    CHECK_EQ(r.backend.sent.size(), 2);
    r.w.advance(400);
    CHECK_EQ(r.backend.sent.size(), 2);
}

TEST(quitting) {
    Batch r;
    r.submit("4", 100);
    r.submitter.stop();
    CHECK_EQ(r.saved(), 4);                             // the batch being sent too
    r.backend.accept();
    CHECK_EQ(r.saved(), 1);                             // a reply that still arrives
    CHECK_EQ(r.backend.sent.size(), 1);

    Rig last;
    last.submitter.setConnection(Connection::Active);
    last.submitter.keepForNextStart(last.play("1", 300));
    CHECK_EQ(last.saved(), 1);
    CHECK_EQ(last.backend.sent.size(), 0);
}

// Only the time in the queue counts
TEST(too_old) {
    Rig r;
    r.backend.oldest = 600;
    r.backend.batch = 1;
    r.submitter.setConnection(Connection::NeedsSignIn);
    r.submit("old", 300);
    r.w.advance(700);
    r.submit("paused for long", 5000);
    r.submitter.setConnection(Connection::Active);
    CHECK_EQ(r.backend.sent.size(), 1);
    CHECK_EQ(r.last(), "paused for long");
    CHECK_EQ(r.dropped, 1);
}

TEST(a_play_the_server_chokes_on) {
    const ApiError answered = serverError(500, "");
    Rig r;
    r.submitter.setConnection(Connection::NeedsSignIn);
    r.submit("bad", 900);
    r.submit("2", 780);
    r.submit("3", 720);
    r.submitter.setConnection(Connection::Active);
    for (int i = 0; i < 5; i++) {
        CHECK_EQ(r.last(), "bad 2 3");
        r.backend.answer(Outcome::Retry, answered);
        r.sleeps();
    }
    CHECK_EQ(r.last(), "bad");                          // then one by one
    r.backend.answer(Outcome::Retry, answered);
    r.sleeps();
    CHECK_EQ(r.last(), "2");                            // the failing one goes last
    r.backend.accept();
    r.backend.accept();
    CHECK_EQ(r.last(), "bad");
    CHECK_EQ(r.queue.pendingCount(), 0);
}

// No reply is not the track's fault
TEST(offline_keeps_the_order) {
    Rig r;
    r.backend.batch = 1;
    r.submitter.setConnection(Connection::Active);
    r.submit("1", 900);
    r.submit("2", 600);
    r.backend.answer(Outcome::Retry, ApiError{ApiError::Source::Network, -1009, ""});
    r.sleeps();
    CHECK_EQ(r.last(), "1");
}
