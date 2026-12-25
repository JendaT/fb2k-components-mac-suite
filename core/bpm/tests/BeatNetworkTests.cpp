//
//  BeatNetworkTests.cpp
//  core/bpm
//
//  The rules around the model: loaded once, whole chunks only, each failure
//  told once.
//

#include "bpm/BeatNetwork.h"
#include "bpm/LogMelSpectrogram.h"
#include "bpm/NetworkBeats.h"
#include "common/tests/Check.h"

#include <thread>

using namespace jl;
using namespace jl::bpm;

namespace {

struct Lines final : Log {
    std::vector<std::string> all;
    void line(std::string_view text) override { all.emplace_back(text); }
};

struct Model {
    Error load, run;                // None: works
    std::atomic<int> loads = 0, runs = 0, inside = 0;
    bool overlapped = false;
    std::vector<float> input;
};

struct FakeBackend final : BeatNetworkBackend {
    Model &m;
    explicit FakeBackend(Model &model) : m(model) {}
    static Status status(const Error &e) { return e.kind == ErrorKind::None ? Status(std::monostate{}) : Status(e); }
    Status load() override {
        m.loads++;
        return status(m.load);
    }
    Status run(const float *input, std::int64_t rows, float *beat, float *downbeat) override {
        if (m.inside++ != 0) m.overlapped = true;
        m.runs++;
        m.input.assign(input, input + kNetworkChunk * static_cast<std::int64_t>(kMelBands));
        std::fill_n(beat, rows, 1.0f);
        std::fill_n(downbeat, rows, 2.0f);
        m.inside--;
        return status(m.run);
    }
};

struct Setup {
    Model model;
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    BeatNetwork network{ std::make_unique<FakeBackend>(model), log };
};

TEST(loadedOnceOnFirstUse) {
    Setup s;
    CHECK_EQ(s.model.loads.load(), 0);
    CHECK(s.network.available());
    CHECK(s.network.available());
    CHECK_EQ(s.model.loads.load(), 1);
    CHECK(s.log->all.empty());
}

TEST(shortChunkIsPadded) {
    Setup s;
    const std::vector<float> ones(kNetworkChunk * kMelBands, 1.0f);
    std::vector<float> beat(kNetworkChunk, 0.0f), down = beat;
    CHECK(s.network.run(ones.data(), kNetworkChunk, beat.data(), down.data()));
    CHECK(s.model.input == ones);
    CHECK(s.network.run(ones.data(), 3, beat.data(), down.data()));
    CHECK_EQ(s.model.input.size(), 1500u * 128u);
    CHECK(s.model.input[3 * kMelBands - 1] == 1.0f && s.model.input[3 * kMelBands] == 0.0f && s.model.input.back() == 0.0f);
    CHECK(beat[2] == 1.0f && down[2] == 2.0f);
}

TEST(rowsOutOfRange) {
    Setup s;
    const std::vector<float> in((kNetworkChunk + 1) * kMelBands, 1.0f);
    std::vector<float> out(kNetworkChunk + 1);
    for (std::int64_t rows : { std::int64_t(0), std::int64_t(-1), kNetworkChunk + 1 }) CHECK(!s.network.run(in.data(), rows, out.data(), out.data()));
    CHECK_EQ(s.model.runs.load(), 0);
    CHECK(s.log->all.empty());
}

TEST(modelMissing) {
    Setup s;
    s.model.load = { ErrorKind::NotFound };
    CHECK(!s.network.available());
    float x = 0;
    CHECK(!s.network.run(&x, 1, &x, &x));
    CHECK_EQ(s.model.loads.load(), 1);
    CHECK_EQ(s.model.runs.load(), 0);
    CHECK_EQ(s.log->all.size(), 1u);
    CHECK_EQ(s.log->all.at(0), "Beat This! model missing from the component; using the classic beat tracker");
}

TEST(modelBroken) {
    Setup s;
    s.model.load = { ErrorKind::Failed, 0, "bad file" };
    CHECK(!s.network.available());
    CHECK_EQ(s.log->all.at(0), "Beat This! model could not be loaded (bad file); using the classic beat tracker");
}

TEST(failedPredictionIsToldOnce) {
    Setup s;
    s.model.run = { ErrorKind::Failed, 0, "unexpected output" };
    const std::vector<float> in(kMelBands, 1.0f);
    float beat = 0, down = 0;
    CHECK(!s.network.run(in.data(), 1, &beat, &down));
    CHECK(!s.network.run(in.data(), 1, &beat, &down));
    CHECK_EQ(s.model.runs.load(), 2);
    CHECK_EQ(s.log->all.size(), 1u);
    CHECK_EQ(s.log->all.at(0), "Beat This! prediction failed (unexpected output); using the classic beat tracker");
    s.model.run = {};
    CHECK(s.network.run(in.data(), 1, &beat, &down));
}

TEST(withoutBackend) {
    const auto log = std::make_shared<Lines>();
    BeatNetwork none(nullptr, log);
    CHECK(!none.available());
    CHECK(log->all.empty());
}

TEST(onePredictionAtATime) {
    Setup s;
    const std::vector<float> in(kMelBands, 1.0f);
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; t++) {
        threads.emplace_back([&] {
            float beat = 0, down = 0;
            for (int i = 0; i < 20; i++) CHECK(s.network.run(in.data(), 1, &beat, &down));
        });
    }
    for (std::thread &t : threads) t.join();
    CHECK_EQ(s.model.loads.load(), 1);
    CHECK_EQ(s.model.runs.load(), 80);
    CHECK(!s.model.overlapped);
}

} // namespace
