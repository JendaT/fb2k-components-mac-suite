//
//  ColumnFitter.mm
//  foo_simplaylist_mac
//
//  See ColumnFitter.h. The undrawn sum moved here from the columns controller's -fitColumns.
//

#import "ColumnFitter.h"
#import "ColumnDefinition.h"

#include <cmath>

@implementation ColumnFitter {
    NSArray<ColumnDefinition *> *_stored;
    // How far fits have moved the columns since the last one worth a redraw.
    CGFloat _undrawn;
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
