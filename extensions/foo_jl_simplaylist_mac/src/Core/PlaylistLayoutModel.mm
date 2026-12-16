//
//  PlaylistLayoutModel.mm
//  foo_simplaylist_mac
//
//  Pure geometry/index model — see PlaylistLayoutModel.h.
//  Keeps row placement, hit testing and drop positions in the same coordinate system.
//

#import "PlaylistLayoutModel.h"

#include <algorithm>
#include <cmath>
#include <vector>

// Test-only count of reads of the precomputed vector below, which the counting
// arrays in RowMappingBudgetTests can't see. Compiled out of everything else.
#ifdef SIMPLAYLIST_TEST_PROBES
NSInteger g_layoutVectorProbes = 0;
#define LAYOUT_PROBE() (g_layoutVectorProbes++)
#else
#define LAYOUT_PROBE() ((void)0)
#endif

static inline NSInteger readGroupHeaderRow(const std::vector<NSInteger> &rows, NSInteger groupIndex) {
    LAYOUT_PROBE();
    return rows[(size_t)groupIndex];
}

// In rows[lo, hi), which rise, the first index whose row is at or past row: hi if none is.
static inline size_t firstRowAtOrAfter(const std::vector<NSInteger> &rows, size_t lo, size_t hi, NSInteger row) {
    while (lo < hi) {
        const size_t mid = lo + (hi - lo) / 2;
        LAYOUT_PROBE();
        if (rows[mid] < row) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

@implementation PlaylistLayoutModel {
    // Header row per group, so -rowForGroupHeader: is O(1) instead of a binary
    // search over subgroupStarts.
    //
    // That method sits under -groupIndexForRow:, which calls it on every probe
    // of its own binary search, which -rowAtPoint: in turn calls on every probe
    // of *its* search. The nesting made an apparently O(log g) lookup cost
    // O(log rows . log g . log s) with two Objective-C message sends and an
    // NSNumber unbox per innermost step.
    //
    // Built lazily and dropped by every setter that feeds it, so it cannot go
    // stale — the alternative, building it inside rebuildSubgroupRowCache,
    // would be silently wrong for any caller that sets headerDisplayStyle
    // afterwards, and rebuildSubgroupRowCache itself depends on this value.
    std::vector<NSInteger> _groupHeaderRows;
    BOOL _groupHeaderRowsValid;

    // The header row of each subgroup, in subgroup order, so they rise, and per group the index of its first
    // subgroup, with the count of them all after the last group: group g's are [_groupFirstSubgroup[g],
    // _groupFirstSubgroup[g + 1]). Both built by rebuildSubgroupRowCache in one pass over the starts, where an
    // index set and a dictionary of boxed rows cost a search, a hash and two objects a subgroup, about 2 ms on
    // main for a 50k list's on every push (E1). A query reads them with a binary search, inside its group's
    // subgroups where it knows the group.
    std::vector<NSInteger> _subgroupRows;
    std::vector<NSInteger> _groupFirstSubgroup;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _itemCount = 0;
        _groupStarts = @[];
        _groupPaddingRows = @[];
        _totalPaddingRowsCached = 0;
        _cumulativePaddingCache = @[];
        _subgroupStarts = @[];
        _subgroupHeaders = @[];
        _subgroupCountPerGroup = @[];
        _headerDisplayStyle = 0;
        _detectedGroupRange = NSMakeRange(0, NSIntegerMax);
        _rowHeight = 22;
        _headerHeight = 28;
    }
    return self;
}

#pragma mark - Group header row cache

// Every input -rowForGroupHeader: reads. Overriding the setters keeps the
// cache honest without asking callers to remember an invalidation step.
- (void)setGroupStarts:(NSArray<NSNumber *> *)groupStarts {
    _groupStarts = [groupStarts copy];
    _groupHeaderRowsValid = NO;
}

- (void)setSubgroupStarts:(NSArray<NSNumber *> *)subgroupStarts {
    _subgroupStarts = [subgroupStarts copy];
    _groupHeaderRowsValid = NO;
}

- (void)setGroupPaddingRows:(NSArray<NSNumber *> *)groupPaddingRows {
    _groupPaddingRows = [groupPaddingRows copy];
    _groupHeaderRowsValid = NO;
}

- (void)setCumulativePaddingCache:(NSArray<NSNumber *> *)cumulativePaddingCache {
    _cumulativePaddingCache = [cumulativePaddingCache copy];
    _groupHeaderRowsValid = NO;
}

- (void)setHeaderDisplayStyle:(NSInteger)headerDisplayStyle {
    _headerDisplayStyle = headerDisplayStyle;
    _groupHeaderRowsValid = NO;
}

// One linear pass, O(groups + subgroups), replacing a binary search per group.
//
// groupStarts and subgroupStarts are both strictly increasing (a documented
// precondition), so a single advancing cursor over subgroupStarts yields
// exactly what -subgroupCountBeforePlaylistIndex: would compute for each group
// start, without searching for it.
- (void)rebuildGroupHeaderRows {
    const NSInteger groupCount = (NSInteger)_groupStarts.count;
    _groupHeaderRows.assign((size_t)groupCount, 0);

    const NSInteger subgroupCount = (NSInteger)_subgroupStarts.count;
    NSInteger subgroupsBefore = 0;

    for (NSInteger g = 0; g < groupCount; g++) {
        const NSInteger groupStart = [_groupStarts[g] integerValue];

        // Number of subgroups starting strictly before this group start.
        while (subgroupsBefore < subgroupCount &&
               [_subgroupStarts[subgroupsBefore] integerValue] < groupStart) {
            subgroupsBefore++;
        }

        const NSInteger cumulativePadding = [self cumulativePaddingBeforeGroup:g];
        _groupHeaderRows[(size_t)g] = (_headerDisplayStyle == 3)
            ? groupStart + subgroupsBefore + cumulativePadding
            : groupStart + g + subgroupsBefore + cumulativePadding;
    }

    _groupHeaderRowsValid = YES;
}

#pragma mark - Cache rebuilds

- (void)rebuildPaddingCache {
    // Assigns _cumulativePaddingCache through the ivar, bypassing the setter
    // that would otherwise drop the group-header rows derived from it.
    _groupHeaderRowsValid = NO;

    if (_groupPaddingRows.count == 0) {
        _totalPaddingRowsCached = 0;
        _cumulativePaddingCache = @[];
        return;
    }

    NSMutableArray<NSNumber *> *cumulative = [NSMutableArray arrayWithCapacity:_groupPaddingRows.count];
    NSInteger runningTotal = 0;

    for (NSNumber *padding in _groupPaddingRows) {
        [cumulative addObject:@(runningTotal)];  // Cumulative BEFORE this group
        runningTotal += [padding integerValue];
    }

    _totalPaddingRowsCached = runningTotal;
    _cumulativePaddingCache = [cumulative copy];
}

- (void)rebuildSubgroupRowCache {
    // The group-header rows here too rather than leaving them to the first
    // query, so the O(groups + subgroups) pass is paid once at a defined point
    // alongside the other rebuilds instead of landing on whichever draw or
    // hit-test happens to come first. -rowForGroupHeader: still builds them lazily
    // if an input changes after this runs; that path is the safety net, not the
    // normal one.
    //
    // One pass over each array, read once into integers: -rebuildGroupHeaderRows'
    // arithmetic for each group, and -rowForSubgroupAtPlaylistIndex:'s for each
    // subgroup, with its two searches as cursors. Both arrays rise (the
    // preconditions), so the last group starting at or before a subgroup only
    // moves on, and so does the count of subgroups starting before it.
    const size_t groupCount = _groupStarts.count;
    const size_t subgroupCount = _subgroupStarts.count;
    std::vector<NSInteger> groupStarts(groupCount);
    for (size_t g = 0; g < groupCount; g++) groupStarts[g] = [_groupStarts[g] integerValue];
    std::vector<NSInteger> subgroupStarts(subgroupCount);
    for (size_t i = 0; i < subgroupCount; i++) subgroupStarts[i] = [_subgroupStarts[i] integerValue];
    // -cumulativePaddingBeforeGroup: for each group, clamped as it is.
    const size_t paddingCount = _cumulativePaddingCache.count;
    std::vector<NSInteger> padding(groupCount, 0);
    for (size_t g = 1; g < groupCount && paddingCount > 0; g++) {
        padding[g] = [_cumulativePaddingCache[std::min(g, paddingCount - 1)] integerValue];
    }

    _groupHeaderRows.assign(groupCount, 0);
    _groupFirstSubgroup.assign(groupCount + 1, (NSInteger)subgroupCount);
    size_t before = 0;
    for (size_t g = 0; g < groupCount; g++) {
        while (before < subgroupCount && subgroupStarts[before] < groupStarts[g]) before++;
        _groupFirstSubgroup[g] = (NSInteger)before;
        _groupHeaderRows[g] = (_headerDisplayStyle == 3)
            ? groupStarts[g] + (NSInteger)before + padding[g]
            : groupStarts[g] + (NSInteger)g + (NSInteger)before + padding[g];
    }
    _groupHeaderRowsValid = YES;

    if (groupCount == 0) {
        // What -rowForSubgroupAtPlaylistIndex: gives with no groups: the index itself.
        _subgroupRows = subgroupStarts;
        return;
    }
    _subgroupRows.assign(subgroupCount, 0);
    size_t group = 0;
    before = 0;
    for (size_t i = 0; i < subgroupCount; i++) {
        const NSInteger start = subgroupStarts[i];
        while (group + 1 < groupCount && groupStarts[group + 1] <= start) group++;
        while (before < subgroupCount && subgroupStarts[before] < start) before++;
        const NSInteger headerRowsOffset = (_headerDisplayStyle == 3) ? 0 : (NSInteger)group + 1;
        _subgroupRows[i] = start + headerRowsOffset + (NSInteger)before + padding[group];
    }
}

// Group g's subgroups, as a range of _subgroupRows. All of them when the cache wasn't built for the arrays there are
// now, as after an input changed with no rebuild since, or g is out of it: the answers then are a search over every
// row, as the index set's were.
- (void)subgroupRangeOfGroup:(NSInteger)groupIndex lo:(size_t *)lo hi:(size_t *)hi {
    *lo = 0;
    *hi = _subgroupRows.size();
    if (_groupFirstSubgroup.size() != _groupStarts.count + 1 || _subgroupRows.size() != _subgroupStarts.count) return;
    if (groupIndex < 0 || (size_t)groupIndex + 1 >= _groupFirstSubgroup.size()) return;
    LAYOUT_PROBE();
    LAYOUT_PROBE();
    *lo = std::min((size_t)_groupFirstSubgroup[(size_t)groupIndex], _subgroupRows.size());
    *hi = std::min((size_t)_groupFirstSubgroup[(size_t)groupIndex + 1], _subgroupRows.size());
    if (*lo > *hi) *lo = *hi;
}

// Whether a subgroup's header is on this row, looking only in rows[lo, hi).
- (BOOL)subgroupRowAt:(NSInteger)row lo:(size_t)lo hi:(size_t)hi {
    const size_t at = firstRowAtOrAfter(_subgroupRows, lo, hi, row);
    if (at >= hi) return NO;
    LAYOUT_PROBE();
    return _subgroupRows[at] == row;
}

#pragma mark - Row mapping

- (NSInteger)rowCount {
    NSInteger groupHeaderRows = (_headerDisplayStyle == 3) ? 0 : (NSInteger)_groupStarts.count;
    return _itemCount + groupHeaderRows + (NSInteger)_subgroupStarts.count + _totalPaddingRowsCached;
}

- (NSInteger)cumulativePaddingBeforeGroup:(NSInteger)groupIndex {
    if (groupIndex <= 0 || _cumulativePaddingCache.count == 0) return 0;
    if (groupIndex >= (NSInteger)_cumulativePaddingCache.count) {
        return [_cumulativePaddingCache.lastObject integerValue];
    }
    return [_cumulativePaddingCache[groupIndex] integerValue];
}

- (NSInteger)totalRowsInGroup:(NSInteger)groupIndex {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupStarts.count) return 0;
    NSInteger groupStart = [_groupStarts[groupIndex] integerValue];
    NSInteger groupEnd = (groupIndex + 1 < (NSInteger)_groupStarts.count)
        ? [_groupStarts[groupIndex + 1] integerValue]
        : _itemCount;
    NSInteger trackCount = groupEnd - groupStart;
    NSInteger padding = (groupIndex < (NSInteger)_groupPaddingRows.count)
        ? [_groupPaddingRows[groupIndex] integerValue] : 0;
    NSInteger headerRows = (_headerDisplayStyle == 3) ? 0 : 1;

    NSInteger subgroupCount = (groupIndex < (NSInteger)_subgroupCountPerGroup.count)
        ? [_subgroupCountPerGroup[groupIndex] integerValue] : 0;

    return headerRows + subgroupCount + trackCount + padding;
}

