//
//  SpectrogramVdsp.cpp
//  foo_jl_spectrogram_mac
//

#include "SpectrogramVdsp.h"
#include <Accelerate/Accelerate.h>
#include <memory>

void spectrogramVdspLevels(const float* re, const float* im, float* db, int count) {
    const DSPSplitComplex bins = { const_cast<float*>(re), const_cast<float*>(im) };
    const vDSP_Length n = (vDSP_Length)count;
    const float eps = 1e-20f, ref = 1.0f;
    // Not straight into db: which bins vDSP takes one by one, and so rounds
    // differently, depends on where its output starts.
    const std::unique_ptr<float[]> power(new float[n]);
    vDSP_zvmags(&bins, 1, power.get(), 1, n);
    vDSP_vsadd(power.get(), 1, &eps, power.get(), 1, n);
    vDSP_vdbcon(power.get(), 1, &ref, db, 1, n, 0);
}
