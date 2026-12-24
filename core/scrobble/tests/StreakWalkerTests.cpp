//
//  StreakWalkerTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for the StreakWalker streak-discovery state machine.
//

#include "scrobble/StreakWalker.h"

#include "common/tests/Check.h"

using jl::scrobble::StreakWalker;
using Action = jl::scrobble::StreakWalker::Action;

// Scrobbled today, 5-day streak, then a gap
TEST(streak_with_today) {
    StreakWalker w;
    CHECK_EQ(w.begin(true), Action::CheckDay);  // begin asks for a check
    CHECK_EQ(w.currentStreak(), 1);  // today counts as day one
    CHECK_EQ(w.daysChecked(), 1);  // today already examined
    CHECK_EQ(w.daysBack(), 1);  // first check is yesterday

    // Days 1-4 back all have scrobbles
    for (int day = 1; day <= 4; day++) {
        CHECK_EQ(w.daysBack(), day);  // walks one day at a time
        CHECK_EQ(w.onDayResult(true), Action::CheckDay);  // confirmed day continues walk
    }
    CHECK_EQ(w.currentStreak(), 5);  // today + 4 confirmed days

    CHECK_EQ(w.daysBack(), 5);  // next check is day 5 back
    CHECK_EQ(w.onDayResult(false), Action::GapFound);  // gap ends the walk
    CHECK_EQ(w.currentStreak(), 5);  // gap day does not count
    CHECK_EQ(w.daysChecked(), 6);  // all six examined days counted
}

// Not scrobbled today: yesterday counted exactly once
// (regression: the pre-extraction traversal checked yesterday twice
//  in this path, inflating the streak by one)
TEST(no_scrobble_today) {
    StreakWalker w;
    w.begin(false);
    CHECK_EQ(w.currentStreak(), 0);  // no streak credit for today
    CHECK_EQ(w.daysBack(), 1);  // first check is yesterday

    CHECK_EQ(w.onDayResult(true), Action::CheckDay);  // yesterday confirmed
    CHECK_EQ(w.currentStreak(), 1);  // streak is exactly one
    CHECK_EQ(w.daysBack(), 2);  // next check is TWO days back, not yesterday again

    CHECK_EQ(w.onDayResult(false), Action::GapFound);  // gap two days back
    CHECK_EQ(w.currentStreak(), 1);  // single-day streak preserved
}

// Immediate gap: no streak at all
TEST(no_streak) {
    StreakWalker w;
    w.begin(false);
    CHECK_EQ(w.onDayResult(false), Action::GapFound);  // yesterday empty ends immediately
    CHECK_EQ(w.currentStreak(), 0);  // zero streak

    w.begin(true);
    CHECK_EQ(w.onDayResult(false), Action::GapFound);  // today-only streak
    CHECK_EQ(w.currentStreak(), 1);  // today alone is a 1-day streak
}

// Errors: retry twice with 2s/4s backoff, third failure exhausts
TEST(retries) {
    StreakWalker w;
    w.begin(true);

    CHECK_EQ(w.onDayError(), Action::Retry);  // first error retries
    CHECK_EQ(w.retryDelay(), 2.0);  // first backoff 2s
    CHECK_EQ(w.daysBack(), 1);  // same day retried

    CHECK_EQ(w.onDayError(), Action::Retry);  // second error retries
    CHECK_EQ(w.retryDelay(), 4.0);  // second backoff 4s

    CHECK_EQ(w.onDayError(), Action::Exhausted);  // third error gives up
    CHECK_EQ(w.currentStreak(), 1);  // partial result preserved
}

// Error followed by success resets the retry counter
TEST(retry_reset) {
    StreakWalker w;
    w.begin(true);

    w.onDayError();
    w.onDayError();
    CHECK_EQ(w.onDayResult(true), Action::CheckDay);  // success after retries continues
    CHECK_EQ(w.currentStreak(), 2);  // confirmed day counted

    // Fresh error budget for the next day
    CHECK_EQ(w.onDayError(), Action::Retry);  // counter was reset
    CHECK_EQ(w.retryDelay(), 2.0);  // backoff starts over at 2s
}

// begin() fully resets a reused walker
TEST(reuse) {
    StreakWalker w;
    w.begin(true);
    for (int i = 0; i < 10; i++) w.onDayResult(true);
    w.onDayError();

    w.begin(false);
    CHECK_EQ(w.currentStreak(), 0);  // streak reset
    CHECK_EQ(w.daysChecked(), 0);  // days reset
    CHECK_EQ(w.daysBack(), 1);  // walk restarts at yesterday
    CHECK_EQ(w.onDayError(), Action::Retry);  // retry budget reset
    CHECK_EQ(w.retryDelay(), 2.0);  // backoff reset
}
