#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(biography)
// The three panels with a centred message: with a picture, a spinner or a button. y up.
inline constexpr double kEmptyIconSide = 48;
inline constexpr double kSpinnerSide = 32;

// One below the other from the top, `gap` apart, each centred across and all of them centred down.
std::vector<Rect> centredStack(Size area, std::span<const Size> items, double gap);

double messageWidth(double width);                                 // where the lines wrap
struct PictureAndText { Rect picture, text; };
PictureAndText pictureAndText(Size area, double pictureSide, Size text);

struct TextAndButton { Rect text, button; };
TextAndButton textAndButton(Size area, Size text, Size button);
JL_COMPONENT_END
