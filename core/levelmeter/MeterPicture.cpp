//
//  MeterPicture.cpp
//  core/levelmeter
//

#include "levelmeter/MeterPicture.h"
#include "levelmeter/BarPicture.h"
#include "levelmeter/FacePicture.h"
#include <algorithm>
#include <initializer_list>

JL_COMPONENT_BEGIN(levelmeter)

using namespace meter_layout;

void MeterPicture::draw(Canvas &canvas, TextMeasurer &measurer, const Rect &bounds, const DisplaySettings &s,
                        const Snapshot &snap, Pass pass) {
    _bounds = bounds;
    _analog = s.style == MeterStyle::Analog;
    if (pass == Pass::Overlay && !_analog) return;  // the bars have nothing above them
    const Pen pen{ canvas, measurer };
    if ((pass == Pass::All || pass == Pass::Static) && (s.palette.background >> 24) != 0) pen.fill(bounds, ink(s.palette.background));
    if (_analog) return drawFaces(pen, bounds, s, snap, pass);
    _layout = barLayout({ bounds.w, bounds.h }, s);
    canvas.pushOffset({ bounds.x, bounds.y });
    drawBars(pen, _layout, s, snap, pass);
    canvas.pop();
}

HitArea MeterPicture::hitTest(Point p) const {
    if (_analog) return _bounds.contains(p) ? HitArea::Peaks : HitArea::None;
    const auto in = [&](std::initializer_list<Rect> parts) {
        return std::ranges::any_of(parts, [&](const Rect &r) { return !r.empty() && r.inset(-3, -3).contains(p); });
    };
    const Result &L = _layout;
    if (in({ L.stats, L.bar[BarM], L.bar[BarS], L.readout[BarM], L.readout[BarS] })) return HitArea::Loudness;
    if (in({ L.bar[BarL], L.bar[BarR], L.readout[BarL], L.readout[BarR], L.clip[0], L.clip[1], L.scale })) return HitArea::Peaks;
    return HitArea::None;
}

JL_COMPONENT_END
