//
//  PlaylistLayoutModel.mm
//  foo_simplaylist_mac
//
//  See PlaylistLayoutModel.h.
//

#import "PlaylistLayoutModel.h"

#import "GroupLists.h"

#include <algorithm>

using simplaylist::arrayOf;
using simplaylist::indexList;
using simplaylist::textList;

@implementation PlaylistLayoutModel {
    simplaylist::LayoutModel _model;
    // The model's lists as arrays, made once per list, as a draw asks for them often.
    NSArray<NSNumber *> *_groupStarts;
    NSArray<NSNumber *> *_groupPaddingRows;
    NSArray<NSNumber *> *_subgroupStarts;
    NSArray<NSString *> *_subgroupHeaders;
    NSArray<NSNumber *> *_subgroupCountPerGroup;
}

- (instancetype)init {
    self = [super init];
    if (self) [self takeLists];
    return self;
}

- (void)takeLists {
    _groupStarts = arrayOf(_model.groupStarts());
    _groupPaddingRows = arrayOf(_model.groupPaddingRows());
    _subgroupStarts = arrayOf(_model.subgroupStarts());
    _subgroupHeaders = arrayOf(_model.subgroupHeaders);
    _subgroupCountPerGroup = arrayOf(_model.subgroupCountPerGroup);
}

- (void)setDisplayLayout:(const simplaylist::DisplayLayout &)layout {
    _model.setLayout(layout);
    [self takeLists];
}

- (const simplaylist::LayoutModel &)model { return _model; }

#pragma mark - Inputs

- (NSArray<NSNumber *> *)groupStarts { return _groupStarts; }
- (void)setGroupStarts:(NSArray<NSNumber *> *)groupStarts {
    _model.setGroupStarts(indexList(groupStarts));
    _groupStarts = arrayOf(_model.groupStarts());
}

- (NSArray<NSNumber *> *)groupPaddingRows { return _groupPaddingRows; }
- (void)setGroupPaddingRows:(NSArray<NSNumber *> *)groupPaddingRows {
    _model.setGroupPaddingRows(indexList(groupPaddingRows));
    _groupPaddingRows = arrayOf(_model.groupPaddingRows());
}

- (NSArray<NSNumber *> *)subgroupStarts { return _subgroupStarts; }
- (void)setSubgroupStarts:(NSArray<NSNumber *> *)subgroupStarts {
    _model.setSubgroupStarts(indexList(subgroupStarts));
    _subgroupStarts = arrayOf(_model.subgroupStarts());
}

- (NSArray<NSString *> *)subgroupHeaders { return _subgroupHeaders; }
- (void)setSubgroupHeaders:(NSArray<NSString *> *)subgroupHeaders {
    _model.subgroupHeaders = textList(subgroupHeaders);
    _subgroupHeaders = arrayOf(_model.subgroupHeaders);
}

- (NSArray<NSNumber *> *)subgroupCountPerGroup { return _subgroupCountPerGroup; }
- (void)setSubgroupCountPerGroup:(NSArray<NSNumber *> *)subgroupCountPerGroup {
    _model.subgroupCountPerGroup = indexList(subgroupCountPerGroup);
    _subgroupCountPerGroup = arrayOf(_model.subgroupCountPerGroup);
}

- (NSInteger)itemCount { return _model.itemCount; }
- (void)setItemCount:(NSInteger)itemCount { _model.itemCount = itemCount; }
- (NSInteger)headerDisplayStyle { return _model.headerDisplayStyle(); }
- (void)setHeaderDisplayStyle:(NSInteger)style { _model.setHeaderDisplayStyle(style); }
- (CGFloat)rowHeight { return _model.rowHeight; }
- (void)setRowHeight:(CGFloat)rowHeight { _model.rowHeight = rowHeight; }
- (CGFloat)headerHeight { return _model.headerHeight; }
- (void)setHeaderHeight:(CGFloat)headerHeight { _model.headerHeight = headerHeight; }
- (CGFloat)albumInset { return _model.albumInset(); }
- (void)setAlbumInset:(CGFloat)albumInset { _model.setAlbumInset(albumInset); }

