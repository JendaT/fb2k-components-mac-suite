//
//  ArtImage.h
//  foo_simplaylist_mac
//
//  A cover's pixels: sized, and encoded for the local store and back. AppKit only, and no SDK.
//
//  All of these run off main. Each returns nil if it can't, and never hands back more pixels than it
//  was asked for, which the byte budget relies on. A cover whose draw leaves nothing is one it can't.
//
//  A hit and a miss both show the decode of the same encoded bytes, so what's on screen doesn't depend
//  on where the cover came from.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/ArtStore.h"
#include "CoreNames.h"

namespace simplaylist::art {

// What the store holds of a cover, on its longer side. Nothing is decoded larger than this: a cover
// drawn larger is drawn up.
inline constexpr CGFloat kArtStorePixels = 512;

// The decoded image, for a panel drawing at this many pixels (ArtSize.h). Each side is capped on its
// own, so a cover that isn't square comes out stretched to the square every draw stretches it to anyway.
// Kept in shape, a 2:1 cover at 128 px would be 128 x 64, and the draw would blow its short side up.
// Nothing that keeps a cover's shape reads these images.
NSImage *artResize(NSImage *source, CGFloat maxSize);

// What's encoded for the store: at most kArtStorePixels on its longer side, in its own shape. A later
// reader could want that, and pixels stretched here couldn't be got back.
NSImage *artForStore(NSImage *source);

// JPEG at quality 0.9, or PNG if any pixel isn't opaque. nil on failure.
NSData *artEncode(NSImage *resized, ArtKind *kindOut);

// Whatever bytes an image file has, decoded, or nil. Lazily: the pixels aren't touched until a resize. So
// nil says they aren't an image, and an image here can still turn out not to render, as a file cut short does.
NSImage *artFromBytes(NSData *bytes);

// Encoded bytes to the image for a panel at this size, with the decode paid for here. nil if they
// can't be rendered. While album colours are wanted (ArtWash.h's washWanted), the image carries its cover's wash, unless
// its palette is invalid; otherwise none, and the decode is as before.
NSImage *artDecode(NSData *payload, CGFloat maxSize);

}  // namespace simplaylist::art
