//
//  MaskPathsTests.cpp
//  foo_wave_seekbar_mac
//
//  The mask shapes as points: runs cover every column once and meet at the
//  same height, and their areas add up to the outline's. What CoreGraphics
//  makes of them is tested in the Mac component.
//

#include "TestSupport.h"
#include "wave_seekbar/MaskPaths.h"

#include <cmath>
#include <vector>

using namespace jl::wave_seekbar::masks;

namespace {

struct Point { double x, y; };

struct Recorder {
    std::vector<Point> part;
    std::vector<std::vector<Point>> parts;
    double area = 0.0;      // of all parts
    int fills = 0;
    void moveTo(double x, double y) { part = { { x, y } }; }
    void lineTo(double x, double y) { part.push_back({ x, y }); }
    void close() {
        double sum = 0.0;
        for (size_t i = 0; i < part.size(); ++i) {
            const Point& a = part[i];
            const Point& b = part[(i + 1) % part.size()];
            sum += a.x * b.y - b.x * a.y;
        }
        area += std::fabs(sum) / 2.0;
        parts.push_back(part);
    }
    void fill() { ++fills; }
};

std::vector<float> outline(size_t columns, int seed) {
    std::vector<float> v(columns);
    for (size_t c = 0; c < columns; ++c) v[c] = (float)((c * 37 + (size_t)seed * 11) % 64) / 64.0f;
    return v;
}

// Straight between column centres, level at the ends
double integral(const std::vector<float>& v) {
    double sum = (v.front() + v.back()) * 0.5;
    for (size_t c = 1; c < v.size(); ++c) sum += (v[c - 1] + v[c]) * 0.5;
    return sum;
}

void testHalfShapes() {
    TEST_CASE("half shapes");
    for (size_t columns : { (size_t)1, (size_t)31, (size_t)32, (size_t)33, (size_t)100 }) {
        const std::vector<float> v = outline(columns, 1);
        Recorder up, down;
        fillInRuns(up, columns, [&](size_t c0, size_t c1) { addHalfShape(up, v, c0, c1, 20.0, 10.0, 1.0); });
        fillInRuns(down, columns, [&](size_t c0, size_t c1) { addHalfShape(down, v, c0, c1, 20.0, 10.0, -1.0); });
        CHECK(up.fills == (int)((columns + kFillChunk - 1) / kFillChunk), "one fill for each run");
        CHECK(up.parts.size() == (size_t)up.fills, "of one shape");
        CHECK_NEAR(up.area, integral(v) * 10.0, 1e-4, "the area under the outline");
        CHECK_NEAR(down.area, up.area, 1e-9, "the same downwards");
        CHECK(up.parts.front()[0].x == 0.0 && up.parts.back().back().x == (double)columns, "from edge to edge");
        bool meet = true;
        for (size_t i = 1; i < up.parts.size(); ++i) {
            const std::vector<Point>& a = up.parts[i - 1];
            const std::vector<Point>& b = up.parts[i];
            meet = meet && a[a.size() - 2].x == b[1].x && a[a.size() - 2].y == b[1].y;
        }
        CHECK(meet, "runs meet at the same height");
        CHECK(up.parts[0][2].x == 0.5 && up.parts[0][2].y == 20.0 + (double)v[0] * 10.0, "a vertex at the column's centre");
        CHECK(down.parts[0][2].y == 20.0 - (double)v[0] * 10.0, "mirrored");
    }
}

void testBands() {
    TEST_CASE("bands");
    const size_t columns = 70;
    const std::vector<float> top = outline(columns, 3);
    std::vector<float> bottom = outline(columns, 5);
    for (float& v : bottom) v = -v;
    Recorder r;
    fillInRuns(r, columns, [&](size_t c0, size_t c1) { addBand(r, top, bottom, c0, c1, 40.0, 30.0); });
    CHECK(r.fills == 3 && r.parts.size() == 3, "three runs");
    CHECK_NEAR(r.area, (integral(top) - integral(bottom)) * 30.0, 1e-3, "the area between the outlines");
    CHECK(r.parts[0].size() == 2 * kFillChunk + 4, "a vertex for each column and edge, above and below");
}

void testNothing() {
    TEST_CASE("nothing to add");
    Recorder r;
    const std::vector<float> v = outline(8, 1);
    fillInRuns(r, 0, [&](size_t, size_t) { r.moveTo(0.0, 0.0); });
    addHalfShape(r, v, 0, 9, 0.0, 1.0, 1.0);
    addHalfShape(r, v, 4, 4, 0.0, 1.0, 1.0);
    addBand(r, v, outline(7, 1), 0, 8, 0.0, 1.0);
    CHECK(r.part.empty() && r.parts.empty() && r.fills == 0, "no columns, or more than there are");
}

} // namespace

int main() {
    testHalfShapes();
    testBands();
    testNothing();
    return testsupport::summarize("MaskPathsTests");
}
