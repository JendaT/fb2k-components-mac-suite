//
//  ColumnFitter.h
//  foo_simplaylist_mac
//
//  Fits a panel's columns to its width, and gives the header and the view the list they draw: core's columns::Fitter
//  (core/simplaylist/ColumnWidths.h, which says how and why), over the layout's own objects.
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

// YES when a redraw is due.
- (BOOL)fitToWidth:(CGFloat)available scale:(CGFloat)scale;
- (void)refillToWidth:(CGFloat)available scale:(CGFloat)scale;

// A Display Style preview's hold, and the welcome sheet's note of where its last step left the widths. YES when a width
// moved, and when the hold was taken again.
- (void)holdWidthsAtRoom:(CGFloat)room;
- (BOOL)restoreHeldWidthsAtRoom:(CGFloat)room;
- (void)releaseHeldWidths;
- (void)noteHeldStepAtRoom:(CGFloat)room;
- (BOOL)holdAgainIfMovedAtRoom:(CGFloat)room;

@end

NS_ASSUME_NONNULL_END
