//
//  ColumnFitter.h
//  foo_simplaylist_mac
//
//  Fits a panel's columns to its width, and gives the header and the view the list they draw.
//
//  No foobar2000 SDK and no AppKit, so the invariants are unit-tested (Tests/ColumnFitterTests.mm).
//
//  Two lists. The stored one is the layout's own objects, which scripts, persistence, reorder, remove and the
//  chooser go by. The display one is what the header and the view draw. In classic (forceFill NO) the display
//  list is the stored array itself, and a fit is +[ColumnDefinition fitStretchColumns:toWidth:undrawn:] on it.
//
//  With forceFill, the display list has the stored order and count, and only the fill column is replaced, by a
//  copy whose width takes the room the others leave, floored to the device pixel. The copy's width is never stored:
//  it isn't in the stored list. The copy stays in the list while the stored set holds, and only its width changes,
//  so nothing swaps the header's array mid-gesture.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class ColumnDefinition;

@interface ColumnFitter : NSObject

- (instancetype)initWithForceFill:(BOOL)forceFill NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) BOOL forceFill;
// What the header and the view draw, by the stored list's indices. In classic, the stored array itself.
@property (nonatomic, readonly) NSArray<ColumnDefinition *> *displayColumns;
// The display list's copy, by index: -1 in classic, or with no columns.
@property (nonatomic, readonly) NSInteger fillIndex;

// The only call that replaces displayColumns, and the only one that picks the fill column.
- (void)setColumns:(NSArray<ColumnDefinition *> *)stored;

// The stretch fit on the stored columns, as today, then the copy's width. YES when the widths have moved more than
// 1 pt in all since the last YES, which is when a redraw is due: the fitter keeps that sum, and the copy's moves count
// toward it.
- (BOOL)fitToWidth:(CGFloat)available scale:(CGFloat)scale;

// With forceFill, the copy's width alone, for the room the stored widths leave now. The stored columns aren't
// touched. Nothing in classic.
- (void)refillToWidth:(CGFloat)available scale:(CGFloat)scale;

// The column that fills: the widest left-aligned one by its width, the first of equals; the last column if none is
// left-aligned; -1 for none.
+ (NSInteger)fillColumnIndexIn:(NSArray<ColumnDefinition *> *)columns;

@end

NS_ASSUME_NONNULL_END
