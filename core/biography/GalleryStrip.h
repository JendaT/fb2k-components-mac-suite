#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(biography)
// The row of thumbnails above a biography. y up.
inline constexpr std::size_t kSkeletonCount = 3;                   // placeholders while the list of images loads

double stripHeight(bool loading, std::size_t images);              // 0 without images
std::vector<Rect> stripItems(double height, std::size_t count);
Size stripContentSize(Size strip, std::size_t count);              // at least the strip itself
bool loadsThumbnail(const Rect& item, const Rect& visible);        // in sight, or up to two thumbnails away
Rect thumbnailCrop(Size image, Size item);                         // the part of the image that fills the item
Rect placeholderIcon(Size item);
bool isClick(Point pressed, Point released);                       // and not a drag
JL_COMPONENT_END
