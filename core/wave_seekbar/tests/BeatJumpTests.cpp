//
//  BeatJumpTests.cpp
//  foo_wave_seekbar_mac
//
//  Beat jumps and loops on a list of beats: beat numbers, jumps that keep the
//  place in the beat, the nearest beat, loops from the beat behind the
//  cursor, and the loop's step at each position check.
//

#include "TestSupport.h"
#include "wave_seekbar/BeatJump.h"

using namespace jl::wave_seekbar;

namespace {

// 120 BPM (0.5 s beats) from 0.2 s
std::vector<double> beats120(double duration) {
    std::vector<double> out;
    for (int i = 0; 0.2 + i * 0.5 < duration; ++i) out.push_back(0.2 + i * 0.5);
    return out;
}

void testBeatNumbers() {
    TEST_CASE("beat numbers");
    const auto beats = beats120(10.0);
    CHECK_NEAR(beatPosition(beats, 0.2), 0.0, 1e-12, "on beat 0");
    CHECK_NEAR(beatPosition(beats, 1.45), 2.5, 1e-9, "half way through beat 2");
    CHECK_NEAR(beatPosition(beats, 0.0), -0.4, 1e-9, "before the first beat, by its interval");
    CHECK_NEAR(beatPosition(beats, 9.95), 19.5, 1e-9, "after the last, likewise");
    CHECK_NEAR(timeAtBeat(beats, 2.5), 1.45, 1e-9, "and back");
    CHECK_NEAR(timeAtBeat(beats, 25.0), 12.7, 1e-9, "past the last beat by its interval");
    CHECK(std::isnan(beatPosition({}, 1.0)), "no beats, no number");
    CHECK(std::isnan(beatPosition({ 1.0 }, 1.0)), "one beat is no interval");
}

void testJumps() {
    TEST_CASE("jumps");
    const auto beats = beats120(60.0);
    CHECK_NEAR(jumpTarget(beats, 10.33, 16, 60.0), 18.33, 1e-9, "16 beats on, the same place in the beat");
    CHECK_NEAR(jumpTarget(beats, 10.33, -4, 60.0), 8.33, 1e-9, "4 back");
    CHECK_NEAR(jumpTarget(beats, 3.0, -32, 60.0), 0.0, 1e-12, "back past the start stops at 0");
    CHECK(std::isnan(jumpTarget(beats, 50.0, 32, 60.0)), "on past the end: no jump");
    CHECK(std::isnan(jumpTarget({}, 5.0, 4, 60.0)), "no grid: no jump");
}

void testNearest() {
    TEST_CASE("nearest beat");
    const auto beats = beats120(10.0);
    CHECK_NEAR(nearestBeat(beats, 1.3), 1.2, 1e-9, "the one behind");
    CHECK_NEAR(nearestBeat(beats, 1.5), 1.7, 1e-9, "the one ahead");
    CHECK_NEAR(nearestBeat(beats, 0.0), 0.2, 1e-12, "before the first: the first");
    CHECK_NEAR(nearestBeat(beats, 99.0), 9.7, 1e-9, "after the last: the last");
    CHECK(std::isnan(nearestBeat({}, 1.0)), "no beats");
}

void testLoops() {
    TEST_CASE("loops");
    const auto beats = beats120(60.0);
    const BeatLoop loop = makeLoop(beats, 10.43, 8, 60.0);
    CHECK(loop.active(), "a loop");
    CHECK_NEAR(loop.start, 10.2, 1e-9, "from the beat behind the cursor");
    CHECK_NEAR(loop.end, 14.2, 1e-9, "8 beats long");
    CHECK(loop.firstBeat == 20 && loop.beats == 8, "beat 20, 8 beats");
    CHECK_NEAR(makeLoop(beats, 10.68, 4, 60.0).start, 10.7, 1e-9, "a beat a hair ahead counts as behind");
    CHECK_NEAR(makeLoop(beats, 0.05, 4, 60.0).start, 0.2, 1e-12, "before the first beat: from the first");
    CHECK(!makeLoop(beats, 58.0, 8, 60.0).active(), "no loop that would run into the end");
    CHECK(!makeLoop({}, 5.0, 8, 60.0).active(), "no grid, no loop");
    CHECK(loop.contains(10.2) && loop.contains(14.1) && !loop.contains(14.2), "start in, end out");

    const BeatLoop shorter = resizedLoop(beats, loop, 2, 60.0);
    CHECK_NEAR(shorter.start, 10.2, 1e-9, "resized: the same start");
    CHECK_NEAR(shorter.end, 11.2, 1e-9, "2 beats");
    CHECK_NEAR(wrappedIntoLoop(shorter, 13.0), 11.0, 1e-9, "a position past the new end wraps into it");

    const BeatLoop moved = movedLoop(beats, loop, 16, 60.0);
    CHECK_NEAR(moved.start, 18.2, 1e-9, "moved 16 beats");
    CHECK(moved.beats == 8, "still 8 beats");
    CHECK(!movedLoop(beats, loop, -40, 60.0).active(), "moved before the start: gone");
    CHECK(!movedLoop(beats, loop, 200, 60.0).active(), "moved past the end: gone");
}

void testPhraseCatch() {
    TEST_CASE("phrase starts catch the loop");
    const auto beats = beats120(60.0);
    const std::vector<double> phrases = { 0.2, 8.2, 16.2, 24.2 };   // every 16 beats from beat 0
    // 9.5 s is beat 18.6: two beats after the phrase at beat 16
    CHECK_NEAR(makeLoop(beats, 9.5, 16, 60.0, phrases).start, 8.2, 1e-9, "16 beats, two late: from the phrase");
    CHECK_NEAR(makeLoop(beats, 9.5, 8, 60.0, phrases).start, 8.2, 1e-9, "8 beats, two late: from the phrase");
    CHECK_NEAR(makeLoop(beats, 9.5, 4, 60.0, phrases).start, 9.2, 1e-9, "4 beats, two late: the beat behind");
    CHECK_NEAR(makeLoop(beats, 10.1, 16, 60.0, phrases).start, 8.2, 1e-9, "16 beats, four late: still the phrase");
    CHECK_NEAR(makeLoop(beats, 10.7, 16, 60.0, phrases).start, 10.7, 1e-9, "five late: the beat behind");
    // 7.9 s is beat 15.4: the phrase is the next beat
    CHECK_NEAR(makeLoop(beats, 7.9, 4, 60.0, phrases).start, 8.2, 1e-9, "a beat early: from the phrase, ahead");
    CHECK_NEAR(makeLoop(beats, 7.3, 16, 60.0, phrases).start, 7.2, 1e-9, "two early: the beat behind");
    CHECK_NEAR(makeLoop(beats, 9.5, 16, 60.0).start, 9.2, 1e-9, "without phrase starts: the beat behind");
}

void testLoopSteps() {
    TEST_CASE("loop steps");
    const auto beats = beats120(60.0);
    const BeatLoop loop = makeLoop(beats, 10.43, 8, 60.0);   // 10.2 .. 14.2
    CHECK(loopStep(loop, 12.0, 0.035, true).kind == LoopStep::None, "inside: nothing");
    const LoopStep soon = loopStep(loop, 14.18, 0.035, true);
    CHECK(soon.kind == LoopStep::Schedule, "the end within the next check: schedule");
    CHECK_NEAR(soon.value, 0.02, 1e-9, "for when it comes");
    const LoopStep late = loopStep(loop, 14.21, 0.035, true);
    CHECK(late.kind == LoopStep::Seek, "past the end: seek");
    CHECK_NEAR(late.value, 10.21, 1e-9, "as far into the loop as it overran");
    CHECK(loopStep(loop, 20.0, 0.035, true).kind == LoopStep::None, "moved well past it: plays on, the loop waits");
    CHECK(loopStep(loop, 5.0, 0.035, true).kind == LoopStep::None, "moved before it: plays into it");
    CHECK(loopStep(loop, 14.21, 0.035, false).kind == LoopStep::None, "past the end but not from inside: plays on");
    CHECK(loopStep(BeatLoop{}, 12.0, 0.035, true).kind == LoopStep::None, "no loop: nothing");
}

void testInPhaseLanding() {
    TEST_CASE("in-phase landing");
    // 120 BPM from 0.2 s: beats at 0.2, 0.7, 1.2, ...
    CHECK_NEAR(inPhaseLanding(1.3, 0.5, 0.2, 5.2, 0.5, 0.2), 5.3, 1e-9, "a fifth into its beat: a fifth past the target beat");
    CHECK_NEAR(inPhaseLanding(1.6, 0.5, 0.2, 5.2, 0.5, 0.2), 5.1, 1e-9, "four fifths in: before the target beat, within half a beat");
    CHECK_NEAR(inPhaseLanding(1.2, 0.5, 0.2, 5.2, 0.5, 0.2), 5.2, 1e-9, "on a beat: on the target beat");
    CHECK_NEAR(inPhaseLanding(1.3, 0.5, 0.2, 5.25, 0.5, 0.2), 5.3, 1e-9, "a target off the beat: the place nearest it");
    // Another grid at the target (100 BPM from 30.0 s)
    CHECK_NEAR(inPhaseLanding(1.3, 0.5, 0.2, 36.0, 0.6, 30.0), 36.12, 1e-9, "on the target's grid, at the same place in its beat");
    CHECK(std::isnan(inPhaseLanding(1.3, 0.0, 0.2, 5.2, 0.5, 0.2)), "no grid");
    // A seek resumes a gap later: what plays then decides the place in the beat
    const double gap = 0.12;
    CHECK_NEAR(inPhaseLanding(1.3 + gap, 0.5, 0.2, 5.2, 0.5, 0.2) - 5.2, 0.1 + gap, 1e-9, "the place in the beat a gap on");
}

}  // namespace

int main() {
    testBeatNumbers();
    testJumps();
    testNearest();
    testInPhaseLanding();
    testLoops();
    testPhraseCatch();
    testLoopSteps();
    return testsupport::summarize("BeatJumpTests");
}
