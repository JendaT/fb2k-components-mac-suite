//
//  SimPlaylistViewDrawing.h
//  foo_simplaylist_mac
//
//  Copies of SimPlaylistView.mm's file-static drawing helpers that the style category files need (p6-design section
//  2.2). List keeps its own copies: taking them out of SimPlaylistView.mm would remove List lines, which phase 6's List
//  guard refuses (D182), so deduplicating waits until that guard is retired. A change to one copy belongs in the other.
//
//  Imported by the style files, and from W17 by SimPlaylistView.mm for the echo's colour alone (phase 6's List guard has
//  been retired since Y16). SDK-free, as the view is.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistAppearance.h"
#import "../../../../shared/UIStyles.h"

#include <cstdint>

namespace simplaylist::drawing {

// The echo's fill (p7-design D225, W17): the playing row's, simplaylist_ui::nowPlayingBackgroundColor(), at half its alpha. Local
// to SimPlaylist, as D225 has it: a colour in UIStyles.h would make every component a build target.
inline NSColor *echoBackgroundColor() {
    NSColor *playing = simplaylist_ui::nowPlayingBackgroundColor();
    return [playing colorWithAlphaComponent:playing.alphaComponent / 2];
}

// The echo's mark before the first column's text in List and the title in Rows, as the playing row's is "\u25B6 ".
inline NSString *echoMark() {
    return @"\u25B7 ";
}

// Decoration RGBA (0xRRGGBBAA from jl_decorator_api) to NSColor; 0 = nil. As SimPlaylistView.mm's colorFromRGBA.
inline NSColor *colorFromRGBA(uint32_t rgba) {
    if (rgba == 0) return nil;
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

}  // namespace simplaylist::drawing
