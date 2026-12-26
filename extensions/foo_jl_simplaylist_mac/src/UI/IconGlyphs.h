//
//  IconGlyphs.h
//  foo_simplaylist_mac
//
//  The text glyph for each jl_icon_id (shared/jl_decorator_api.h), which List's decoration gutter and group badges draw.
//  Moved out of SimPlaylistView.mm unchanged (p9s-design S2) so other views can draw the same icons. The table is
//  core/simplaylist/IconGlyphs.h's. Foundation only: no SDK and no AppKit, so anything on the view's side of the boundary
//  can import it.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/IconGlyphs.h"

// nil for no icon, and for one this build doesn't know.
inline NSString *glyphForIconId(uint32_t iconId) {
    const char *glyph = jl::simplaylist::iconGlyph(iconId);
    return glyph ? @(glyph) : nil;
}
