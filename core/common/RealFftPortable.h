#pragma once
#include "common/Base.h"
JL_BEGIN
// RealFft without a system library, with the same contract. Use RealFft: this one is visible so that tests can compare the two.
template <class T> class PortableRealFft {                         // float and double
public:
    explicit PortableRealFft(int log2Size);
    int size() const { return size_; }
    void forward(const T* in, T* re, T* im) const;
    void inverse(const T* re, const T* im, T* out);
private:
    void transform(T* re, T* im) const;

    int size_ = 0;
    std::vector<std::pair<std::uint32_t, std::uint32_t>> swaps_;   // bit reversal of size/2 elements
    std::vector<T> stageRe_, stageIm_;                             // the factors of each pass in sequence, from the third pass on
    std::vector<T> splitRe_, splitIm_;                             // exp(-2 pi i k / size) for k up to size/4
    std::vector<T> workRe_, workIm_;
};
JL_END
