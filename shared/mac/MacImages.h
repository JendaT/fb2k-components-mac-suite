#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include "common/Drawing.h"
// What ImageCodec leaves out: the way between Image and CGImage, for views that show one, and an exact size.
JL_BEGIN
CGImageRef newCGImage(const Image& image) CF_RETURNS_RETAINED;     // sRGB, shares the pixels. nullptr if the sizes don't fit together
// Converted to sRGB and stretched to w x h with high interpolation, over nothing. SimPlaylist scales its covers in this way, each
// side on its own. Not for one of 0 pixels: that gives an empty Image.
Image drawn(CGImageRef image, int w, int h);
Image drawn(CGImageRef image);                                     // in its own size, pixel by pixel
bool isClear(const Image& image);                                  // every pixel wholly transparent, as when a file was cut off before its picture
bool isOpaque(const Image& image);
JL_END
