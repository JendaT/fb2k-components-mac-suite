//
//  DesignFrameTests.cpp
//  foo_wave_seekbar_mac
//
//  The uniforms of a run of frames against fixtures/design-frames.txt, what
//  version 2.3.0 gave the shaders, with the frames since the last change after
//  each; the half floats of the tables; and when a design is given up.
//

#include "DesignFrameCases.h"
#include "TestSupport.h"
#include "wave_seekbar/DesignFrame.h"
#include "wave_seekbar/HalfFloat.h"
#include "wave_seekbar/RenderGate.h"

#include <cstring>
#include <fstream>

using namespace jl::wave_seekbar;

namespace {

void testUniforms() {
    TEST_CASE("the uniforms as recorded");
    TrackFeatures features;
    designframes::fill(features);
    CHECK(usableFeatures(&features), "usable features");
    const DesignInfo *design = designInfo("hollow-moon");
    CHECK(design != nullptr, "the design is there");
    if (!design) return;

    std::ifstream file(JL_FIXTURES "/design-frames.txt");
    designframes::Frames<FrameInput> inputs;
    DesignFrames frames;
    int wrong = 0, notSettled = 0;
    double most = 0;
    for (int i = 0; i < designframes::kFrames; ++i) {
        if (designframes::restarts(i)) frames.restart();
        const Uniforms u = frames.next(inputs.next(i), features, *design, { designframes::kWidth, designframes::kHeight });
        float values[sizeof(Uniforms) / sizeof(float)];
        std::memcpy(values, &u, sizeof u);
        for (size_t k = 0; k < std::size(values); ++k) {
            double was = NAN;
            file >> was;
            const double off = std::fabs(was - static_cast<double>(values[k])) / std::max(1.0, std::fabs(was));
            most = std::max(most, off);
            if (!(off < 3e-7)) {
                if (++wrong < 10) printf("frame %d, float %zu: was %.9g, is %.9g\n", i, k, was, static_cast<double>(values[k]));
            }
        }
        int since = 0;
        file >> since;
        PassSpec last, over;
        last.settles = since;
        over.settles = since - 1;
        if (!frames.runs(last) || (since > 1 && frames.runs(over)) || !frames.runs({})) ++notSettled;
    }
    printf("     at most %.2g off\n", most);
    CHECK(file.good() && wrong == 0, "every float");
    CHECK(notSettled == 0, "when a pass has settled");
    PassSpec brief;
    brief.settles = 1;
    const FrameInput still{ .dt = 0 };
    frames.next(still, features, *design, { 100, 20 });
    CHECK(frames.runs(brief), "a new size: from the start");
    frames.next(still, features, *design, { 100, 20 });
    CHECK(!frames.runs(brief), "then no more");
    frames.ignoreSettles(true);
    CHECK(frames.runs(brief), "unless told");

    features.fineCount = 15;
    features.fineFeat.resize(15 * 4);
    features.fineSpec.resize(15 * kFineBands);
    CHECK(features.isValid() && !usableFeatures(&features), "too short to draw");
    CHECK(!usableFeatures(nullptr), "none");
}

void testHalfFloats() {
    TEST_CASE("half floats");
    const auto is = [](float v, unsigned half) { return halfFloat(v) == half; };
    CHECK(is(0.0f, 0) && is(-0.0f, 0x8000) && is(1.0f, 0x3C00) && is(-2.0f, 0xC000) && is(0.333251953125f, 0x3555), "exact ones");
    CHECK(is(65504.0f, 0x7BFF) && is(65519.0f, 0x7BFF) && is(65520.0f, 0x7C00) && is(-1e30f, 0xFC00) && is(INFINITY, 0x7C00), "the largest");
    CHECK(is(5.9604644775390625e-8f, 1) && is(2.98023223876953125e-8f, 0) && is(2.9802326e-8f, 1) && is(6.097555160522461e-5f, 0x3FF), "the smallest");
    CHECK(is(1.0f + 1.0f / 2048, 0x3C00) && is(1.0f + 3.0f / 2048, 0x3C02), "half way goes to the even one");
    const std::vector<float> some{ 0.5f, 1.0f };
    CHECK((halfFloats(some) == std::vector<uint16_t>{ 0x3800, 0x3C00 }), "a table");
}

void testErrors() {
    TEST_CASE("three errors");
    ErrorLimit e;
    const uint64_t first = e.start();
    CHECK(!e.failed(first, false) && !e.failed(first, false) && !e.failed(first, false), "the frames behind a bad one count with it");
    CHECK(!e.failed(e.start(), false), "the second");
    CHECK(e.failed(e.start(), false), "the third");
    e.clear();
    CHECK(!e.failed(e.start(), false) && !e.failed(e.start(), false), "another design has its own");
    for (int i = 0; i < 149; ++i) e.succeeded(e.start());
    e.succeeded(first);
    CHECK(e.failed(e.start(), false), "149 good frames are not enough");
    e.clear();
    CHECK(!e.failed(e.start(), false) && !e.failed(e.start(), false), "again");
    for (int i = 0; i < 150; ++i) e.succeeded(e.start());
    CHECK(!e.failed(e.start(), false), "150 are");
    CHECK(e.failed(e.start(), true), "a certain one is enough");
}

void testGate() {
    TEST_CASE("the gate");
    RenderGate g;
    CHECK(!g.behind(), "at first");
    g.queued();
    CHECK(g.behind(), "one is being encoded");
    auto start = g.begin(1);
    CHECK(start && start->reset, "another design starts from zero");
    g.committed();
    g.encoded();
    CHECK(!g.behind(), "one unfinished");
    g.committed();
    CHECK(g.behind(), "two");
    CHECK(!g.completed(*start, true, false) && !g.behind(), "one is done");
    start = g.begin(1);
    CHECK(start && !start->reset, "it goes on");
    CHECK(!g.completed(*start, false, false) && !g.stillGood(*start), "one failed");
    start = g.begin(1);
    CHECK(start && start->reset && g.stillGood(*start), "from zero");
    CHECK(!g.takesWarmUp(), "no warm-up");
    g.warmUp();
    CHECK(g.takesWarmUp() && !g.takesWarmUp(), "once");
    CHECK(g.completed(*start, false, true), "a certain error");
    CHECK(g.reports(1) && !g.reports(1) && !g.begin(1), "told once, and no more frames");
    CHECK(g.begin(2).has_value(), "of the next design there are");
    g.close();
    CHECK(g.closed() && !g.begin(2) && !g.reports(2), "closed");
    // As in 2.3.0: what no request asked for counts as failed. The owner sets a design with the view.
    CHECK(!RenderGate().begin(0), "without any design");
}

void testWarmUp() {
    TEST_CASE("the frames nobody sees");
    FrameInput input;
    input.position = 12.5;
    input.dt = 0.05;
    CHECK(warmUpInput(input).dt == 1.0 / 60.0 && warmUpInput(input).position == 12.5, "a sixtieth each, the rest as it is");

    // As 2.3.0's loop: 90 frames, a wait after every second one
    struct Run {
        bool done = false;
        int drawn = 0, waits = 0;
    };
    const auto run = [](RenderGate &g, int fails, int closes, int refused) {
        Run r;
        const auto start = g.begin(1);
        if (!start) return r;
        bool bad = false;
        const auto draw = [&] {
            if (r.drawn + 1 == refused) return false;
            ++r.drawn;
            g.committed();
            if (r.drawn == fails) bad = true;
            if (r.drawn == closes) g.close();
            return true;
        };
        const auto wait = [&] {
            CHECK(r.drawn % 2 == 0, "two at once");
            ++r.waits;
            for (int i = 0; i < 2; ++i) g.completed(*start, !bad, false);
        };
        r.done = g.drawWarmUp(*start, draw, wait);
        return r;
    };
    const auto is = [](const Run &r, bool done, int drawn, int waits) { return r.done == done && r.drawn == drawn && r.waits == waits; };
    RenderGate g;
    CHECK(is(run(g, 0, 0, 0), true, 90, 45) && !g.behind(), "all of them");
    CHECK(is(run(g, 0, 0, 7), false, 6, 3), "one can't be encoded");
    CHECK(is(run(g, 5, 0, 0), false, 6, 3), "the GPU fails: it stops at the next wait");
    CHECK(is(run(g, 0, 0, 0), true, 90, 45), "again from zero");
    CHECK(is(run(g, 0, 3, 0), false, 3, 1), "the view goes away");
}

}  // namespace

int main() {
    testUniforms();
    testHalfFloats();
    testErrors();
    testGate();
    testWarmUp();
    return testsupport::summarize("DesignFrame");
}
