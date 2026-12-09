//
//  IconGlyphs.h
//  foo_simplaylist_mac
//
//  The text glyph for each jl_icon_id (shared/jl_decorator_api.h), which List's decoration gutter and group badges draw.
//  Moved out of SimPlaylistView.mm unchanged (p9s-design S2) so other views can draw the same icons. Foundation only:
//  no SDK and no AppKit, so anything on the view's side of the boundary can import it.
//

#pragma once

#import <Foundation/Foundation.h>

#include <cstdint>

// Gutter glyphs for jl_icon_id values (index-aligned with the enum in
// jl_decorator_api.h; keep in sync when the enum grows).
inline NSString *glyphForIconId(uint32_t iconId) {
    static NSString *const glyphs[] = {
        @"",
        @"○",  // circle open
        @"◐",  // circle left half
        @"◑",  // circle right half
        @"●",  // circle filled
        @"⚠",  // warning
        @"✕",  // cross
        @"✓",  // check
        @"→",  // arrow
    };
    if (iconId >= sizeof(glyphs) / sizeof(glyphs[0])) return nil;
    return glyphs[iconId].length > 0 ? glyphs[iconId] : nil;
}