- (NSInteger)groupIndexForRow:(NSInteger)row {
    if (_groupStarts.count == 0 || row < 0) return -1;

    NSInteger low = 0;
    NSInteger high = (NSInteger)_groupStarts.count - 1;
    NSInteger result = 0;

    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        NSInteger headerRow = [self rowForGroupHeader:mid];
        if (headerRow <= row) {
            result = mid;
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }
    return result;
}

- (NSInteger)rowForGroupHeader:(NSInteger)groupIndex {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupStarts.count) return -1;
    if (!_groupHeaderRowsValid) [self rebuildGroupHeaderRows];
    return readGroupHeaderRow(_groupHeaderRows, groupIndex);
}

- (BOOL)isRowGroupHeader:(NSInteger)row {
    if (_groupStarts.count == 0) return NO;
    if (_headerDisplayStyle == 3) return NO;

    NSInteger groupIndex = [self groupIndexForRow:row];
    return row == [self rowForGroupHeader:groupIndex];
}

- (BOOL)isRowPaddingRow:(NSInteger)row {
    if (_groupStarts.count == 0 || _groupPaddingRows.count == 0) return NO;
    NSInteger groupIndex = [self groupIndexForRow:row];
    if (groupIndex < 0) return NO;

    NSInteger headerRow = [self rowForGroupHeader:groupIndex];
    NSInteger rowWithinGroup = row - headerRow;

    NSInteger groupStart = [_groupStarts[groupIndex] integerValue];
    NSInteger groupEnd = (groupIndex + 1 < (NSInteger)_groupStarts.count)
        ? [_groupStarts[groupIndex + 1] integerValue]
        : _itemCount;
    NSInteger trackCount = groupEnd - groupStart;

    NSInteger subgroupsInGroup = (groupIndex < (NSInteger)_subgroupCountPerGroup.count)
        ? [_subgroupCountPerGroup[groupIndex] integerValue] : 0;

    NSInteger contentRows = trackCount + subgroupsInGroup;

    // Styles 0-2: rowWithinGroup 0 is the header row, content occupies
    // 1..contentRows, so padding starts at contentRows + 1. Style 3 has no
    // header row: content occupies 0..contentRows-1 and padding starts at
    // contentRows. (The style-3 case was off by one historically, leaving the
    // first padding row of each group classified as an unmapped blank row.)
    NSInteger firstPaddingOffset = (_headerDisplayStyle == 3) ? contentRows : contentRows + 1;
    return (rowWithinGroup >= firstPaddingOffset);
}

