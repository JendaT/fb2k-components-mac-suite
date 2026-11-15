//
//  SimPlaylistView+Styles.h
//  foo_simplaylist_mac
//
//  The view's display style state (p6-design section 2.2): a class extension, imported by SimPlaylistView.mm, whose
//  @implementation synthesizes it, and by the style category files. Apart from the view's own extension, so List's
//  lines stay as they are. Grid's layout state joins this as the commits that use it land.
//
//  And each style's entry points, the methods SimPlaylistView.mm's one-line guards call (p6-design section 2.2's
//  dispatch table): a named category per style, implemented in its own file (SimPlaylistView+Rows.mm). Every target
//  that links SimPlaylistView.mm links those files too: a missing one compiles and links, then fails at run time with
//  an unrecognized selector the first time its style draws.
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

// Rows (p6-design Y6, section 2.3), in SimPlaylistView+Rows.mm: what List's methods hand over to while displayStyle is
// Rows. Rows has no geometry of its own: the layout model has Rows' metrics (DisplayStyle.h's styledViewSettings) and
// the styled derive's rows, so row mapping, hit testing, keys, selection and drops are List's.
@interface SimPlaylistView (Rows)
// -drawSparseModelInRect:'s draw: the rows the rect meets, each with its group's cover, title over artist and length.
- (void)rows_drawModelInRect:(NSRect)dirtyRect;
// -prepareArtForDraw's plan: the groups in view and a screen each way, with no group column to gate it.
- (void)rows_prepareArtForDraw;
// -artColumnRectInView and -markArtColumnOutsideView over the covers' cell column: ArtColumnMarks.h's functions with a
// column rowsArtSide + 2 x kArtColumnGap wide. Empty and nothing marked for an ungrouped playlist, which has no covers.
- (NSRect)rows_artColumnRectInView;
- (void)rows_markArtColumnOutsideView;
#if SIMPLAYLIST_PROBE
// The probe's answers in Rows (Y7; SimPlaylistView.h's OpenPathProbe category says what each is for): the cell of each
// detected group's first track row at or below the view's top, and a drawn cover's cell across its row's full height.
- (void)rows_probeEachArtRectInView:(void (NS_NOESCAPE ^)(NSInteger group, NSRect rect))visit;
- (NSRect)rows_probeShownRectOfDrawnArt:(NSRect)rect;
#endif
@end
