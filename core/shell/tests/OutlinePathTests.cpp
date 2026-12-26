//
//  OutlinePathTests.cpp
//  foo_jl_shell
//

#include "OutlineCases.h"
#include "shell/OutlinePath.h"

using namespace jl;
using namespace jl::shell;

namespace {

/// "M" and so on, one letter for each segment.
std::string kinds(const Path& path) {
    std::string text;
    for (const PathSegment& s : path) text += "MLCZ"[static_cast<int>(s.kind)];
    return text;
}

OutlineVertex own(double x, double y, double radius) { return {x, y, radius, true}; }

}  // namespace

TEST(everyRecordedPanel) {
    const std::vector<shelltest::OutlineCase> all = shelltest::outlineCases(JL_FIXTURES "/outlines.txt");
    CHECK_EQ(all.size(), 12);
    for (const shelltest::OutlineCase& c : all) {
        const NotchedPanel panel = notchedPanel(c.size, c.radius, {c.leading, c.trailing}, c.scale);
        shelltest::checkPath(shelltest::mirrored(panel.fill, c.size.h), c.fill, c.text + ", fill");
        shelltest::checkPath(shelltest::mirrored(panel.hairline, c.size.h), c.hairline, c.text + ", hairline");
        CHECK_EQ(panel.hairlineWidth, 1 / c.scale);
    }
}

TEST(aRoundedRectangle) {
    // Four continuous corners, or arcs where the curves would meet: the longer run is 1.528665 radii.
    CHECK_EQ(kinds(outlinePath({own(0, 0, 10), own(100, 0, 10), own(100, 50, 10), own(0, 50, 10)})), "MLCCCLCCCLCCCLCCCZ");
    CHECK_EQ(kinds(outlinePath({own(0, 0, 10), own(100, 0, 10), own(100, 30, 10), own(0, 30, 10)})), "MLCLCLCCCLCCCZ");
    CHECK_EQ(kinds(outlinePath({own(0, 0, 10), own(100, 0, 10), own(100, 20, 10), own(0, 20, 10)})), "MLCLCLCLCZ");
    const Path path = outlinePath({own(0, 0, 10), own(100, 0, 10), own(100, 20, 10), own(0, 20, 10)});
    CHECK(path.front().a == (Point{0, 10}));
    CHECK(path[1].a == (Point{0, 10}));  // the edge between two arcs has no length, and is there
    CHECK(path[2].c == (Point{10, 0}));
}

TEST(curvesThatJustFitStay) {
    const double height = 2 * (8 * 1.528665);
    CHECK_EQ(kinds(outlinePath({own(0, 0, 8), own(100, 0, 8), own(100, height, 8), own(0, height, 8)})), "MLCCCLCCCLCCCLCCCZ");
}

TEST(aSharpCornerIsOnePoint) {
    const Path path = outlinePath({own(0, 0, 0), own(100, 0, 0), own(100, 50, 0), own(0, 50, 0)});
    CHECK_EQ(kinds(path), "MLLLLZ");
    CHECK(path[0].a == (Point{0, 50}));
    CHECK(path[3].a == (Point{100, 50}));
}

TEST(nothingToDraw) {
    CHECK(outlinePath({}).empty());
    CHECK(outlinePath({own(0, 0, 10), own(100, 0, 10)}).empty());
    const NotchedPanel panel = notchedPanel({0, 100}, 12, {{69, 23}, {}}, 2);
    CHECK(panel.fill.empty());
    CHECK(panel.hairline.empty());
    CHECK_EQ(panel.hairlineWidth, 0.5);
}
