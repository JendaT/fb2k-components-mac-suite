#include "common/RealFftPortable.h"
#include <cmath>
#include <numbers>

// A real signal of n samples is transformed as n/2 complex ones, even samples real and odd ones imaginary, and the
// two interleaved spectra are then taken apart.
JL_BEGIN
namespace {
// exp(-2 pi i k / n), computed in double for float too: errors in the factors go straight into the result.
template <class T> void addFactor(std::vector<T>& re, std::vector<T>& im, int k, int n) {
    const double angle = 2.0 * std::numbers::pi * k / n;
    re.push_back(static_cast<T>(std::cos(angle)));
    im.push_back(static_cast<T>(-std::sin(angle)));
}
}

template <class T> PortableRealFft<T>::PortableRealFft(int log2Size) {
    if (log2Size < 2 || log2Size > 20) return;
    size_ = 1 << log2Size;
    const int half = size_ / 2;

    std::uint32_t reversed = 0;
    for (std::uint32_t i = 0; i < static_cast<std::uint32_t>(half); ++i) {
        if (i < reversed) swaps_.emplace_back(i, reversed);
        // Adds one to `reversed` from its top bit down.
        std::uint32_t bit = static_cast<std::uint32_t>(half) >> 1;
        while (reversed & bit) { reversed ^= bit; bit >>= 1; }
        reversed |= bit;
    }
    for (int span = 4; span < half; span *= 2)
        for (int k = 0; k < span; ++k) addFactor(stageRe_, stageIm_, k, 2 * span);
    for (int k = 0; k <= half / 2; ++k) addFactor(splitRe_, splitIm_, k, size_);
    workRe_.resize(static_cast<std::size_t>(half));
    workIm_.resize(static_cast<std::size_t>(half));
}

// The complex forward transform of size/2 elements in place, unscaled. With re and im exchanged it's the inverse.
template <class T> void PortableRealFft<T>::transform(T* re, T* im) const {
    const int count = size_ / 2;
    for (const auto& [a, b] : swaps_) {
        std::swap(re[a], re[b]);
        std::swap(im[a], im[b]);
    }
    if (count == 2) {
        const T r = re[1], i = im[1];
        re[1] = re[0] - r; im[1] = im[0] - i;
        re[0] += r;        im[0] += i;
        return;
    }
    // The first two passes in one: their factors are 1 and -i.
    for (int at = 0; at < count; at += 4) {
        T* r = re + at;
        T* i = im + at;
        const T r0 = r[0] + r[1], i0 = i[0] + i[1], r1 = r[0] - r[1], i1 = i[0] - i[1];
        const T r2 = r[2] + r[3], i2 = i[2] + i[3], r3 = r[2] - r[3], i3 = i[2] - i[3];
        r[0] = r0 + r2; i[0] = i0 + i2;
        r[2] = r0 - r2; i[2] = i0 - i2;
        r[1] = r1 + i3; i[1] = i1 - r3;
        r[3] = r1 - i3; i[3] = i1 + r3;
    }
    const T* wr = stageRe_.data();
    const T* wi = stageIm_.data();
    for (int span = 4; span < count; span *= 2) {
        for (int at = 0; at < count; at += 2 * span) {
            T* ar = re + at;
            T* ai = im + at;
            T* br = ar + span;
            T* bi = ai + span;
            for (int k = 0; k < span; ++k) {
                const T r = br[k] * wr[k] - bi[k] * wi[k];
                const T i = br[k] * wi[k] + bi[k] * wr[k];
                br[k] = ar[k] - r; bi[k] = ai[k] - i;
                ar[k] += r;        ai[k] += i;
            }
        }
        wr += span;
        wi += span;
    }
}

template <class T> void PortableRealFft<T>::forward(const T* in, T* re, T* im) const {
    const int half = size_ / 2;
    if (half == 0) return;
    for (int k = 0; k < half; ++k) {
        re[k] = in[2 * k];
        im[k] = in[2 * k + 1];
    }
    transform(re, im);

    const T r = re[0], i = im[0];
    re[0] = 2 * (r + i);
    im[0] = 2 * (r - i);
    // Bins k and half - k come from the same two elements; in the middle they are one, which both writes give alike.
    for (int k = 1; k <= half / 2; ++k) {
        const int m = half - k;
        const T evenRe = re[k] + re[m], evenIm = im[k] - im[m];
        const T oddRe = im[k] + im[m], oddIm = re[m] - re[k];
        const T turnedRe = oddRe * splitRe_[k] - oddIm * splitIm_[k];
        const T turnedIm = oddRe * splitIm_[k] + oddIm * splitRe_[k];
        re[k] = evenRe + turnedRe; im[k] = evenIm + turnedIm;
        re[m] = evenRe - turnedRe; im[m] = turnedIm - evenIm;
    }
}

template <class T> void PortableRealFft<T>::inverse(const T* re, const T* im, T* out) {
    const int half = size_ / 2;
    if (half == 0) return;
    workRe_[0] = re[0] + im[0];
    workIm_[0] = re[0] - im[0];
    for (int k = 1; k <= half / 2; ++k) {
        const int m = half - k;
        const T evenRe = re[k] + re[m], evenIm = im[k] - im[m];
        const T diffRe = re[k] - re[m], diffIm = im[k] + im[m];
        const T oddRe = diffRe * splitRe_[k] + diffIm * splitIm_[k];
        const T oddIm = diffIm * splitRe_[k] - diffRe * splitIm_[k];
        workRe_[k] = evenRe - oddIm; workIm_[k] = evenIm + oddRe;
        workRe_[m] = evenRe + oddIm; workIm_[m] = oddRe - evenIm;
    }
    transform(workIm_.data(), workRe_.data());
    for (int k = 0; k < half; ++k) {
        out[2 * k] = workRe_[k];
        out[2 * k + 1] = workIm_[k];
    }
}

template class PortableRealFft<float>;
template class PortableRealFft<double>;
JL_END
