//
//  BarPicture.h
//  core/levelmeter
//
//  The digital meter: level and loudness bars, scales, clip lights, readouts,
//  loudness figures and stereo strips.
//

#pragma once

#include "levelmeter/MeterDisplay.h"
#include "levelmeter/MeterLayout.h"
#include "levelmeter/Pen.h"

JL_COMPONENT_BEGIN(levelmeter)

// Where everything goes in a panel of this size.
meter_layout::Result barLayout(Size panel, const DisplaySettings &s);
void drawBars(const Pen &pen, const meter_layout::Result &layout, const DisplaySettings &s, const Snapshot &snap, Pass pass);

JL_COMPONENT_END
