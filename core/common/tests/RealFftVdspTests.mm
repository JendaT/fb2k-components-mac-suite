#include "common/tests/Check.h"
#include "common/RealFft.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <new>
#include <random>

using namespace jl;

// Ordinary allocations in this program never start on a multiple of 64 bytes. With malloc's own addresses, RealFft
// without its aligned buffers would fail only on some runs.
constexpr std::size_t kShift = 16;
void* operator new(std::size_t size) {
    void* p = nullptr;
    if (posix_memalign(&p, 64, size + kShift)) throw std::bad_alloc();
    return static_cast<char*>(p) + kShift;
}
void operator delete(void* p) noexcept {
    if (p) std::free(static_cast<char*>(p) - kShift);
}
void operator delete(void* p, std::size_t) noexcept { operator delete(p); }

// Direct vDSP calls and RealFft have to give the same bits, or a component's output changes when it moves to RealFft.
// The direct ones get buffers on a multiple of 64 bytes: elsewhere vDSP itself gives other last bits.
namespace {
FFTSetup makeSetup(float, int log2) { return vDSP_create_fftsetup(log2, kFFTRadix2); }
FFTSetupD makeSetup(double, int log2) { return vDSP_create_fftsetupD(log2, kFFTRadix2); }
void freeSetup(FFTSetup s) { vDSP_destroy_fftsetup(s); }
void freeSetup(FFTSetupD s) { vDSP_destroy_fftsetupD(s); }

void direct(FFTSetup setup, int log2, const float* in, float* re, float* im, float* back) {
    const vDSP_Length half = vDSP_Length(1) << (log2 - 1);
    DSPSplitComplex split{re, im};
    vDSP_ctoz(reinterpret_cast<const DSPComplex*>(in), 2, &split, 1, half);
    vDSP_fft_zrip(setup, &split, 1, log2, kFFTDirection_Forward);
    std::copy_n(re, half, back);
    std::copy_n(im, half, back + half);
    vDSP_fft_zrip(setup, &split, 1, log2, kFFTDirection_Inverse);
    vDSP_ztoc(&split, 1, reinterpret_cast<DSPComplex*>(back + 2 * half), 2, half);
}
void direct(FFTSetupD setup, int log2, const double* in, double* re, double* im, double* back) {
    const vDSP_Length half = vDSP_Length(1) << (log2 - 1);
    DSPDoubleSplitComplex split{re, im};
    vDSP_ctozD(reinterpret_cast<const DSPDoubleComplex*>(in), 2, &split, 1, half);
    vDSP_fft_zripD(setup, &split, 1, log2, kFFTDirection_Forward);
    std::copy_n(re, half, back);
    std::copy_n(im, half, back + half);
    vDSP_fft_zripD(setup, &split, 1, log2, kFFTDirection_Inverse);
    vDSP_ztocD(&split, 1, reinterpret_cast<DSPDoubleComplex*>(back + 2 * half), 2, half);
}

template <class T> T* aligned(std::vector<T>& v) {
    const auto at = reinterpret_cast<std::uintptr_t>(v.data());
    return v.data() + (64 - at % 64) % 64 / sizeof(T);
}

template <class T> void compare() {
    std::mt19937 random(7);
    // Spectrogram keeps one setup for its largest size, 2^16; Spectrum and BPM make one per size.
    const auto largest = makeSetup(T(), 16);
    for (int log2 = 4; log2 <= 16; ++log2) {
        const std::size_t size = std::size_t(1) << log2, half = size / 2, spare = 64;
        std::vector<T> in(size);
        for (T& v : in) v = static_cast<T>(random() / 2147483648.0 - 1.0);

        const auto exact = makeSetup(T(), log2);
        std::vector<T> reSpace(half + spare), imSpace(half + spare), expected(2 * size), other(2 * size);
        direct(exact, log2, in.data(), aligned(reSpace), aligned(imSpace), expected.data());
        direct(largest, log2, in.data(), aligned(reSpace), aligned(imSpace), other.data());
        CHECK(expected == other);
        freeSetup(exact);

        RealFft<T> fft(log2);
        for (std::size_t offset : {0, 1, 4, 8}) {
            std::vector<T> got(2 * size);
            T* re = aligned(reSpace) + offset;
            T* im = aligned(imSpace) + offset;
            fft.forward(in.data(), re, im);
            fft.inverse(re, im, got.data() + size);
            std::copy_n(re, half, got.data());
            std::copy_n(im, half, got.data() + half);
            CHECK(got == expected);
        }
    }
    freeSetup(largest);
}
}

TEST(ordinaryAllocationsAreUnaligned) {
    const std::vector<float> v(256);
    CHECK_EQ(reinterpret_cast<std::uintptr_t>(v.data()) % 64, kShift);
}
TEST(floatMatchesDirectCalls) { compare<float>(); }
TEST(doubleMatchesDirectCalls) { compare<double>(); }
