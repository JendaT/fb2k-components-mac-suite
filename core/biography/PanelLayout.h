#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(biography)
// The panel with a biography, y up: pictures at the top, a bar with the source and the tags at the bottom, the text between.
inline constexpr std::size_t kMaxTags = 10;                        // shown
inline constexpr double kTagRowHeight = 22;

double bottomBarHeight(bool source, bool tags);

struct PanelLayout {
    Rect bottomBar, gallery;
    Rect text;                                                     // its height is negative if the panel is too low for the other two
    double lineWidth = 0;                                          // of the text, inside its margins
};
PanelLayout panelLayout(Size area, bool source, bool tags, double galleryHeight);

struct BottomBarLayout { std::optional<Rect> source, tags; };
BottomBarLayout bottomBarLayout(Size bar, std::optional<double> sourceHeight, bool tags);   // sourceHeight: of its text, if there is a source
JL_COMPONENT_END
