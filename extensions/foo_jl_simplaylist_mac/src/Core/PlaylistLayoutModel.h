//
//  PlaylistLayoutModel.h
//  foo_simplaylist_mac
//
//  The view's sparse group layout, as AppKit code asks it: LayoutModel.h does the arithmetic, and says
//  what it needs of its inputs.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/LayoutModel.h"
#include "CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaylistLayoutModel : NSObject

// --- Inputs (sparse group model) ---
@property (nonatomic, assign) NSInteger itemCount;                                  // Total playlist items
@property (nonatomic, copy) NSArray<NSNumber *> *groupStarts;                       // Playlist indices where groups start
@property (nonatomic, copy) NSArray<NSNumber *> *groupPaddingRows;                  // Extra padding rows per group
@property (nonatomic, copy) NSArray<NSNumber *> *subgroupStarts;                    // Playlist indices where subgroups start
@property (nonatomic, copy) NSArray<NSString *> *subgroupHeaders;                   // Header text per subgroup
@property (nonatomic, copy) NSArray<NSNumber *> *subgroupCountPerGroup;             // Subgroup count per group
@property (nonatomic, assign) NSInteger headerDisplayStyle;                         // 0 = above, 1 = art aligned, 2 = inline, 3 = under art
// Which groups detection found. The others only say where rows go: the first track of one is
// whichever track comes at that number, and its header has no text. No row or pixel method looks
// at this. All of them unless set.
@property (nonatomic, assign) NSRange detectedGroupRange;

// All of the above but headerDisplayStyle, from a layout. The caches are the caller's to rebuild.
- (void)setDisplayLayout:(const simplaylist::DisplayLayout &)layout;
// What does the arithmetic, for core code that asks it. Lives as long as this object.
- (const simplaylist::LayoutModel &)model;

// --- Pixel metrics (for offset/height queries) ---
@property (nonatomic, assign) CGFloat rowHeight;
@property (nonatomic, assign) CGFloat headerHeight;
// The heading includes the top inset, or consists solely of the inset
// when the caption is under the cover. The group's last
// padding row occupies the bottom inset instead of a full track height.
@property (nonatomic, assign) CGFloat albumInset;

// --- Cache rebuilds ---
- (void)rebuildPaddingCache;       // The padding before each group, and all of it, from groupPaddingRows
- (void)rebuildSubgroupRowCache;   // Computes each subgroup's header row from subgroupStarts, one pass (run AFTER rebuildPaddingCache)

// --- Row mapping (pure) ---
- (NSInteger)rowCount;
- (NSInteger)cumulativePaddingBeforeGroup:(NSInteger)groupIndex;
- (NSInteger)totalRowsInGroup:(NSInteger)groupIndex;
- (NSInteger)groupIndexForRow:(NSInteger)row;
- (NSInteger)rowForGroupHeader:(NSInteger)groupIndex;
- (BOOL)isRowGroupHeader:(NSInteger)row;
- (BOOL)isRowPaddingRow:(NSInteger)row;
- (NSInteger)playlistIndexForRow:(NSInteger)row;
- (NSInteger)rowForPlaylistIndex:(NSInteger)playlistIndex;
- (NSRange)playlistIndexRangeForGroup:(NSInteger)groupIndex;
- (NSInteger)subgroupCountBeforePlaylistIndex:(NSInteger)playlistIndex;
- (BOOL)hasSubgroupAtPlaylistIndex:(NSInteger)playlistIndex;
- (BOOL)isRowSubgroupHeader:(NSInteger)row;
- (nullable NSString *)subgroupHeaderForRow:(NSInteger)row;
- (NSInteger)rowForSubgroupAtPlaylistIndex:(NSInteger)subgroupPlaylistIndex;

// --- Detected groups (pure) ---
- (BOOL)isGroupDetected:(NSInteger)groupIndex;
// The part of these groups that's detected. With none, an empty range at the nearest end of the
// detected ones, so a range inside another stays inside what's left of that one.
- (NSRange)detectedPartOfGroupRange:(NSRange)groups;

// --- Pixel geometry (pure) ---
- (CGFloat)heightForRow:(NSInteger)row;
- (CGFloat)yOffsetForRow:(NSInteger)row;
- (CGFloat)totalContentHeightCached;
- (CGFloat)pixelHeightForGroup:(NSInteger)groupIndex;
- (NSInteger)rowAtPoint:(NSPoint)point;  // Binary-search row at a y-coordinate (uses point.y only)

// --- Drop geometry (pure) ---
// Closest valid drop position to y: before a track, or after the last track of a group.
// Position N means "insert before row N"; N == rowCount is the end of the list.
// Searches +/- radius rows around the row at y, and returns rowCount if none of them
// is valid. No rows returns 0.
- (NSInteger)dropPositionNearY:(CGFloat)y radius:(NSInteger)radius;
// Playlist index a drop at this row inserts before; header, subgroup and padding rows
// resolve to the next track. -1 means append: out of range, or no track follows.
- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row;

@end

NS_ASSUME_NONNULL_END
