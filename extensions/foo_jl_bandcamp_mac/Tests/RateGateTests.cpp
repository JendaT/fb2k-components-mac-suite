#include "TestHarness.h"
#include "../src/Core/RateGate.h"

using namespace bcgate;

int main() {
    g_context = "retry-after";
    CHECK(parseRetryAfter("3") == 3 && parseRetryAfter(" 12 ") == 12 && parseRetryAfter("0") == 0, "seconds");
    CHECK(parseRetryAfter("") == 0 && parseRetryAfter("soon") == 0 && parseRetryAfter("-5") == 0 &&
          parseRetryAfter("Wed, 21 Oct 2026 07:28:00 GMT") == 0 && parseRetryAfter("1234567") == 0, "anything else is 0");

    g_context = "wait after a 429";
    {
        Gate g;
        CHECK(g.remaining(0) == 0, "open at first");
        g.rateLimited(100, 3, 99);
        CHECK(g.remaining(100) == 3 && g.remaining(102) == 1 && g.remaining(103) == 0, "Retry-After 3: closed for 3 s");
    }
    {
        Gate g;
        g.rateLimited(0, 0, -1);
        CHECK(g.remaining(0) == kMinWait, "no Retry-After: the minimum");
        Gate h;
        h.rateLimited(0, 10, -1);
        CHECK(h.remaining(0) == 10, "Retry-After above the minimum");
    }
    g_context = "doubling";
    {
        Gate g;
        double now = 0, expect[] = {3, 6, 12, 24, 48, 60, 60};
        for (double e : expect) {
            g.rateLimited(now, 3, now);          // sent after the last closing
            CHECK(g.remaining(now) == e, "wait doubles up to 60");
            now += e;
        }
        g.succeeded();
        CHECK(g.remaining(now) == 0 && g.streak() == 0, "a success resets");
        g.rateLimited(now, 3, now);
        CHECK(g.remaining(now) == 3, "starts at the minimum again");
    }
    {
        Gate g;
        g.rateLimited(10, 3, 9);     // closes until 13
        g.rateLimited(10.5, 3, 9.5); // sent before the closing was known to them? 9.5 < closedAt 10: same refusal
        CHECK(g.streak() == 1, "an answer to a request sent before the closing does not double");
        CHECK(g.remaining(10.5) > 0, "still closed");
        g.rateLimited(14, 3, 13.5);  // sent after: a new refusal
        CHECK(g.streak() == 2 && g.remaining(14) == 6, "a new refusal doubles");
    }
    {
        Gate g;
        g.rateLimited(0, 120, -1);
        CHECK(g.remaining(0) == 120, "a long Retry-After is obeyed");
    }

    g_context = "who may go";
    {
        Gate g;
        CHECK(g.verdict(Priority::Playback, 0, 0) == Verdict::Go && g.verdict(Priority::Background, 0, 0) == Verdict::Go &&
              g.verdict(Priority::Drop, 0, 0) == Verdict::Go, "open: everyone goes");
        g.rateLimited(0, 3, -1);
        CHECK(g.verdict(Priority::Playback, 1, 1) == Verdict::Wait, "playback waits for the gate");
        CHECK(g.verdict(Priority::Playback, 1, 19.9) == Verdict::Wait && g.verdict(Priority::Playback, 1, 20) == Verdict::Refuse,
              "playback gives up after 20 s in total");
        CHECK(g.verdict(Priority::Background, 1, 500) == Verdict::Wait, "background waits as long as it takes");
        CHECK(g.verdict(Priority::Drop, 1, 0) == Verdict::Refuse, "a preload is dropped, not queued");
        CHECK(g.verdict(Priority::Playback, 3, 3) == Verdict::Go && g.verdict(Priority::Background, 3, 3) == Verdict::Go, "open again");
    }
    {
        Gate g;
        g.playbackBegan();
        CHECK(g.verdict(Priority::Playback, 0, 0) == Verdict::Go, "playback itself goes");
        CHECK(g.verdict(Priority::Background, 0, 0) == Verdict::Wait, "background waits while a song is being opened");
        CHECK(g.verdict(Priority::Drop, 0, 0) == Verdict::Wait, "preloads wait for the song being opened");
        g.playbackBegan();
        g.playbackEnded();
        CHECK(g.verdict(Priority::Background, 0, 0) == Verdict::Wait, "two pending, one done: still waits");
        g.playbackEnded();
        g.playbackEnded();
        CHECK(g.verdict(Priority::Background, 0, 0) == Verdict::Go && g.playbackPending() == 0, "none pending: goes");
    }
    TEST_MAIN_END();
}
