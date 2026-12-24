//
//  SpectrogramVdsp.h
//  foo_jl_spectrogram_mac
//
//  Accelerate's loops for SpectrogramEngine::binLevels: faster, and the last
//  bits of the levels stay those of the vDSP functions.
//

#pragma once

void spectrogramVdspLevels(const float* re, const float* im, float* db, int count);
