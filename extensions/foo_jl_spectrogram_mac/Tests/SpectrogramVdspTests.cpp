//
//  SpectrogramVdspTests.cpp
//  foo_jl_spectrogram_mac
//
//  The columns the panel draws, against the recorded ones, bit for bit.
//  Run with JL_RECORD=1 to write the file again.
//
// TEST_DEPS: src/Core/SpectrogramEngine.cpp

#include "common/tests/Check.h"
#include "SpectrogramReferences.h"
#include <Accelerate/Accelerate.h>
#include <cstdlib>
#include <new>

// The last bits of vDSP's transform depend on whether its buffers start on a
// multiple of 64 bytes, so here all of them do.
void* operator new(std::size_t size) {
    void* p = nullptr;
    if (posix_memalign(&p, 64, size ? size : 1) != 0) throw std::bad_alloc();
    return p;
}
void operator delete(void* p) noexcept { std::free(p); }
void operator delete(void* p, std::size_t) noexcept { std::free(p); }

namespace {

std::string fixture() {
    const std::string here = __FILE__;
    return here.substr(0, here.rfind('/')) + "/fixtures/columns.txt";
}

// What the system's own functions answer to fixed input. They may answer
// differently in the last bits on another macOS or processor, and the columns
// then do too: only there a tolerance has to do.
std::string systemMark() {
    std::uint64_t hash = 14695981039346656037ull;
    auto add = [&](float v) { hash = (hash ^ std::bit_cast<std::uint32_t>(v)) * 1099511628211ull; };
    references::Noise noise;
    for (int log2 = 8; log2 <= 16; ++log2) {
        const vDSP_Length half = vDSP_Length(1) << (log2 - 1);
        std::vector<float> re(half), im(half), power(half), db(half);
        for (vDSP_Length i = 0; i < half; ++i) {
            re[i] = (float)noise.next();
            im[i] = (float)noise.next();
        }
        FFTSetup setup = vDSP_create_fftsetup(log2, kFFTRadix2);
        DSPSplitComplex split = {re.data(), im.data()};
        vDSP_fft_zrip(setup, &split, 1, log2, kFFTDirection_Forward);
        vDSP_destroy_fftsetup(setup);
        const float one = 1.0f;
        vDSP_zvmags(&split, 1, power.data(), 1, half);
        vDSP_vdbcon(power.data(), 1, &one, db.data(), 1, half, 0);
        for (float v : db) add(v);
    }
    for (int i = 1; i < 2000; ++i) {
        const double x = i * 0.37;
        for (double v : {std::sin(x), std::cos(x), std::log(x), std::exp(x / 100), std::log2(x), std::log10(x)}) {
            add((float)(v * 1e6 - std::floor(v * 1e6)));
        }
    }
    std::string text;
    for (int shift = 60; shift >= 0; shift -= 4) text += "0123456789abcdef"[(hash >> shift) & 15];
    return text;
}

bool sameBits(const std::vector<float>& a, const std::vector<float>& b) {
    if (a.size() != b.size()) return false;
    for (std::size_t i = 0; i < a.size(); ++i) {
        if (std::bit_cast<std::uint32_t>(a[i]) != std::bit_cast<std::uint32_t>(b[i])) return false;
    }
    return true;
}

} // namespace

TEST(columnsAreTheRecordedOnes) {
    const std::vector<references::Case> cases = references::cases();
    if (std::getenv("JL_RECORD")) {
        std::ofstream file(fixture(), std::ios::binary);
        file << "system " << systemMark() << "\n";
        for (const references::Case& c : cases) {
            SpectrogramEngine engine;
            file << references::lineOf(c, references::render(engine, c)) << "\n";
        }
    }
    std::ifstream file(fixture(), std::ios::binary);
    std::string word, mark;
    file >> word >> mark;
    const bool exact = mark == systemMark();
    if (!exact) std::printf("This system's vDSP or libm isn't the recorded one: compared with a tolerance\n");

    const auto recorded = references::read(fixture());
    CHECK_EQ(recorded.size(), cases.size() + 1);
    SpectrogramEngine shared;   // keeps its buffers from case to case, as in a panel
    for (const references::Case& c : cases) {
        jl::test::current = c.name.c_str();
        const auto found = recorded.find(c.name);
        CHECK(found != recorded.end());
        if (found == recorded.end()) continue;
        SpectrogramEngine fresh;
        for (SpectrogramEngine* engine : {&fresh, &shared}) {
            const std::vector<float> column = references::render(*engine, c);
            CHECK_EQ(column.size(), found->second.size());
            if (exact) {
                CHECK(sameBits(column, found->second));
                continue;
            }
            float worst = 0.0f;
            for (std::size_t i = 0; i < column.size() && i < found->second.size(); ++i) {
                worst = std::max(worst, std::fabs(column[i] - found->second[i]));
            }
            CHECK_NEAR(worst, 0.0, 1e-3);
        }
    }
    jl::test::current = "";
}
