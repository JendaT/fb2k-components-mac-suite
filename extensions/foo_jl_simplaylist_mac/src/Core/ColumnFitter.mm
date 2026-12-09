//
//  ColumnFitter.mm
//  foo_simplaylist_mac
//
//  See ColumnFitter.h. The undrawn sum moved here from the columns controller's -fitColumns.
//

#import "ColumnFitter.h"
#import "ColumnDefinition.h"

#include <cmath>
#include <vector>

@implementation ColumnFitter {
    NSArray<ColumnDefinition *> *_stored;
    // How far fits have moved the columns since the last one worth a redraw.
    CGFloat _undrawn;
    // A preview's hold: the stored list it was taken from, nil for none, and the room, the stored widths by index, the
    // copy's width and the redraw sum then.
    NSArray<ColumnDefinition *> *_heldFrom;
    CGFloat _heldRoom;
    std::vector<CGFloat> _heldWidths;
    CGFloat _heldCopyWidth;
    CGFloat _heldUndrawn;
    // The welcome sheet's note of where its last step left the widths: the stored list, nil for none, the room, the
    // stored widths by index and the copy's.
    NSArray<ColumnDefinition *> *_notedFrom;
    CGFloat _notedRoom;
    std::vector<CGFloat> _notedWidths;
    CGFloat _notedCopyWidth;
}

- (instancetype)initWithForceFill:(BOOL)forceFill {
    self = [super init];
    if (self) {
        _forceFill = forceFill;
        _stored = @[];
        _displayColumns = _stored;
        _fillIndex = -1;
    }
    return self;
}

- (void)setColumns:(NSArray<ColumnDefinition *> *)stored {
    // The hold goes; a welcome sheet's note stays, and reads the new list as moved.
    [self dropHeldWidths];
    _stored = stored;
    _fillIndex = _forceFill ? [ColumnFitter fillColumnIndexIn:stored] : -1;
    if (_fillIndex < 0) {
        _displayColumns = stored;
        return;
    }
    NSMutableArray<ColumnDefinition *> *display = [stored mutableCopy];
    display[(NSUInteger)_fillIndex] = [stored[(NSUInteger)_fillIndex] copy];
    _displayColumns = [display copy];
}

// Sets the copy's width for the room the stored widths leave, and says how far it moved. The device-pixel floor keeps
// the sum from going a hair over the room, which would bring up a horizontal scroller: the gap is under one pixel.
- (CGFloat)updateCopyForWidth:(CGFloat)available scale:(CGFloat)scale {
    const NSUInteger fill = (NSUInteger)_fillIndex;
    CGFloat others = 0;
    for (NSUInteger i = 0; i < _stored.count; i++) {
        if (i != fill) others += _stored[i].width;
    }
    if (!(scale > 0)) scale = 1;
    const CGFloat filled = std::floor((available - others) * scale) / scale;
    const CGFloat width = MAX(_stored[fill].width, filled);
    ColumnDefinition *copy = _displayColumns[fill];
    const CGFloat moved = std::fabs(copy.width - width);
    copy.width = width;
    return moved;
}

- (BOOL)fitToWidth:(CGFloat)available scale:(CGFloat)scale {
    const BOOL redraw = [ColumnDefinition fitStretchColumns:_stored toWidth:available undrawn:&_undrawn];
    if (_fillIndex < 0) return redraw;

    const CGFloat moved = [self updateCopyForWidth:available scale:scale];
    // The stretch fit's redraw shows the copy's move too, and its sum has just started over.
    if (redraw) return YES;
    _undrawn += moved;
    if (_undrawn <= 1.0) return NO;
    _undrawn = 0;
    return YES;
}

- (void)refillToWidth:(CGFloat)available scale:(CGFloat)scale {
    if (_fillIndex < 0) return;
    [self updateCopyForWidth:available scale:scale];
}

- (void)holdWidthsAtRoom:(CGFloat)room {
    _heldFrom = _stored;
    _heldRoom = room;
    _heldWidths.clear();
    for (ColumnDefinition *column in _stored) _heldWidths.push_back(column.width);
    _heldCopyWidth = [self widthOfCopy];
    _heldUndrawn = _undrawn;
}

- (BOOL)restoreHeldWidthsAtRoom:(CGFloat)room {
    if (!_heldFrom || _heldFrom != _stored || room != _heldRoom || _heldWidths.size() != _stored.count) return NO;
    BOOL moved = NO;
    for (NSUInteger i = 0; i < _stored.count; i++) {
        if (_stored[i].width == _heldWidths[i]) continue;
        _stored[i].width = _heldWidths[i];
        moved = YES;
    }
    if (_fillIndex >= 0 && _displayColumns[(NSUInteger)_fillIndex].width != _heldCopyWidth) {
        _displayColumns[(NSUInteger)_fillIndex].width = _heldCopyWidth;
        moved = YES;
    }
    _undrawn = _heldUndrawn;
    return moved;
}

- (void)releaseHeldWidths {
    [self dropHeldWidths];
    _notedFrom = nil;
    _notedWidths.clear();
}

- (void)dropHeldWidths {
    _heldFrom = nil;
    _heldWidths.clear();
}

// The copy's width, 0 with none.
- (CGFloat)widthOfCopy {
    return _fillIndex >= 0 ? _displayColumns[(NSUInteger)_fillIndex].width : 0;
}

- (void)noteHeldStepAtRoom:(CGFloat)room {
    if (!_heldFrom) return;
    _notedFrom = _stored;
    _notedRoom = room;
    _notedWidths.clear();
    for (ColumnDefinition *column in _stored) _notedWidths.push_back(column.width);
    _notedCopyWidth = [self widthOfCopy];
}

- (BOOL)holdAgainIfMovedAtRoom:(CGFloat)room {
    if (!_notedFrom) return NO;
    // A hold let go since (-setColumns:, even of the same list) counts as moved.
    BOOL moved = !_heldFrom || _notedFrom != _stored || room != _notedRoom || _notedWidths.size() != _stored.count ||
                 [self widthOfCopy] != _notedCopyWidth;
    for (NSUInteger i = 0; !moved && i < _stored.count; i++) {
        if (_stored[i].width != _notedWidths[i]) moved = YES;
    }
    if (!moved) return NO;
    [self holdWidthsAtRoom:room];
    [self noteHeldStepAtRoom:room];
    return YES;
}

+ (NSInteger)fillColumnIndexIn:(NSArray<ColumnDefinition *> *)columns {
    if (columns.count == 0) return -1;
    NSInteger widest = -1;
    for (NSInteger i = 0; i < (NSInteger)columns.count; i++) {
        ColumnDefinition *column = columns[(NSUInteger)i];
        if (column.alignment != ColumnAlignmentLeft) continue;
        if (widest < 0 || column.width > columns[(NSUInteger)widest].width) widest = i;
    }
    return widest >= 0 ? widest : (NSInteger)columns.count - 1;
}

@end
