//
//  SimPlaylistHeaderBar.h
//  foo_simplaylist_mac
//
//  Column header bar with resize and reorder support: draws what core/simplaylist/HeaderBarModel.h plans, and passes the
//  mouse to it.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"

NS_ASSUME_NONNULL_BEGIN

namespace jl::simplaylist { struct HeaderPlan; }

// The header by core's plan (core/simplaylist/HeaderBarModel.h), into the flipped view whose bounds these are.
void SimPlaylistDrawHeader(const jl::simplaylist::HeaderPlan &plan, NSRect bounds, fb2k_ui::SizeVariant size,
                           fb2k_ui::AccentMode accent, BOOL glass, BOOL finish);
// The sort's mark as the header draws it.
NSImage *_Nullable SimPlaylistSortChevron(BOOL descending);

@class ColumnDefinition;
@protocol SimPlaylistHeaderBarDelegate;

@interface SimPlaylistHeaderBar : NSView

@property (nonatomic, weak, nullable) id<SimPlaylistHeaderBarDelegate> delegate;
@property (nonatomic, strong) NSArray<ColumnDefinition *> *columns;
@property (nonatomic, assign) CGFloat groupColumnWidth;
// Width of the decorator icon gutter between the group column and the first
// content column (0 unless a row decorator provider exists). Keeps header
// cells aligned with the shifted content columns in SimPlaylistView.
@property (nonatomic, assign) CGFloat decorationGutterWidth;
// A column whose right edge has no resize handle, so no resize cursor and no resize drag; -1, the default, for none.
// The fill column in a panel that fills its width: its shown width isn't the stored one.
@property (nonatomic, assign) NSInteger lockedColumnIndex;

// A column's key for the header sort's mark and chevron (P9-7): its identifier, or for a column with none "name:" and its
// name, so an id-less column can carry the mark too.
+ (NSString *)sortKeyForColumn:(ColumnDefinition *)column;

// The panel's header sort (p9-design P9-7, P9-D14): the column whose cell shows the chevron, by its sort key above, nil
// for none, and which way it points: chevron.up ascending, chevron.down descending. With none every cell draws as before.
// Kept across a change of columns: a column with that key shows it wherever it is.
@property (nonatomic, copy, nullable) NSString *sortIndicatorIdentifier;
@property (nonatomic, assign) BOOL sortIndicatorDescending;

// Style settings (set by controller based on config)
@property (nonatomic, assign) fb2k_ui::SizeVariant headerSize;
@property (nonatomic, assign) fb2k_ui::AccentMode accentMode;
@property (nonatomic, assign) BOOL glassBackground;
@property (nonatomic, assign) BOOL glassFinish;

// Sync horizontal scroll with main view
- (void)setScrollOffset:(CGFloat)offset;

// A column's cell in the bar's own coordinates, as it draws it now, the bar's height high; NSZeroRect for no such column.
- (NSRect)rectOfColumn:(NSInteger)columnIndex;

@end

@protocol SimPlaylistHeaderBarDelegate <NSObject>

@optional
// Column resize - called during drag. The bar only asks: the delegate writes the
// width, here and for the group column.
- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeColumn:(NSInteger)columnIndex toWidth:(CGFloat)newWidth;

// Column resize finished. The gesture is over by then: the columns may be set from here.
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex;

// Group column (album art) resize
- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth;
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth;

// Column reorder
- (void)headerBar:(SimPlaylistHeaderBar *)bar didReorderColumnFrom:(NSInteger)fromIndex to:(NSInteger)toIndex;

// A click on a column's cell (p9-design P9-7): a press and release on the same column, the release a single click
// (clickCount 1, so a double click sends one), with the pointer never 4 points or more from where it went down. Not after
// a resize, a column drag that moved it, a drag that came back to its column, nor a Ctrl-click, which is the menu.
- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex;

// Right-click context menu for column configuration: the column under the click, or
// -1 for none.
- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuForColumn:(NSInteger)columnIndex atScreenPoint:(NSPoint)screenPoint;

@end

NS_ASSUME_NONNULL_END
