//
//  FacePicture.h
//  core/levelmeter
//
//  The analog meter: one or two moving-coil faces.
//

#pragma once

#include "levelmeter/MeterDisplay.h"
#include "levelmeter/Pen.h"

JL_COMPONENT_BEGIN(levelmeter)

void drawFaces(const Pen &pen, const Rect &panel, const DisplaySettings &s, const Snapshot &snap, Pass pass);

JL_COMPONENT_END