- (NSInteger)playlistIndexForRow:(NSInteger)row {
    if (row < 0 || row >= [self rowCount]) return -1;
    if (_groupStarts.count == 0) return row;  // No groups = flat mode

    NSInteger groupIndex = [self groupIndexForRow:row];
    NSInteger groupStartRow = [self rowForGroupHeader:groupIndex];

    // A subgroup header on this row is one of this group's: every other group's rows are elsewhere.
    size_t lo = 0, hi = 0;
    [self subgroupRangeOfGroup:groupIndex lo:&lo hi:&hi];
    if ([self subgroupRowAt:row lo:lo hi:hi]) {
        return -1;
    }

    if (_headerDisplayStyle != 3 && row == groupStartRow) {
        return -1;  // This is a header row
    }

    NSInteger groupStart = [_groupStarts[groupIndex] integerValue];
    NSInteger groupEnd = (groupIndex + 1 < (NSInteger)_groupStarts.count)
        ? [_groupStarts[groupIndex + 1] integerValue]
        : _itemCount;

    NSInteger subgroupsInGroup = 0;

    if (_headerDisplayStyle == 3 && [self subgroupRowAt:groupStartRow lo:lo hi:hi]) {
        subgroupsInGroup = 1;
    }

    if (row > groupStartRow + 1) {
        // Subgroup headers in [groupStartRow + 1, row), all of them this group's.
        const size_t first = firstRowAtOrAfter(_subgroupRows, lo, hi, groupStartRow + 1);
        const size_t end = firstRowAtOrAfter(_subgroupRows, first, hi, row);
        subgroupsInGroup += (NSInteger)(end - first);
    }

    NSInteger rowWithinGroup = row - groupStartRow - subgroupsInGroup;

    if (_headerDisplayStyle != 3) {
        rowWithinGroup -= 1;
    }

    NSInteger trackCount = groupEnd - groupStart;

    if (rowWithinGroup >= trackCount) {
        return -1;  // Padding row
    }

    return groupStart + rowWithinGroup;
}

