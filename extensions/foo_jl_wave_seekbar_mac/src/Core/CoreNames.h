//
//  CoreNames.h
//  foo_wave_seekbar_mac
//
//  The names of core/wave_seekbar as the Mac code uses them.
//

#pragma once

#include "wave_seekbar/BeatJump.h"
#include "wave_seekbar/CachePolicy.h"
#include "wave_seekbar/ColumnAggregator.h"
#include "wave_seekbar/CursorFx.h"
#include "wave_seekbar/GradientBandTable.h"
#include "wave_seekbar/LayeredShape.h"
#include "wave_seekbar/LoopEngine.h"
#include "wave_seekbar/MaskPaths.h"
#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/OverlayText.h"
#include "wave_seekbar/PhraseMarkers.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/SimpleShape.h"
#include "wave_seekbar/SlotPresentation.h"
#include "wave_seekbar/ThemeTokens.h"
#include "wave_seekbar/TrackAnalyzer.h"
#include "wave_seekbar/TrustedGrid.h"
#include "wave_seekbar/WaveformColorMap.h"
#include "wave_seekbar/WaveformData.h"
#include "wave_seekbar/WaveformGeometry.h"
#include "wave_seekbar/ZoomRange.h"

namespace waveseek {
using namespace jl::wave_seekbar;
namespace fx { using namespace jl::wave_seekbar::fx; }     // CursorEffectPainter.h adds to it
}
using jl::wave_seekbar::LoudnessSummary;
using jl::wave_seekbar::WaveformData;
using jl::wave_seekbar::WaveformDetail;