- (NSRange)detectedGroupRange {
    const simplaylist::IndexRange groups = _model.detectedGroups;
    return NSMakeRange(groups.begin, std::min(groups.end - groups.begin, (size_t)NSIntegerMax));
}
- (void)setDetectedGroupRange:(NSRange)range { _model.detectedGroups = simplaylist::indexRange(range); }

#pragma mark - Cache rebuilds

- (void)rebuildPaddingCache { _model.rebuildPaddingCache(); }
- (void)rebuildSubgroupRowCache { _model.rebuildSubgroupRowCache(); }

#pragma mark - Row mapping

- (NSInteger)rowCount { return _model.rowCount(); }
- (NSInteger)cumulativePaddingBeforeGroup:(NSInteger)groupIndex { return _model.cumulativePaddingBeforeGroup(groupIndex); }
- (NSInteger)totalRowsInGroup:(NSInteger)groupIndex { return _model.totalRowsInGroup(groupIndex); }
- (NSInteger)groupIndexForRow:(NSInteger)row { return _model.groupIndexForRow(row); }
- (NSInteger)rowForGroupHeader:(NSInteger)groupIndex { return _model.rowForGroupHeader(groupIndex); }
- (BOOL)isRowGroupHeader:(NSInteger)row { return _model.isRowGroupHeader(row); }
- (BOOL)isRowPaddingRow:(NSInteger)row { return _model.isRowPaddingRow(row); }
- (NSInteger)playlistIndexForRow:(NSInteger)row { return _model.playlistIndexForRow(row); }
- (NSInteger)rowForPlaylistIndex:(NSInteger)playlistIndex { return _model.rowForPlaylistIndex(playlistIndex); }

- (NSRange)playlistIndexRangeForGroup:(NSInteger)groupIndex {
    const auto range = _model.playlistIndexRangeForGroup(groupIndex);
    return range ? simplaylist::nsRange(*range) : NSMakeRange(NSNotFound, 0);
}

- (NSInteger)subgroupCountBeforePlaylistIndex:(NSInteger)playlistIndex {
    return _model.subgroupCountBeforePlaylistIndex(playlistIndex);
}
- (BOOL)hasSubgroupAtPlaylistIndex:(NSInteger)playlistIndex { return _model.hasSubgroupAtPlaylistIndex(playlistIndex); }
- (BOOL)isRowSubgroupHeader:(NSInteger)row { return _model.isRowSubgroupHeader(row); }

- (NSString *)subgroupHeaderForRow:(NSInteger)row {
    const auto subgroup = _model.subgroupAtRow(row);
    return subgroup && *subgroup < _subgroupHeaders.count ? _subgroupHeaders[*subgroup] : nil;
}

- (NSInteger)rowForSubgroupAtPlaylistIndex:(NSInteger)subgroupPlaylistIndex {
    return _model.rowForSubgroupAtPlaylistIndex(subgroupPlaylistIndex);
}

#pragma mark - Detected groups

- (BOOL)isGroupDetected:(NSInteger)groupIndex { return _model.isGroupDetected(groupIndex); }
- (NSRange)detectedPartOfGroupRange:(NSRange)groups {
    return simplaylist::nsRange(_model.detectedPartOf(simplaylist::indexRange(groups)));
}

#pragma mark - Pixel geometry

- (CGFloat)heightForRow:(NSInteger)row { return _model.heightForRow(row); }
- (CGFloat)yOffsetForRow:(NSInteger)row { return _model.yOffsetForRow(row); }
- (CGFloat)totalContentHeightCached { return _model.totalContentHeight(); }
- (CGFloat)pixelHeightForGroup:(NSInteger)groupIndex { return _model.pixelHeightForGroup(groupIndex); }
- (NSInteger)rowAtPoint:(NSPoint)point { return _model.rowAtY(point.y); }

#pragma mark - Drop geometry

- (NSInteger)dropPositionNearY:(CGFloat)y radius:(NSInteger)radius { return _model.dropPositionNearY(y, radius); }
- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row { return _model.insertionPlaylistIndexForDropRow(row); }

@end
