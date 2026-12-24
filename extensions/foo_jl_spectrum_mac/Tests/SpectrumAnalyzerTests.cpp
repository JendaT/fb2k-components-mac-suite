//
//  SpectrumAnalyzerTests.cpp
//  foo_jl_spectrum_mac
//
//  SpectrumAnalyzer against fixtures/analyzer.txt: the levels, shadow, peaks
//  and side line that version 17ab4b12 showed for the made-up streams of
//  AnalyzerScenarios.h. Compiled standalone (no SDK).
//
//  With an argument, writes what it shows now to that file instead.
//
// TEST_DEPS: src/Core/FilterBank.cpp
// TEST_LIBS: -framework Accelerate

#include "../src/Core/SpectrumAnalyzer.h"
#include "AnalyzerScenarios.h"
#include "TestHarness.h"

#include <cstdlib>
#include <fstream>
#include <new>
#include <sstream>

// The last bits of vDSP's transform depend on whether its buffers start on a
// multiple of 64 bytes, which malloc leaves to chance for the small sizes. The
// recorded levels are from buffers that do.
void* operator new(std::size_t size) {
    void* p = nullptr;
    if (posix_memalign(&p, 64, size)) throw std::bad_alloc();
    return p;
}
void operator delete(void* p) noexcept { std::free(p); }
void operator delete(void* p, std::size_t) noexcept { std::free(p); }

namespace {

// Elsewhere than on arm64, and without optimization, the last bits differ:
// multiply and add are not fused, and pow() is another function.
#if defined(__aarch64__) && defined(__OPTIMIZE__)
constexpr bool kExact = true;
#else
constexpr bool kExact = false;
#endif
constexpr double kTolerance = 0.002;

class FakeReader : public SpectrumReader {
public:
    explicit FakeReader(scenarios::FakeStream& stream) : _stream(stream) {}
    bool isOpen() const override { return _open; }
    void open() override { _open = _stream.open(); }
    void close() override { _open = false; }
    void requestHistory(double seconds) override { _stream.requestHistory(seconds); }
    bool now(double& time) override { return _stream.time(time); }
    bool read(double from, double length, SpectrumAudio& audio) override {
        if (!_stream.read(from, length)) return false;
        audio = {_stream.noSamples ? nullptr : _stream.samples.data(), _stream.channels, _stream.frames, _stream.rate};
        return true;
    }
    void noteReady(int64_t) override { ++_stream.logged; }

private:
    scenarios::FakeStream& _stream;
    bool _open = false;
};

std::vector<std::string> linesOf(std::istream& in) {
    std::vector<std::string> lines;
    for (std::string line; std::getline(in, line);) lines.push_back(line);
    return lines;
}

// Word by word, numbers within the tolerance.
bool isNear(const std::string& a, const std::string& b) {
    std::istringstream left(a), right(b);
    std::string x, y;
    while (left >> x) {
        if (!(right >> y)) return false;
        if (x == y) continue;
        char *endX, *endY;
        const double dx = std::strtod(x.c_str(), &endX), dy = std::strtod(y.c_str(), &endY);
        if (*endX || *endY || !(std::fabs(dx - dy) <= kTolerance)) return false;
    }
    return !(right >> y);
}

} // namespace

int main(int argc, char** argv) {
    const std::string shown = scenarios::runAll([](scenarios::FakeStream& stream) {
        return std::make_unique<SpectrumAnalyzer>(std::make_unique<FakeReader>(stream));
    });
    if (argc > 1) {
        std::ofstream(argv[1], std::ios::binary) << shown;
        return 0;
    }

    const std::string here = __FILE__;
    std::ifstream file(here.substr(0, here.rfind('/') + 1) + "fixtures/analyzer.txt", std::ios::binary);
    CHECK(file.good(), "the recorded levels are there");
    const std::vector<std::string> expected = linesOf(file);
    std::istringstream stream(shown);
    const std::vector<std::string> got = linesOf(stream);
    CHECK_EQ(got.size(), expected.size(), "as many lines as recorded");
    int line = 0;
    for (size_t i = 0; i < got.size() && i < expected.size(); ++i) {
        ++line;
        if (got[i].rfind("scenario ", 0) == 0) g_context = got[i].substr(9);
        const bool isHash = got[i].rfind("hash ", 0) == 0;
        if (isHash && !kExact) continue;
        const bool same = kExact ? got[i] == expected[i] : isNear(got[i], expected[i]);
        CHECK(same, ("line " + std::to_string(line) + " as recorded").c_str());
        if (!same && g_failures <= 5) printf("  got      %s\n  recorded %s\n", got[i].c_str(), expected[i].c_str());
    }
    TEST_MAIN_END();
}
