//
//  MeterPicture.h
//  core/levelmeter
//
//  The picture of a panel, for any platform's canvas. Coordinates are points
//  from the top left; y grows downward.
//

#pragma once

#include "common/Drawing.h"
#include "levelmeter/MeterDisplay.h"
#include "levelmeter/MeterLayout.h"

JL_COMPONENT_BEGIN(levelmeter)

class MeterPicture {
public:
    void draw(Canvas &canvas, TextMeasurer &measurer, const Rect &bounds, const DisplaySettings &s, const Snapshot &snap,
              Pass pass = Pass::All);

    // What a click at `p` would reset (as it was drawn last).
    HitArea hitTest(Point p) const;

private:
    meter_layout::Result _layout;
    bool _analog = false;
    Rect _bounds;
};

JL_COMPONENT_END
