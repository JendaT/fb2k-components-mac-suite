#pragma once
#include "common/tests/Fakes.h"
#include "spectrum/tests/EngineScenarios.h"
#include "spectrum/tests/Recorded.h"
// SpectrumEngine against fixtures/engine.txt: the levels, shadow, peaks and side line that commit 17ab4b12 showed for
// the made-up streams of EngineScenarios.h.
namespace record {
class FakeReader : public jl::spectrum::SpectrumReader {
public:
    explicit FakeReader(scenarios::FakeStream& stream) : _stream(stream) {}
    bool isOpen() const override { return _open; }
    void open() override { _open = _stream.open(); }
    void close() override { _open = false; }
    void requestHistory(double seconds) override { _stream.requestHistory(seconds); }
    bool now(double& time) override { return _stream.time(time); }
    bool read(double from, double length, jl::spectrum::SpectrumAudio& audio) override {
        if (!_stream.read(from, length)) return false;
        audio = {_stream.noSamples ? nullptr : _stream.samples.data(), _stream.channels, _stream.frames, _stream.rate};
        return true;
    }
    void noteReady(std::int64_t ms) override { ++_stream.logged; readyMs = ms; }

    std::int64_t readyMs = -1;
private:
    scenarios::FakeStream& _stream;
    bool _open = false;
};

// A hash line without its first hash, the one over the levels: what was asked of
// the reader, and how often it was opened and noted ready, is the same everywhere.
inline std::string withoutLevels(const std::string& hashLine) {
    std::istringstream words(hashLine);
    std::string name, levels, rest;
    words >> name >> levels;
    std::getline(words, rest);
    return rest;
}

inline void compare(bool exact) {
    const std::string shown = scenarios::runAll([](scenarios::FakeStream& stream) {
        return std::make_unique<jl::spectrum::SpectrumEngine>(std::make_unique<FakeReader>(stream), std::make_shared<jl::ManualClock>());
    });
    std::ifstream file(JL_FIXTURES "/engine.txt", std::ios::binary);
    CHECK(file.good());
    const std::vector<std::string> expected = linesOf(file);
    std::istringstream stream(shown);
    const std::vector<std::string> got = linesOf(stream);
    CHECK_EQ(got.size(), expected.size());
    std::string scenario;
    int printed = 0;
    for (std::size_t i = 0; i < got.size() && i < expected.size(); ++i) {
        if (got[i].starts_with("scenario ")) scenario = got[i].substr(9);
        const bool same = exact ? got[i] == expected[i]
                        : got[i].starts_with("hash ") ? withoutLevels(got[i]) == withoutLevels(expected[i])
                                                      : isNear(got[i], expected[i]);
        CHECK(same);
        if (!same && ++printed <= 5) {
            std::printf("  line %d, %s\n  got      %s\n  recorded %s\n", static_cast<int>(i + 1), scenario.c_str(), got[i].c_str(), expected[i].c_str());
        }
    }
}
}
