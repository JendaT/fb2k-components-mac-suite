//
//  QueueStoreTests.cpp
//  foo_jl_scrobble_mac
//

#include "FakeWorld.h"

using namespace fake;

namespace {
struct Fixture {
    World w;
    QueueStore queue{w.clock, w.executor, w.file};
    int changes = 0;
    ObserverList<>::Token token = queue.changed.add([this] { ++changes; });
    Track play(const char* title, std::int64_t secondsAgo) { return track({"Vela Norn", title, 200, secondsAgo}, w.clock->wall()); }
    std::string saved() const {
        std::string all;
        if (w.file->held) for (const Track& t : *w.file->held) all += t.title + " ";
        return all;
    }
};
}

TEST(changes_are_told_later_on_the_main_thread) {
    Fixture f;
    f.queue.enqueue(f.play("One", 900));
    f.queue.enqueue(Track());                       // not valid
    CHECK_EQ(f.queue.pendingCount(), 1);
    CHECK_EQ(f.changes, 0);
    f.w.executor->runMain();
    CHECK_EQ(f.changes, 1);
    // Nothing to do, nothing to tell
    f.queue.markSubmitted({});
    f.queue.requeue({});
    f.queue.remove({});
    f.w.executor->runAll();
    CHECK_EQ(f.changes, 1);
}

// Later changes don't put it off: while a long queue drains, they come every second
TEST(saved_two_seconds_after_the_first_change) {
    Fixture f;
    f.queue.enqueue(f.play("One", 900));
    f.w.advance(1.5);
    f.queue.enqueue(f.play("Two", 600));
    f.queue.enqueue(f.play("Three", 300));
    f.w.advance(0.4);
    CHECK_EQ(f.w.file->saves, 0);
    f.w.advance(0.1);
    CHECK_EQ(f.w.file->saves, 1);
    CHECK_EQ(f.saved(), "One Two Three ");
    f.w.advance(60);
    CHECK_EQ(f.w.file->saves, 1);
    f.queue.remove({f.queue.pending().back().submissionId});
    f.w.advance(2);
    CHECK_EQ(f.w.file->saves, 2);
    CHECK_EQ(f.saved(), "One Two ");
}

// Taking a batch saves nothing by itself, but whatever is saved has it
TEST(the_batch_being_sent_is_saved) {
    Fixture f;
    f.queue.enqueue(f.play("One", 900));
    f.queue.enqueue(f.play("Two", 600));
    const std::vector<Track> batch = f.queue.dequeue(1);
    f.queue.saveNow();
    CHECK_EQ(f.saved(), "One Two ");
    f.queue.markSubmitted(batch);
    f.queue.saveNow();
    CHECK_EQ(f.saved(), "Two ");
    f.queue.dequeue(1);
    f.queue.discardAll();
    f.w.advance(2);
    CHECK(!f.w.file->held);
}

// The timer was one of the default run loop mode
TEST(not_saved_while_a_menu_is_open) {
    Fixture f;
    f.queue.enqueue(f.play("One", 900));
    f.queue.requeue(f.queue.dequeue(1));
    f.w.executor->setTracking(true);
    f.w.advance(5);
    CHECK_EQ(f.w.file->saves, 0);
    f.w.executor->setTracking(false);
    f.w.advance(0);
    CHECK_EQ(f.w.file->saves, 1);
}

TEST(save_now_comes_after_the_writes_that_wait) {
    Fixture f;
    f.queue.enqueue(f.play("One", 900));
    f.queue.requeue(f.queue.dequeue(1));
    f.w.executor->runMain();
    f.w.executor->advance(Millis(2000));            // the write is posted, but its lane had no turn
    CHECK_EQ(f.w.file->saves, 0);
    f.queue.enqueue(f.play("Two", 600));
    f.queue.saveNow();
    CHECK_EQ(f.w.file->saves, 2);
    CHECK_EQ(f.saved(), "One Two ");
    f.w.executor->runAll();
    CHECK_EQ(f.w.file->saves, 2);
}

TEST(loaded_plays_replace_the_waiting_ones) {
    Fixture f;
    f.queue.enqueue(f.play("Own", 900));
    f.queue.load();                                 // no file
    CHECK_EQ(f.queue.pendingCount(), 1);
    f.w.file->held = {f.play("One", 900), Track()};
    f.queue.load();
    CHECK_EQ(f.queue.pendingCount(), 2);            // not looked at, as in the releases
    CHECK_EQ(f.queue.pending().front().title, "One");
}

TEST(gone_before_what_it_posted) {
    World w;
    {
        QueueStore queue(w.clock, w.executor, w.file);
        queue.enqueue(track({"Vela Norn", "One", 200, 900}, w.clock->wall()));
        queue.requeue(queue.dequeue(1));
    }
    w.advance(5);
    CHECK_EQ(w.file->saves, 0);
}
