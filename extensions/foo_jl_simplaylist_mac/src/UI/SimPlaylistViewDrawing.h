//
//  SimPlaylistViewDrawing.h
//  foo_simplaylist_mac
//
//  Copies of SimPlaylistView.mm's file-static drawing helpers that the style category files need (p6-design section
//  2.2). List keeps its own copies: taking them out of SimPlaylistView.mm would remove List lines, which phase 6's List
//  guard refuses (D182), so deduplicating waits until that guard is retired. A change to one copy belongs in the other.
//
//  Imported by the style files only, never by SimPlaylistView.mm. SDK-free, as the view is.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <cstdint>

namespace simplaylist::drawing {

// Decoration RGBA (0xRRGGBBAA from jl_decorator_api) to NSColor; 0 = nil. As SimPlaylistView.mm's colorFromRGBA.
inline NSColor *colorFromRGBA(uint32_t rgba) {
    if (rgba == 0) return nil;
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

}  // namespace simplaylist::drawing