- (NSInteger)rowForPlaylistIndex:(NSInteger)playlistIndex {
    if (playlistIndex < 0 || playlistIndex >= _itemCount) return -1;
    if (_groupStarts.count == 0) return playlistIndex;  // No groups

    NSInteger groupIndex = 0;
    NSInteger low = 0;
    NSInteger high = (NSInteger)_groupStarts.count - 1;
    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        if ([_groupStarts[mid] integerValue] <= playlistIndex) {
            groupIndex = mid;
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }

    NSInteger subgroupsBefore = [self subgroupCountBeforePlaylistIndex:playlistIndex];
    BOOL hasSubgroupHere = [self hasSubgroupAtPlaylistIndex:playlistIndex];
    if (hasSubgroupHere) {
        subgroupsBefore++;
    }

    NSInteger headerRowsOffset = (_headerDisplayStyle == 3) ? 0 : (groupIndex + 1);

    NSInteger cumulativePadding = [self cumulativePaddingBeforeGroup:groupIndex];
    NSInteger result = playlistIndex + headerRowsOffset + subgroupsBefore + cumulativePadding;

    return result;
}

- (NSRange)playlistIndexRangeForGroup:(NSInteger)groupIndex {
    if (groupIndex < 0 || groupIndex >= (NSInteger)_groupStarts.count) {
        return NSMakeRange(NSNotFound, 0);
    }
    NSInteger groupStart = [_groupStarts[groupIndex] integerValue];
    NSInteger groupEnd = (groupIndex + 1 < (NSInteger)_groupStarts.count)
        ? [_groupStarts[groupIndex + 1] integerValue]
        : _itemCount;
    return NSMakeRange(groupStart, groupEnd - groupStart);
}

