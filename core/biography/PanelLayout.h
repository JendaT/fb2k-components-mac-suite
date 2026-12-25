#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(biography)
// The panel with a biography, y up: pictures at the top, a bar with the credit and the tags at the bottom, the text between.
inline constexpr std::size_t kMaxTags = 10;                        // shown
inline constexpr double kTagRowHeight = 22;
inline constexpr double kBackRowHeight = 24;                       // above everything else, while there is a way back

double creditWidth(double width);                                  // where the lines of the credit wrap
double bottomBarHeight(std::optional<double> credit, bool tags);   // credit: the height of its text, if there is one

struct PanelLayout {
    Rect bottomBar, gallery;
    Rect text;                                                     // its height is negative if the panel is too low for the other two
    double lineWidth = 0;                                          // of the text, inside its margins
};
PanelLayout panelLayout(Size area, std::optional<double> credit, bool tags, double galleryHeight);

struct BackLayout { Rect button, rest; };                          // rest: for all the others
BackLayout backLayout(Size area, bool hasBack);

struct BottomBarLayout { std::optional<Rect> credit, tags; };
BottomBarLayout bottomBarLayout(Size bar, std::optional<double> credit, bool tags);
JL_COMPONENT_END
