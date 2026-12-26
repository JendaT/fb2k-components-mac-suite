//
//  TrustedGrid.h
//  foo_wave_seekbar_mac
//
//  BPM Analyzer's grid of a track as the mixer uses it: trustedGrid() of it
//  (PhraseMarkers.h).
//

#pragma once

#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/PhraseMarkers.h"

#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

struct TrustedGrid final : MixerGrid {
    explicit TrustedGrid(const PhraseGrid &stored) : grid(trustedGrid(stored)) {}

    GridAt at(double seconds, bool follow) const override { return gridAt(grid, seconds, follow); }
    std::vector<double> beats(double duration, bool follow) const override { return beatTimes(grid, duration, follow); }
    std::vector<double> phraseStarts(bool follow) const override { return loopPhraseStarts(grid, 16, follow); }

    const PhraseGrid grid;
};

JL_COMPONENT_END