- (NSInteger)subgroupCountBeforePlaylistIndex:(NSInteger)playlistIndex {
    if (_subgroupStarts.count == 0) return 0;

    NSInteger low = 0;
    NSInteger high = (NSInteger)_subgroupStarts.count;

    while (low < high) {
        NSInteger mid = (low + high) / 2;
        if ([_subgroupStarts[mid] integerValue] < playlistIndex) {
            low = mid + 1;
        } else {
            high = mid;
        }
    }

    return low;  // Number of subgroups with start < playlistIndex
}

- (BOOL)hasSubgroupAtPlaylistIndex:(NSInteger)playlistIndex {
    if (_subgroupStarts.count == 0) return NO;

    NSInteger low = 0;
    NSInteger high = (NSInteger)_subgroupStarts.count - 1;

    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        NSInteger midVal = [_subgroupStarts[mid] integerValue];
        if (midVal == playlistIndex) {
            return YES;
        } else if (midVal < playlistIndex) {
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }
    return NO;
}

- (BOOL)isRowSubgroupHeader:(NSInteger)row {
    if (row < 0) return NO;
    return [self subgroupRowAt:row lo:0 hi:_subgroupRows.size()];
}

- (NSString *)subgroupHeaderForRow:(NSInteger)row {
    if (row < 0) return nil;
    const size_t i = firstRowAtOrAfter(_subgroupRows, 0, _subgroupRows.size(), row);
    if (i >= _subgroupRows.size() || _subgroupRows[i] != row) return nil;
    if (i < _subgroupHeaders.count) {
        return _subgroupHeaders[i];
    }
    return nil;
}

