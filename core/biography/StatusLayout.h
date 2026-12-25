#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(biography)
// The three panels with a centred message: empty, loading, error. y up.
inline constexpr double kEmptyIconSide = 48;
inline constexpr double kSpinnerSide = 32;

// One below the other from the top, `gap` apart, each centred across and all of them centred down.
std::vector<Rect> centredStack(Size area, std::span<const Size> items, double gap);

double messageWidth(double width);                                 // where the lines of the empty and the loading panel wrap
struct PictureAndText { Rect picture, text; };
PictureAndText pictureAndText(Size area, double pictureSide, Size text);

double errorTextWidth(double width);                               // where the lines of the error panel wrap
struct ErrorLayout { Rect title; std::optional<Rect> detail; Rect button; };
ErrorLayout errorLayout(Size area, Size title, std::optional<Size> detail, Size button);
JL_COMPONENT_END
