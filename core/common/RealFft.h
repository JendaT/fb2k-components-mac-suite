#pragma once
#include "common/Base.h"
JL_BEGIN
// The contract is vDSP_fft_zrip's: forward gives twice the DFT, bin 0 holds DC in real and Nyquist in imaginary, inverse is unscaled.
template <class T> class RealFft {                                 // float and double
public:
    explicit RealFft(int log2Size); ~RealFft();
    RealFft(const RealFft&) = delete; RealFft& operator=(const RealFft&) = delete;
    int size() const;
    void forward(const T* in, T* re, T* im);                       // size/2 bins
    void inverse(const T* re, const T* im, T* out);
private:
    struct Impl; std::unique_ptr<Impl> impl_;                      // vDSP on the Mac, our own radix-2 split transform elsewhere
};
JL_END
