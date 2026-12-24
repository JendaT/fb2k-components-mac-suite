#include "common/tests/Check.h"
#include "common/RealFft.h"
#include "common/RealFftPortable.h"
#include <algorithm>
#include <chrono>
#include <numbers>
#include <random>

using namespace jl;

// Each test runs on RealFft and on PortableRealFft. On the Mac the first is vDSP, elsewhere both are the same code.
namespace {
constexpr double kPi = std::numbers::pi;
// How far two transforms may differ: in any bin against the RMS of all, and against the loudest. The loudest bin of a tone
// is sqrt(size / 2) times the RMS, so in long transforms its rounding to float alone exceeds the first limit.
template <class T> constexpr double kTolerance = std::is_same_v<T, float> ? 1e-5 : 1e-12;
template <class T> constexpr double kPeakTolerance = std::is_same_v<T, float> ? 1e-6 : 1e-14;

template <class T> struct Bins {
    explicit Bins(int size) : re(static_cast<std::size_t>(size) / 2), im(re.size()) {}
    std::vector<T> re, im;
};
template <class T, class Fft> Bins<T> forward(Fft& fft, const std::vector<T>& in) {
    Bins<T> out(fft.size());
    fft.forward(in.data(), out.re.data(), out.im.data());
    return out;
}
template <class T, class Fft> std::vector<T> inverse(Fft& fft, const Bins<T>& in) {
    std::vector<T> out(static_cast<std::size_t>(fft.size()));
    fft.inverse(in.re.data(), in.im.data(), out.data());
    return out;
}

template <class T> std::vector<T> noise(int size, unsigned seed) {
    std::mt19937 random(seed);
    std::vector<T> out(static_cast<std::size_t>(size));
    for (T& v : out) v = static_cast<T>(static_cast<double>(random()) / 2147483648.0 - 1.0);
    return out;
}
// Loud and quiet partials, one of them between two bins, on a small offset.
template <class T> std::vector<T> music(int size) {
    std::vector<T> out(static_cast<std::size_t>(size));
    for (int n = 0; n < size; ++n) {
        const double t = 2.0 * kPi * n / size;
        out[n] = static_cast<T>(0.7 * std::sin(3 * t) + 0.2 * std::cos(size / 5.3 * t) + 1e-3 * std::sin(size / 3 * t) + 0.01);
    }
    return out;
}
// A full-scale sine with `cycles` periods; a whole number puts it on a bin.
template <class T> std::vector<T> tone(int size, double cycles) {
    std::vector<T> out(static_cast<std::size_t>(size));
    for (int n = 0; n < size; ++n) out[n] = static_cast<T>(std::sin(2.0 * kPi * std::fmod(cycles * n, size) / size));
    return out;
}

template <class T> double rms(const std::vector<T>& v) {
    double sum = 0;
    for (T x : v) sum += static_cast<double>(x) * x;
    return std::sqrt(sum / static_cast<double>(v.size()));
}
template <class T> double largestDifference(const std::vector<T>& a, const std::vector<T>& b) {
    double most = 0;
    for (std::size_t i = 0; i < a.size(); ++i) {
        const double d = std::fabs(static_cast<double>(a[i]) - static_cast<double>(b[i]));
        if (!(d <= most)) most = d;                                // a NaN stays
    }
    return most;
}
// The largest error of any bin, relative to the RMS of all of them.
template <class T> double relativeError(const Bins<T>& got, const Bins<T>& expected) {
    const double level = std::hypot(rms(expected.re), rms(expected.im));
    return std::max(largestDifference(got.re, expected.re), largestDifference(got.im, expected.im)) / level;
}

// The same, relative to the loudest bin.
template <class T> double peakError(const Bins<T>& got, const Bins<T>& expected) {
    double peak = 0;
    for (std::size_t k = 0; k < expected.re.size(); ++k)
        peak = std::max(peak, std::hypot(static_cast<double>(expected.re[k]), static_cast<double>(expected.im[k])));
    return std::max(largestDifference(got.re, expected.re), largestDifference(got.im, expected.im)) / peak;
}

// The definition: 2 * sum(x[n] exp(-2 pi i k n / size)).
template <class T> Bins<T> slowForward(const std::vector<T>& in) {
    const int size = static_cast<int>(in.size());
    const auto bin = [&](int k) {
        double re = 0, im = 0;
        for (int n = 0; n < size; ++n) {
            const double a = 2.0 * kPi * static_cast<double>(static_cast<std::int64_t>(k) * n % size) / size;
            re += in[n] * std::cos(a);
            im -= in[n] * std::sin(a);
        }
        return std::pair(2 * re, 2 * im);
    };
    Bins<T> out(size);
    for (int k = 0; k < size / 2; ++k) {
        const auto [re, im] = bin(k);
        out.re[k] = static_cast<T>(re);
        out.im[k] = static_cast<T>(im);
    }
    out.im[0] = static_cast<T>(bin(size / 2).first);
    return out;
}

template <class T, class Fft> void checkPacking() {
    Fft fft(3);
    CHECK_EQ(fft.size(), 8);
    const auto bins = [&](std::vector<T> in) { return forward<T>(fft, in); };
    const auto is = [](const std::vector<T>& got, const std::vector<double>& expected) {
        for (std::size_t i = 0; i < expected.size(); ++i) CHECK_NEAR(got[i], expected[i], 1e-5);
    };
    const Bins<T> dc = bins({1, 1, 1, 1, 1, 1, 1, 1});
    is(dc.re, {16, 0, 0, 0});
    is(dc.im, {0, 0, 0, 0});
    const Bins<T> nyquist = bins({1, -1, 1, -1, 1, -1, 1, -1});
    is(nyquist.re, {0, 0, 0, 0});
    is(nyquist.im, {16, 0, 0, 0});
    const Bins<T> cosine = bins({1, 0, -1, 0, 1, 0, -1, 0});
    is(cosine.re, {0, 0, 8, 0});
    is(cosine.im, {0, 0, 0, 0});
    const Bins<T> sine = bins({0, 1, 0, -1, 0, 1, 0, -1});         // the sign of the exponent
    is(sine.re, {0, 0, 0, 0});
    is(sine.im, {0, 0, -8, 0});

    // The inverse sums the bins and their mirror images, unscaled.
    Bins<T> one(8);
    one.re[0] = 1;
    is(inverse<T>(fft, one), {1, 1, 1, 1, 1, 1, 1, 1});
    one.re[0] = 0; one.im[0] = 1;
    is(inverse<T>(fft, one), {1, -1, 1, -1, 1, -1, 1, -1});
    one.im[0] = 0; one.re[2] = 1;
    is(inverse<T>(fft, one), {2, 0, -2, 0, 2, 0, -2, 0});
    one.re[2] = 0; one.im[2] = 1;
    is(inverse<T>(fft, one), {0, -2, 0, 2, 0, -2, 0, 2});
}

template <class T, class Fft> void checkDefinition() {
    for (int log2 = 2; log2 <= 11; ++log2) {
        Fft fft(log2);
        const int size = 1 << log2;
        CHECK_EQ(fft.size(), size);
        for (const std::vector<T>& in : {noise<T>(size, 1), music<T>(size)})
            CHECK_NEAR(relativeError(forward<T>(fft, in), slowForward(in)), 0, kTolerance<T>);
    }
}

template <class T, class Fft> void checkRoundTrip() {
    for (int log2 = 2; log2 <= 20; ++log2) {
        Fft fft(log2);
        const std::vector<T> in = noise<T>(1 << log2, 2);
        const Bins<T> bins = forward<T>(fft, in), before = bins;
        std::vector<T> out = inverse<T>(fft, bins);
        CHECK(bins.re == before.re && bins.im == before.im);
        for (T& v : out) v /= static_cast<T>(2 * fft.size());
        CHECK_NEAR(largestDifference(out, in) / rms(in), 0, kTolerance<T>);
    }
}

template <class T, class Fft> void checkUnusable() {
    for (int log2 : {-1, 0, 1, 21, 64}) {
        Fft fft(log2);
        CHECK_EQ(fft.size(), 0);
        T in = 1, re = 5, im = 6, out = 7;
        fft.forward(&in, &re, &im);
        fft.inverse(&re, &im, &out);
        CHECK(re == 5 && im == 6 && out == 7);
    }
}

template <class T> void checkAgreement() {
    double worst = 0, worstBack = 0;
    for (int log2 = 2; log2 <= 20; ++log2) {
        RealFft<T> system(log2);
        PortableRealFft<T> own(log2);
        const int size = 1 << log2;
        const auto compare = [&](const std::vector<T>& in, bool againstRms) {
            const Bins<T> a = forward<T>(system, in), b = forward<T>(own, in);
            const double error = peakError(b, a);
            CHECK_NEAR(error, 0, kPeakTolerance<T>);
            if (againstRms) CHECK_NEAR(relativeError(b, a), 0, kTolerance<T>);
            const std::vector<T> backA = inverse<T>(system, a), backB = inverse<T>(own, a);
            const double back = largestDifference(backB, backA) / rms(backA);
            CHECK_NEAR(back, 0, kTolerance<T>);
            worst = std::max(worst, error);
            worstBack = std::max(worstBack, back);
        };
        compare(noise<T>(size, 3), true);
        compare(noise<T>(size, 4), true);
        const bool isShort = log2 <= 13;
        compare(music<T>(size), isShort);
        for (int bin : {1, size / 16 + 1, size / 7, size / 4, size / 3, size / 2 - 1}) {
            if (bin < 1) continue;
            compare(tone<T>(size, bin), isShort);
            compare(tone<T>(size, bin + 0.37), isShort);
        }
    }
    std::printf("RealFft and PortableRealFft, %s: forward within %.2g of the loudest bin, inverse within %.2g of the RMS\n",
                std::is_same_v<T, float> ? "float" : "double", worst, worstBack);
}

template <class T, class Fft> double microseconds(int log2) {
    Fft fft(log2);
    const std::vector<T> in = noise<T>(1 << log2, 5);
    Bins<T> out(fft.size());
    double best = 1e9;
    for (int i = 0; i < 20; ++i) {
        const auto start = std::chrono::steady_clock::now();
        fft.forward(in.data(), out.re.data(), out.im.data());
        best = std::min(best, std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - start).count());
    }
    return best;
}
}

#define BOTH(name, check)                                                                              \
    TEST(name##Float) { check<float, RealFft<float>>(); check<float, PortableRealFft<float>>(); }      \
    TEST(name##Double) { check<double, RealFft<double>>(); check<double, PortableRealFft<double>>(); }

BOTH(packing, checkPacking)
BOTH(definition, checkDefinition)
BOTH(roundTrip, checkRoundTrip)
BOTH(unusable, checkUnusable)
TEST(agreementFloat) { checkAgreement<float>(); }
TEST(agreementDouble) { checkAgreement<double>(); }

// Printed, not checked: a busy machine would fail any limit.
TEST(speed) {
    for (int log2 : {12, 14, 16})
        std::printf("2^%d float: RealFft %.0f us, PortableRealFft %.0f us\n", log2,
                    microseconds<float, RealFft<float>>(log2), microseconds<float, PortableRealFft<float>>(log2));
    CHECK(true);
}
