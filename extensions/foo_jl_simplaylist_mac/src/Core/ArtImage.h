//
//  ArtImage.h
//  foo_simplaylist_mac
//
//  A cover's pixels: sized, and encoded for the local store and back, at the sizes core/simplaylist/ArtImageRules.h gives.
//  AppKit only, and no SDK.
//
//  All of these run off main. Each returns nil if it can't, and never hands back more pixels than it
//  was asked for, which the byte budget relies on. A cover whose draw leaves nothing is one it can't.
//
//  A hit and a miss both show the decode of the same encoded bytes, so what's on screen doesn't depend
//  on where the cover came from.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/ArtImageRules.h"
#include "CoreNames.h"

namespace simplaylist::art {

// The decoded image, for a panel drawing at this many pixels (ArtSize.h), at artSizeForPanel: each side is capped on its
// own.
NSImage *artResize(NSImage *source, CGFloat maxSize);

// What's encoded for the store, at artSizeForStore: in the cover's own shape.
NSImage *artForStore(NSImage *source);

// JPEG at quality 0.9, or PNG if any pixel isn't opaque. nil on failure.
NSData *artEncode(NSImage *resized, ArtKind *kindOut);

// Whatever bytes an image file has, decoded, or nil. Lazily: the pixels aren't touched until a resize. So
// nil says they aren't an image, and an image here can still turn out not to render, as a file cut short does. nil too, with
// tooLarge set, for one of more than kArtMaxSourcePixels by its headers.
NSImage *artFromBytes(NSData *bytes, bool *tooLarge = nullptr);

// Encoded bytes to the image for a panel at this size, with the decode paid for here. nil if they
// can't be rendered. While album colours are wanted (ArtWash.h's washWanted), the image carries its cover's wash, unless
// its palette is invalid; otherwise none, and the decode is as before.
NSImage *artDecode(NSData *payload, CGFloat maxSize);

}  // namespace simplaylist::art
