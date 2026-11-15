//
//  SimPlaylistView+Styles.h
//  foo_simplaylist_mac
//
//  The view's display style state (p6-design section 2.2): a class extension, imported by SimPlaylistView.mm, whose
//  @implementation synthesizes it, and later by the style category files. Apart from the view's own extension, so List's
//  lines stay as they are. Rows' text cache and Grid's layout state join this as the commits that use them land.
//
//  SDK-free, as the view is: check_sdk_free compiles it through SimPlaylistView.mm.
//

#pragma once

#import "SimPlaylistView.h"
#include "../Core/DisplayStyle.h"

@interface SimPlaylistView ()
// From the settings the view takes, styled as the controller gives them (DisplayStyle.h's styledViewSettings). List until
// a style can draw. Change only through -applySettings:.
@property (nonatomic, assign) simplaylist::DisplayStyle displayStyle;
// grid_tile_size, 0 small to 2 large. Grid's alone, and taken whatever the style.
@property (nonatomic, assign) long gridTileSize;
@end