- (NSInteger)rowForSubgroupAtPlaylistIndex:(NSInteger)subgroupPlaylistIndex {
    if (_groupStarts.count == 0) return subgroupPlaylistIndex;

    NSInteger groupIndex = 0;
    NSInteger low = 0;
    NSInteger high = (NSInteger)_groupStarts.count - 1;
    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        if ([_groupStarts[mid] integerValue] <= subgroupPlaylistIndex) {
            groupIndex = mid;
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }

    NSInteger cumulativePadding = [self cumulativePaddingBeforeGroup:groupIndex];
    NSInteger subgroupsBefore = [self subgroupCountBeforePlaylistIndex:subgroupPlaylistIndex];

    NSInteger headerRowsOffset = (_headerDisplayStyle == 3) ? 0 : (groupIndex + 1);

    return subgroupPlaylistIndex + headerRowsOffset + subgroupsBefore + cumulativePadding;
}

#pragma mark - Detected groups

- (BOOL)isGroupDetected:(NSInteger)groupIndex {
    return groupIndex >= 0 && NSLocationInRange((NSUInteger)groupIndex, _detectedGroupRange);
}

- (NSRange)detectedPartOfGroupRange:(NSRange)groups {
    const NSUInteger first = _detectedGroupRange.location;
    const NSUInteger last = NSMaxRange(_detectedGroupRange);
    const NSUInteger begin = MIN(MAX(groups.location, first), last);
    const NSUInteger end = MIN(MAX(NSMaxRange(groups), first), last);
    return NSMakeRange(begin, end - begin);
}

#pragma mark - Pixel geometry

// Inset keeps one logical padding row at the end of each Inline group,
// including estimated groups. Only its height changes.
static inline CGFloat paddingDelta(CGFloat inset, CGFloat rowHeight) {
    return inset > 0 ? inset - rowHeight : 0;
}

- (CGFloat)heightForRow:(NSInteger)row {
    if (_inlineGroupInset > 0 && _groupStarts.count > 0) {
        const NSInteger g = [self groupIndexForRow:row];
        if (row == [self rowForGroupHeader:g]) return _headerHeight;
        const NSInteger end = g + 1 < (NSInteger)_groupStarts.count ? [self rowForGroupHeader:g + 1] : [self rowCount];
        return row + 1 == end ? _inlineGroupInset : _rowHeight;
    }
    return [self isRowGroupHeader:row] ? _headerHeight : _rowHeight;
}

- (CGFloat)yOffsetForRow:(NSInteger)row {
    if (row < 0) return 0;
    NSInteger totalRows = [self rowCount];
    if (row >= totalRows) return [self totalContentHeightCached];

    NSInteger headerRowsBefore = 0;
    CGFloat paddingAdjustment = 0;
    if (_headerDisplayStyle != 3 && _groupStarts.count > 0) {
        // groupIndexForRow: binary-searches for the last group whose header
        // row is <= row (clamped to 0 when row precedes the first header).
        // Headers strictly before row: g + 1 when g's header is above row,
        // g when row is g's header row itself or precedes the first header.
        NSInteger g = [self groupIndexForRow:row];
        NSInteger headerRow = [self rowForGroupHeader:g];
        headerRowsBefore = (headerRow < row) ? g + 1 : g;
        // Only completed groups have a short bottom row before this row.
        paddingAdjustment = g * paddingDelta(_inlineGroupInset, _rowHeight);
    }

    CGFloat extraHeaderHeight = headerRowsBefore * (_headerHeight - _rowHeight);
    return row * _rowHeight + extraHeaderHeight + paddingAdjustment;
}

- (CGFloat)totalContentHeightCached {
    NSInteger totalRows = [self rowCount];
    NSInteger headerRowCount = (_headerDisplayStyle == 3) ? 0 : (NSInteger)_groupStarts.count;
    CGFloat extraHeaderHeight = headerRowCount * (_headerHeight - _rowHeight);
    const CGFloat paddingAdjustment = headerRowCount * paddingDelta(_inlineGroupInset, _rowHeight);
    return totalRows * _rowHeight + extraHeaderHeight + paddingAdjustment;
}

