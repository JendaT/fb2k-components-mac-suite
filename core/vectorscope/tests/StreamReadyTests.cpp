#include "common/tests/Check.h"
#include "vectorscope/StreamReady.h"

using namespace jl;
using namespace jl::vectorscope;

namespace {
constexpr MonoTime at(int ms) { return Millis(ms); }
using Took = std::optional<Millis>;
}

TEST(nothingBeforeAStream) {
    StreamReady ready;
    CHECK(!ready.waiting());
    CHECK(ready.attempt(true, true, at(0), at(1)) == Took());
}

TEST(timedFromTheFirstAttemptToTheEndOfTheOneWithSound) {
    StreamReady ready;
    ready.newStream();
    CHECK(ready.waiting());
    CHECK(ready.attempt(true, false, at(100), at(101)) == Took());
    CHECK(ready.attempt(true, false, at(116), at(117)) == Took());
    CHECK(ready.attempt(true, true, at(3100), at(3102)) == Took(3002));
    CHECK(!ready.waiting());
    CHECK(ready.attempt(true, true, at(3116), at(3117)) == Took());
}

TEST(soundAtOnce) {
    StreamReady ready;
    ready.newStream();
    CHECK(ready.attempt(true, true, MonoTime(5'000'000), MonoTime(6'999'999)) == Took(1));   // cut, not rounded
}

TEST(stoppedPlaybackStartsOver) {
    StreamReady ready;
    ready.newStream();
    CHECK(ready.attempt(true, false, at(0), at(1)) == Took());
    CHECK(ready.attempt(false, false, at(500), at(501)) == Took());
    CHECK(ready.attempt(true, false, at(1000), at(1001)) == Took());
    CHECK(ready.attempt(true, true, at(1200), at(1200)) == Took(200));
}

TEST(everyStreamIsTimedAnew) {
    StreamReady ready;
    ready.newStream();
    CHECK(ready.attempt(true, false, at(0), at(1)) == Took());
    ready.newStream();
    CHECK(ready.attempt(true, true, at(700), at(710)) == Took(10));
    ready.newStream();
    CHECK(ready.attempt(true, true, at(900), at(905)) == Took(5));
}
