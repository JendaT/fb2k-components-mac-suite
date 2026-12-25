//
//  FeatureAnalysis.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/fb2k/FeatureAnalysis.h"
#include <atomic>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {
std::atomic<const FeatureAnalysis*> g_analysis{nullptr};
}

const FeatureAnalysis* featureAnalysis() { return g_analysis.load(); }

void setFeatureAnalysis(const FeatureAnalysis* analysis) { g_analysis.store(analysis); }

JL_COMPONENT_END
