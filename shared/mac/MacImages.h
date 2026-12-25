#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include "common/ArtPalette.h"
// What ImageCodec leaves out, for native views and stores: an Image has only sRGB's colours, these pictures keep their own.
JL_BEGIN
CGImageRef newCGImage(const Image& image) CF_RETURNS_RETAINED;     // sRGB, shares the pixels. nullptr if the sizes don't fit together
// The picture that ImageCodec::decode converts, in its own colour space and depth. nullptr if it can't be decoded.
CGImageRef newDecoded(ByteView file, int maxSide) CF_RETURNS_RETAINED;
// The picture as NSImage has it, for SimPlaylist's covers: upright, every pixel the file has, its resolution ignored. Of several in
// one file the largest, where NSImage draws the one that fits the place. nullptr if there is none.
CGImageRef newPixels(ByteView file) CF_RETURNS_RETAINED;
// Stretched to w x h with high interpolation, each side on its own. With newPixels and NSColorSpace.genericRGBColorSpace these are the
// bytes that SimPlaylist's art store has always got. nullptr if nothing was drawn, as when a file was cut off before its picture.
CGImageRef newDrawn(CGImageRef image, int w, int h, CGColorSpaceRef space) CF_RETURNS_RETAINED;
// The same in sRGB. Not for one of 0 pixels: that gives an empty Image.
Image drawn(CGImageRef image, int w, int h);
Image drawn(CGImageRef image);                                     // in its own size, pixel by pixel
palette::Palette paletteFromImage(CGImageRef image);                // of a cover, drawn at 32 x 32. nullptr gives the invalid one
bool isClear(const Image& image);                                  // every pixel wholly transparent, as when a file was cut off before its picture
bool isOpaque(const Image& image);
JL_END
