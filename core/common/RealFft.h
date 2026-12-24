#pragma once
#include "common/Base.h"
JL_BEGIN
// The contract is vDSP_fft_zrip's: forward gives twice the DFT, bin 0 holds DC in real and Nyquist in imaginary, inverse is unscaled.
// So inverse(forward(x)) is 2 * size() * x. Buffers must not overlap. One object serves one thread at a time.
template <class T> class RealFft {                                 // float and double
public:
    explicit RealFft(int log2Size); ~RealFft();                    // 2 to 20
    RealFft(const RealFft&) = delete; RealFft& operator=(const RealFft&) = delete;
    int size() const;                                              // 0 if it can't be used; the transforms then write nothing
    void forward(const T* in, T* re, T* im);                       // size/2 bins
    void inverse(const T* re, const T* im, T* out);
private:
    struct Impl; std::unique_ptr<Impl> impl_;                      // vDSP on the Mac, PortableRealFft elsewhere
};
JL_END
