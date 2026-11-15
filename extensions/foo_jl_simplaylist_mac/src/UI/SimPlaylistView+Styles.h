//
//  SimPlaylistView+Styles.h
//  foo_simplaylist_mac
//
//  The view's display style state (p6-design section 2.2): a class extension, imported by SimPlaylistView.mm, whose
//  @implementation synthesizes it, and later by the style category files. Apart from the view's own extension, so List's
//  lines stay as they are. Grid's layout state joins this as the commits that use it land.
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
// Rows' text by playlist index, as the data source's -playlistView:rowsTextForIndex: gives it: filled lazily by the
// Rows draw, never by List's. An NSCache with the column values' count limit (1000, made in commonInit), so it may drop
// a row at any time; -clearFormattedValuesCache empties it with the column values.
@property (nonatomic, strong) NSCache<NSNumber *, NSArray<NSString *> *> *rowsTextCache;
@end
