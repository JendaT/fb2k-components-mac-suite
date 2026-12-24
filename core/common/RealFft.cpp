#include "common/RealFft.h"
#if defined(__APPLE__)
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <type_traits>
// Every component compiles this file, and most of their projects don't name the framework.
__asm__(".linker_option \"-framework\", \"Accelerate\"");
#else
#include "common/RealFftPortable.h"
#endif

JL_BEGIN
#if defined(__APPLE__)
namespace {
constexpr FFTDirection kForward = kFFTDirection_Forward, kInverse = kFFTDirection_Inverse;

FFTSetup makeSetup(float, vDSP_Length log2) { return vDSP_create_fftsetup(log2, kFFTRadix2); }
FFTSetupD makeSetup(double, vDSP_Length log2) { return vDSP_create_fftsetupD(log2, kFFTRadix2); }
void freeSetup(FFTSetup s) { vDSP_destroy_fftsetup(s); }
void freeSetup(FFTSetupD s) { vDSP_destroy_fftsetupD(s); }

void run(FFTSetup s, float* re, float* im, vDSP_Length log2, FFTDirection direction) {
    const DSPSplitComplex split{re, im};
    vDSP_fft_zrip(s, &split, 1, log2, direction);
}
void run(FFTSetupD s, double* re, double* im, vDSP_Length log2, FFTDirection direction) {
    const DSPDoubleSplitComplex split{re, im};
    vDSP_fft_zripD(s, &split, 1, log2, direction);
}
void unzip(const float* in, float* re, float* im, vDSP_Length half) {
    const DSPSplitComplex split{re, im};
    vDSP_ctoz(reinterpret_cast<const DSPComplex*>(in), 2, &split, 1, half);
}
void unzip(const double* in, double* re, double* im, vDSP_Length half) {
    const DSPDoubleSplitComplex split{re, im};
    vDSP_ctozD(reinterpret_cast<const DSPDoubleComplex*>(in), 2, &split, 1, half);
}
void zip(float* re, float* im, float* out, vDSP_Length half) {
    const DSPSplitComplex split{re, im};
    vDSP_ztoc(&split, 1, reinterpret_cast<DSPComplex*>(out), 2, half);
}
void zip(double* re, double* im, double* out, vDSP_Length half) {
    const DSPDoubleSplitComplex split{re, im};
    vDSP_ztocD(&split, 1, reinterpret_cast<DSPDoubleComplex*>(out), 2, half);
}
}

template <class T> struct RealFft<T>::Impl {
    explicit Impl(int log2Size) {
        if (log2Size < 2 || log2Size > 20) return;
        log2 = static_cast<vDSP_Length>(log2Size);
        setup = makeSetup(T(), log2);
        if (!setup) return;
        size = 1 << log2Size;
        const std::size_t blocks = (half() + kBlock - 1) / kBlock;
        re_.resize(blocks);
        im_.resize(blocks);
        workRe = re_.data()->values;
        workIm = im_.data()->values;
    }
    ~Impl() { freeSetup(setup); }
    Impl(const Impl&) = delete;
    Impl& operator=(const Impl&) = delete;

    std::size_t half() const { return static_cast<std::size_t>(size) / 2; }
    void forward(const T* in, T* re, T* im) {
        unzip(in, workRe, workIm, half());
        run(setup, workRe, workIm, log2, kForward);
        std::copy_n(workRe, half(), re);
        std::copy_n(workIm, half(), im);
    }
    void inverse(const T* re, const T* im, T* out) {
        std::copy_n(re, half(), workRe);
        std::copy_n(im, half(), workIm);
        run(setup, workRe, workIm, log2, kInverse);
        zip(workRe, workIm, out, half());
    }

    std::conditional_t<std::is_same_v<T, float>, FFTSetup, FFTSetupD> setup = nullptr;
    vDSP_Length log2 = 0;
    int size = 0;
    // The last bits of vDSP's result depend on whether its buffers start on a multiple of 64 bytes. These always do, so
    // equal input gives equal output wherever the caller's buffers lie.
    static constexpr std::size_t kBlock = 64 / sizeof(T);
    struct alignas(64) Block { T values[kBlock]; };
    std::vector<Block> re_, im_;
    T* workRe = nullptr;
    T* workIm = nullptr;
};
#else
template <class T> struct RealFft<T>::Impl {
    explicit Impl(int log2Size) : fft(log2Size), size(fft.size()) {}
    void forward(const T* in, T* re, T* im) { fft.forward(in, re, im); }
    void inverse(const T* re, const T* im, T* out) { fft.inverse(re, im, out); }

    PortableRealFft<T> fft;
    int size;
};
#endif

template <class T> RealFft<T>::RealFft(int log2Size) : impl_(std::make_unique<Impl>(log2Size)) {}
template <class T> RealFft<T>::~RealFft() = default;
template <class T> int RealFft<T>::size() const { return impl_->size; }
template <class T> void RealFft<T>::forward(const T* in, T* re, T* im) {
    if (impl_->size) impl_->forward(in, re, im);
}
template <class T> void RealFft<T>::inverse(const T* re, const T* im, T* out) {
    if (impl_->size) impl_->inverse(re, im, out);
}

template class RealFft<float>;
template class RealFft<double>;
JL_END
