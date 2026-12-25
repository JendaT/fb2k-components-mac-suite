//
//  Pen.cpp
//  core/levelmeter
//

#include "levelmeter/Pen.h"
#include <algorithm>

JL_COMPONENT_BEGIN(levelmeter)

Paint ink(uint32_t argb, double alpha) { return { themeColour({ argb }), alpha }; }

Colour inkColour(uint32_t argb, double alpha) {
    Colour c = themeColour({ argb });
    c.value.a *= alpha;
    return c;
}

void Pen::fillRounded(const Rect &r, double radius, const Paint &p, const Shadow *shadow) const {
    canvas.fill(Shape::rounded(r, std::min({ radius, r.w / 2.0, r.h / 2.0 })), p, shadow);
}

void Pen::text(std::string_view s, const Rect &box, Font font, const Paint &p, Align align) const {
    if (box.w <= 0 || s.empty()) return;
    TextMetrics m = measurer.measure(s, font);
    if (m.width > box.w && m.width > 0) {
        font.shrunkFrom = font.size;
        font.size = std::max(6.0, font.size * box.w / m.width);
        m = measurer.measure(s, font);
    }
    double x = box.x;
    if (align == Align::Centre) x += (box.w - m.width) / 2.0;
    else if (align == Align::Right) x += box.w - m.width;
    canvas.text(s, { x, box.y + (box.h - m.height) / 2.0 }, font, p);
}

JL_COMPONENT_END
