//
//  LoopDeckTests.cpp
//  foo_wave_seekbar_mac
//
//  What passes between the seekbars and the "Beat loop" DSP: an arm for the
//  next seek, requests, measurements, what lapses when a seekbar stops saying
//  so, and what the mixer does to foobar2000's output buffer.
//

#include "TestHarness.h"
#include "wave_seekbar/LoopDeck.h"

using namespace jl;
using namespace jl::wave_seekbar;

namespace {

MonoTime at(double seconds) {
    return std::chrono::duration_cast<MonoTime>(std::chrono::duration<double>(1000.0 + seconds));
}

LoopAction jump(double to) {
    LoopAction a;
    a.kind = LoopAction::Jump;
    a.to = to;
    return a;
}

void testArm() {
    g_context = "arm";
    LoopDeck deck;
    CHECK(!deck.takeArm(at(0)), "no arm, a seek of someone else's");

    const LoopAction then = jump(30);
    CHECK_EQ(deck.armSeek(10, &then, 12, at(0)), 1u, "the first id");
    const auto arm = deck.takeArm(at(kArmTimeout));
    CHECK(arm.has_value(), "taken at the limit");
    CHECK_EQ(arm->id, 1u, "its id");
    CHECK(arm->target == 10 && arm->playFrom == 12, "where to");
    CHECK(arm->then && arm->then->id == 2 && arm->then->to == 30, "what follows has an id of its own");
    CHECK(!deck.takeArm(at(kArmTimeout)), "taken once");

    deck.armSeek(10, nullptr, NAN, at(5));
    CHECK(!deck.takeArm(at(5.001 + kArmTimeout)), "too old");
    CHECK(!deck.takeArm(at(5)), "and dropped with that seek");

    deck.armSeek(10, nullptr, NAN, at(10));
    deck.armSeek(20, nullptr, NAN, at(10));
    const auto last = deck.takeArm(at(10));
    CHECK(last && last->target == 20 && !last->then && std::isnan(last->playFrom), "the last of two");
}

void testActions() {
    g_context = "actions";
    LoopDeck deck;
    uint64_t serial = 0;
    CHECK(deck.take(serial, at(0)).actions.empty(), "none");
    CHECK_EQ(deck.act(jump(1), at(0)), 1u, "first id");
    CHECK_EQ(deck.act(jump(2), at(0.5)), 2u, "second id");
    const auto asked = deck.take(serial, at(1));
    CHECK_EQ(asked.actions.size(), 2u, "both");
    CHECK(asked.actions[0].to == 1 && asked.actions[1].to == 2, "in order");
    CHECK(asked.lastQueuedAt == at(0.5), "the last one's time");
    CHECK(deck.take(serial, at(1)).actions.empty(), "taken once");

    deck.act(jump(3), at(2));
    deck.takeArm(at(2));
    CHECK(deck.take(serial, at(2)).actions.empty(), "a seek drops what was for the audio before it");
}

void testSync() {
    g_context = "sync";
    LoopDeck deck;
    uint64_t first = 0, second = 0;
    CHECK(!deck.take(first, at(0)).haveSync, "none");
    deck.sync(7, 1.5);
    deck.sync(7, 1.6);
    const auto asked = deck.take(first, at(0));
    CHECK(asked.haveSync && asked.syncEpoch == 7 && asked.syncT0 == 1.6, "the last measurement");
    CHECK(!deck.take(first, at(0)).haveSync, "once for a DSP");
    CHECK(deck.take(second, at(0)).haveSync, "another DSP gets it too");
}

void testLapses() {
    g_context = "lapses";
    LoopDeck deck;
    uint64_t serial = 0;
    int a = 0, b = 0;
    CHECK(deck.setLowLatency(&a, true, at(0)), "one wants it");
    CHECK(deck.setLowLatency(&b, true, at(0.5)), "two");
    CHECK(deck.setLowLatency(&a, false, at(0.5)), "the other still does");
    CHECK(deck.take(serial, at(0.5 + kFreshSeconds)).responsive, "fresh at the limit");
    CHECK(!deck.lowLatencyOn(at(0.501 + kFreshSeconds)), "lapsed");
    CHECK(!deck.lowLatencyOn(at(0.5)), "and gone");
    CHECK(!deck.setLowLatency(&a, false, at(1)), "off without having been on");

    deck.setReserve(&a, 0.3, 4, at(10));
    auto asked = deck.take(serial, at(10 + kFreshSeconds));
    CHECK(asked.reserve == 0.3 && asked.aheadCap == 4, "the reserve and the cap");
    asked = deck.take(serial, at(10.001 + kFreshSeconds));
    CHECK(asked.reserve == 0 && std::isinf(asked.aheadCap), "both lapsed");

    deck.setReserve(&a, 0.3, 4, at(20));
    deck.clearReserve(&b, at(20));
    CHECK(deck.take(serial, at(20)).reserve == 0.3, "another seekbar's stays");
    deck.clearReserve(&a, at(20));
    asked = deck.take(serial, at(20));
    CHECK(asked.reserve == 0 && std::isinf(asked.aheadCap), "its own goes");
}

void testStatus() {
    g_context = "status";
    LoopDeck deck;
    CHECK_EQ(deck.status().epoch, 0u, "no DSP yet");
    deck.publish([](LoopStatus& s) { s.epoch = 4; s.timeline.resize(2); });
    deck.publish([](LoopStatus& s) { s.epoch = 5; });
    CHECK(deck.status().epoch == 5 && deck.status().timeline.size() == 2, "the timeline stays until it is replaced");
}

void check(const char* what, const MixerBuffer& got, std::optional<int64_t> save, std::optional<double> seconds, int64_t own) {
    g_context = what;
    CHECK(got.save == save, "stored");
    CHECK(got.seconds == seconds, "set");
    CHECK_EQ(got.ownMs, own, "the user's own");
}

void testMixerBuffer() {
    check("on", mixerBuffer(true, 100, 0.5, 0), 500, 0.1, 500);
    check("on, the user's own kept already", mixerBuffer(true, 100, 0.3, 500), std::nullopt, 0.1, 500);
    check("on, set already", mixerBuffer(true, 100, 0.1004, 500), std::nullopt, std::nullopt, 0);
    check("on, the user's is the same", mixerBuffer(true, 100, 0.1, 0), std::nullopt, std::nullopt, 0);
    check("off", mixerBuffer(false, 100, 0.1, 500), 0, 0.5, 500);
    check("off, the user's back already", mixerBuffer(false, 100, 0.5, 500), 0, std::nullopt, 500);
    check("off, never on", mixerBuffer(false, 100, 0.5, 0), std::nullopt, std::nullopt, 0);
    check("on, leaving the buffer alone", mixerBuffer(true, 0, 0.1, 500), 0, 0.5, 500);
}

}  // namespace

int main() {
    testArm();
    testActions();
    testSync();
    testLapses();
    testStatus();
    testMixerBuffer();
    TEST_MAIN_END();
}