- (CGFloat)pixelHeightForGroup:(NSInteger)groupIndex {
    NSInteger totalRows = [self totalRowsInGroup:groupIndex];
    NSInteger headerRows = (_headerDisplayStyle == 3) ? 0 : 1;
    const CGFloat paddingAdjustment = paddingDelta(_inlineGroupInset, _rowHeight);
    return headerRows * _headerHeight + (totalRows - headerRows) * _rowHeight + paddingAdjustment;
}

- (NSInteger)rowAtPoint:(NSPoint)point {
    if (point.y < 0) return -1;
    CGFloat totalHeight = [self totalContentHeightCached];
    if (point.y >= totalHeight) return -1;

    NSInteger totalRows = [self rowCount];
    NSInteger low = 0, high = totalRows - 1;
    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        CGFloat midY = [self yOffsetForRow:mid];
        CGFloat midH = [self heightForRow:mid];
        if (point.y < midY) {
            high = mid - 1;
        } else if (point.y >= midY + midH) {
            low = mid + 1;
        } else {
            return mid;
        }
    }
    return -1;
}

#pragma mark - Drop geometry

- (NSInteger)dropPositionNearY:(CGFloat)y radius:(NSInteger)radius {
    NSInteger totalRows = [self rowCount];
    if (totalRows == 0) return 0;

    // Simple distance-based logic: find the closest valid drop position
    // A drop position N means "insert before row N"; its true Y is
    // yOffsetForRow:N, the same geometry the view's drop indicator renders at.
    // Scoring must use that geometry: group headers are taller than rows, so
    // pos * rowHeight would drift below the cursor by the accumulated extra
    // header height.
    // Valid positions: before any track, or after last track of album (at album boundary)

    NSInteger baseRow = [self rowAtPoint:NSMakePoint(0, y)];
    if (baseRow < 0) {
        baseRow = (y <= 0) ? 0 : totalRows;
    }

    NSInteger scanStart = MAX((NSInteger)0, baseRow - radius);
    NSInteger scanEnd = MIN(totalRows, baseRow + radius);

    NSInteger bestPosition = totalRows;  // Default to end
    CGFloat bestDistance = CGFLOAT_MAX;

    // A position is valid if:
    // 1. It's before a track row (inserting before that track)
    // 2. It's after a track row that's followed by padding/header/end (album boundary)
    // playlistIndexForRow: is a nested binary search, and each position needs the
    // index at pos and at pos-1 — carry the previous iteration's value forward
    // instead of re-deriving it (this runs per mouse-move during a drag).
    NSInteger prevIdx = (scanStart > 0) ? [self playlistIndexForRow:scanStart - 1] : -1;
    for (NSInteger pos = scanStart; pos <= scanEnd; pos++) {
        BOOL isValid = NO;
        NSInteger curIdx = (pos < totalRows) ? [self playlistIndexForRow:pos] : -1;

        if (curIdx >= 0) {
            // Row at 'pos' is a track - we can drop before it
            isValid = YES;
        } else if (pos > 0 && prevIdx >= 0) {
            // Row at 'pos-1' is a track and this one is padding/header/end of
            // playlist - an album boundary
            isValid = YES;
        }

        prevIdx = curIdx;

        if (isValid) {
            CGFloat posY = (pos >= totalRows) ? [self totalContentHeightCached]
                                              : [self yOffsetForRow:pos];
            CGFloat dist = fabs(y - posY);
            if (dist < bestDistance) {
                bestDistance = dist;
                bestPosition = pos;
            }
        }
    }

    return bestPosition;
}

- (NSInteger)insertionPlaylistIndexForDropRow:(NSInteger)row {
    NSInteger totalRows = [self rowCount];
    if (row < 0 || row >= totalRows) return -1;
    NSInteger playlistIdx = [self playlistIndexForRow:row];
    if (playlistIdx >= 0) return playlistIdx;
    // Row is header/subgroup/padding - find next valid track
    for (NSInteger r = row + 1; r < totalRows; r++) {
        NSInteger idx = [self playlistIndexForRow:r];
        if (idx >= 0) return idx;
    }
    return -1;
}

@end
