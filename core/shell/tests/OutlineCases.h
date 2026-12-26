//
//  OutlineCases.h
//  foo_jl_shell
//
//  fixtures/outlines.txt: the paths of notched panels, recorded from the
//  shape layers that CoreGraphics filled. Points from the bottom left, as
//  the layers have them. The Mac's panel is held to the same file.
//

#pragma once

#include "common/Geometry.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include "shell/ShellGeometry.h"

#include <fstream>
#include <sstream>

namespace shelltest {

struct OutlineCase {
    std::string text;  // its first line
    jl::Size size;
    double radius = 0;
    jl::shell::Notch leading, trailing;
    double scale = 0;
    jl::Path fill, hairline;
};

inline int pointCount(jl::PathSegment::Kind kind) {
    using enum jl::PathSegment::Kind;
    return kind == Close ? 0 : kind == Cubic ? 3 : 1;
}

/// One line for each segment.
inline std::string pathText(const jl::Path& path) {
    std::string text;
    for (const jl::PathSegment& s : path) {
        text += "MLCZ"[static_cast<int>(s.kind)];
        const jl::Point points[] = {s.a, s.b, s.c};
        for (int i = 0; i < pointCount(s.kind); ++i) {
            for (const double v : {points[i].x, points[i].y}) text += " " + jl::num::fixed(std::abs(v) < 1e-10 ? 0 : v, 10);
        }
        text += "\n";
    }
    return text;
}

inline std::vector<OutlineCase> outlineCases(const std::string& file) {
    std::vector<OutlineCase> cases;
    jl::Path* path = nullptr;
    std::ifstream in(file, std::ios::binary);
    for (std::string line; std::getline(in, line);) {
        std::istringstream words(line);
        std::string word;
        words >> word;
        if (word == "panel") {
            OutlineCase c;
            c.text = line;
            words >> c.size.w >> c.size.h >> word >> c.radius >> word >> c.leading.width >> c.leading.depth >> word >>
                c.trailing.width >> c.trailing.depth >> word >> c.scale;
            CHECK(static_cast<bool>(words));
            cases.push_back(c);
        } else if (word == "fill") {
            path = &cases.back().fill;
        } else if (word == "hairline") {
            path = &cases.back().hairline;
        } else {
            const std::size_t kind = std::string("MLCZ").find(word);
            if (kind > 3 || !path) {
                CHECK_EQ(line, "a segment");
                return {};
            }
            jl::PathSegment s{static_cast<jl::PathSegment::Kind>(kind), {}, {}, {}};
            jl::Point* points[] = {&s.a, &s.b, &s.c};
            for (int i = 0; i < pointCount(s.kind); ++i) words >> points[i]->x >> points[i]->y;
            CHECK(static_cast<bool>(words));
            path->push_back(s);
        }
    }
    return cases;
}

/// The same path seen from the top left, or back.
inline jl::Path mirrored(jl::Path path, double height) {
    for (jl::PathSegment& s : path) {
        for (jl::Point* p : {&s.a, &s.b, &s.c}) p->y = height - p->y;
    }
    return path;
}

inline bool samePath(const jl::Path& a, const jl::Path& b) {
    if (a.size() != b.size()) return false;
    const auto close = [](jl::Point p, jl::Point q) { return std::abs(p.x - q.x) < 1e-9 && std::abs(p.y - q.y) < 1e-9; };
    for (std::size_t i = 0; i < a.size(); ++i) {
        const int points = pointCount(a[i].kind);
        if (a[i].kind != b[i].kind || (points > 0 && !close(a[i].a, b[i].a)) ||
            (points > 1 && !(close(a[i].b, b[i].b) && close(a[i].c, b[i].c)))) return false;
    }
    return true;
}

/// Compares, and shows both paths where they differ.
inline void checkPath(const jl::Path& got, const jl::Path& expected, const std::string& what) {
    const bool same = samePath(got, expected);
    CHECK_EQ(what + (same ? "" : "\n" + pathText(got)), what + (same ? "" : "\n" + pathText(expected)));
}

}  // namespace shelltest
