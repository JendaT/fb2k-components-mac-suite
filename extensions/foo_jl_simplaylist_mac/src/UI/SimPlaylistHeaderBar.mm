//
//  SimPlaylistHeaderBar.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistHeaderBar.h"
#import "../Core/ColumnDefinition.h"

// Column-index sentinels shared by the hit-test methods and the gesture state.
// The group (album art) column is not part of _columns, so it has no index of
// its own and is reported with its own sentinel.
static const NSInteger kNoColumn = -1;
static const NSInteger kGroupColumn = -2;

// A press is a click only while the pointer stays closer than this to where it went down (P9-7).
static const CGFloat kClickSlop = 4;
// The sort chevron (P9-7): its point size, its room from the cell's trailing edge, and how much it takes off the title.
static const CGFloat kChevronPointSize = 8;
static const CGFloat kChevronTrailingInset = 4;
static const CGFloat kChevronTitleCut = 12;

@interface SimPlaylistHeaderBar ()
@property (nonatomic, assign) CGFloat scrollOffset;
@property (nonatomic, assign) NSInteger resizingColumn;      // kNoColumn if not resizing
@property (nonatomic, assign) CGFloat resizeStartX;
@property (nonatomic, assign) CGFloat resizeStartWidth;
// The gesture started on the locked column's edge: resizingColumn is the next column, dragged by its left edge.
@property (nonatomic, assign) BOOL resizeFromLeftEdge;
@property (nonatomic, assign) NSInteger draggingColumn;      // kNoColumn if not dragging
@property (nonatomic, assign) CGFloat dragStartX;
@property (nonatomic, assign) NSInteger dropTargetIndex;
@property (nonatomic, assign) NSInteger hoveredColumn;
@property (nonatomic, strong) NSTrackingArea *trackingArea;
@property (nonatomic, strong, nullable) NSDictionary *headerTextAttrs;
@property (nonatomic, assign) fb2k_ui::SizeVariant headerTextAttrsSize;
@property (nonatomic, assign) BOOL resizeCursorShown;
// The press of a possible click on a column (P9-7): where it went down, and the farthest the pointer has been from there.
@property (nonatomic, assign) NSPoint pressPoint;
@property (nonatomic, assign) CGFloat pressTravel;
// The chevron as last made, by direction: rebuilt only when that changes.
@property (nonatomic, strong, nullable) NSImage *chevronImage;
@property (nonatomic, assign) BOOL chevronImageDescending;
@end

@implementation SimPlaylistHeaderBar

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (void)commonInit {
    _columns = @[];
    _groupColumnWidth = 80;
    _scrollOffset = 0;
    _resizingColumn = kNoColumn;
    _draggingColumn = kNoColumn;
    _dropTargetIndex = kNoColumn;
    _hoveredColumn = kNoColumn;
    _lockedColumnIndex = kNoColumn;
}

// Single place where a live gesture is invalidated. The column array is
// replaced from settings reloads and from the controller's own persist path,
// which can happen mid-drag: indices captured on mouseDown would then address
// a different column or run off the end.
- (void)setColumns:(NSArray<ColumnDefinition *> *)columns {
    _columns = columns;
    self.toolTip = nil;

    if (_resizingColumn >= 0) {
        // Balances the push in mouseDown:; the group-column resize (kGroupColumn)
        // does not depend on the array and is left running.
        [NSCursor pop];
        _resizingColumn = kNoColumn;
        _resizeCursorShown = NO;
    }
    if (_draggingColumn >= 0) {
        _draggingColumn = kNoColumn;
        _dropTargetIndex = kNoColumn;
    }
    _hoveredColumn = kNoColumn;

    [self setNeedsDisplay:YES];
}

- (BOOL)isFlipped {
    return YES;
}

- (void)setScrollOffset:(CGFloat)offset {
    // Vertical scrolling fires bounds-change notifications too; skip the
    // redraw when the horizontal offset did not actually change.
    if (_scrollOffset == offset) return;
    _scrollOffset = offset;
    [self setNeedsDisplay:YES];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];

    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }

    _trackingArea = [[NSTrackingArea alloc]
                     initWithRect:self.bounds
                          options:(NSTrackingMouseMoved |
                                   NSTrackingMouseEnteredAndExited |
                                   NSTrackingCursorUpdate |
                                   NSTrackingActiveInKeyWindow |
                                   NSTrackingInVisibleRect)
                            owner:self
                         userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

#pragma mark - Layout

// The right edge of the group column on screen. The content draws that column at document
// x = 0, so it scrolls away sideways, and the header's part of it goes with it.
- (CGFloat)groupColumnEdge {
    return _groupColumnWidth - _scrollOffset;
}

- (CGFloat)xOffsetForColumn:(NSInteger)columnIndex {
    CGFloat x = _groupColumnWidth + _decorationGutterWidth - _scrollOffset;
    for (NSInteger i = 0; i < columnIndex && i < (NSInteger)_columns.count; i++) {
        x += _columns[i].width;
    }
    return x;
}

- (NSRect)rectOfColumn:(NSInteger)columnIndex {
    if (columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return NSZeroRect;
    return NSMakeRect([self xOffsetForColumn:columnIndex], 0, _columns[(NSUInteger)columnIndex].width,
                      fb2k_ui::headerHeight(_headerSize));
}

- (NSInteger)columnAtX:(CGFloat)x {
    CGFloat currentX = _groupColumnWidth + _decorationGutterWidth - _scrollOffset;

    for (NSInteger i = 0; i < (NSInteger)_columns.count; i++) {
        CGFloat colWidth = _columns[i].width;
        if (x >= currentX && x < currentX + colWidth) {
            return i;
        }
        currentX += colWidth;
    }
    return kNoColumn;
}

// Returns kGroupColumn for the group column resize handle, kNoColumn for none, >=0 for a regular column. The locked
// column (the fitter's fill) takes what the others leave, so its own width can't be dragged: its handle moves the next
// column's left edge instead (mouseDown:), and as the last column it has none.
- (NSInteger)resizeHandleAtX:(CGFloat)x {
    // Check group column resize handle first (right edge of group column)
    if (_groupColumnWidth > 0) {
        CGFloat groupHandleX = [self groupColumnEdge] - fb2k_ui::kResizeHandleWidth / 2;
        if (x >= groupHandleX && x <= groupHandleX + fb2k_ui::kResizeHandleWidth) {
            return kGroupColumn;  // Special value for group column
        }
    }

    CGFloat currentX = _groupColumnWidth + _decorationGutterWidth - _scrollOffset;

    for (NSInteger i = 0; i < (NSInteger)_columns.count; i++) {
        CGFloat colWidth = _columns[i].width;
        CGFloat handleX = currentX + colWidth - fb2k_ui::kResizeHandleWidth / 2;

        const bool handled = i != _lockedColumnIndex || i + 1 < (NSInteger)_columns.count;
        if (handled && x >= handleX && x <= handleX + fb2k_ui::kResizeHandleWidth) {
            return i;
        }
        currentX += colWidth;
    }
    return kNoColumn;
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    CGFloat width = self.bounds.size.width;
    CGFloat height = fb2k_ui::headerHeight(_headerSize);

    // Background - use glass-aware colors (returns nil for full transparency, semi-opaque for accessibility)
    NSColor *bgColor = _glassBackground
        ? fb2k_ui::headerBackgroundColorForGlass(_accentMode)
        : fb2k_ui::headerBackgroundColor(_accentMode);
    if (bgColor) {
        [bgColor setFill];
        NSRectFill(self.bounds);
    }

    // Top highlight line (subtle lighter edge like native headers)
    NSColor *highlight = _glassBackground
        ? fb2k_ui::headerTopHighlightColorForGlass(_accentMode)
        : fb2k_ui::headerTopHighlightColor(_accentMode);
    if (highlight) {
        [highlight setFill];
        NSRectFillUsingOperation(NSMakeRect(0, 0, width, 1), NSCompositingOperationSourceOver);
    }

    if (_glassFinish) {
        static NSGradient *shine;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            shine = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithWhite:1 alpha:0.09]
                                                 endingColor:[NSColor colorWithWhite:1 alpha:0]];
        });
        [shine drawInRect:self.bounds angle:90];
    }

    const CGFloat hairline = 1 / MAX(self.window.backingScaleFactor, 1.0);
    // Group column area is empty (no header cell needed)
    // Just draw a subtle separator at the right edge
    if (_groupColumnWidth > 0) {
        [fb2k_ui::headerDividerColor() setFill];
        NSRectFillUsingOperation(NSMakeRect([self groupColumnEdge] - hairline, 5, hairline, height - 10), NSCompositingOperationSourceOver);
    }

    // Draw column headers - start right after group column
    CGFloat x = _groupColumnWidth + _decorationGutterWidth - _scrollOffset;

    for (NSInteger i = 0; i < (NSInteger)_columns.count; i++) {
        ColumnDefinition *col = _columns[i];
        NSRect colRect = NSMakeRect(x, 0, col.width, height);

        // Only draw if visible
        if (NSMaxX(colRect) > 0 && NSMinX(colRect) < self.bounds.size.width) {
            BOOL isHighlighted = (i == _hoveredColumn);
            BOOL isDragging = (i == _draggingColumn);

            if (!isDragging) {
                [self drawHeaderCell:col inRect:colRect highlighted:isHighlighted sorted:[self showsSortIndicatorFor:col]];
            }

            // Draw column divider
            [fb2k_ui::headerDividerColor() setFill];
            NSRectFillUsingOperation(NSMakeRect(x + col.width - hairline, 5, hairline, height - 10), NSCompositingOperationSourceOver);
        }

        x += col.width;
    }

    // Draw drop indicator during drag
    if (_draggingColumn >= 0 && _dropTargetIndex >= 0) {
        CGFloat indicatorX = [self xOffsetForColumn:_dropTargetIndex];
        [fb2k_ui::focusRingColor() setFill];
        NSRectFill(NSMakeRect(indicatorX - 1, 0, 3, height));
    }

    // Draw dragged column overlay
    if (_draggingColumn >= 0 && _draggingColumn < (NSInteger)_columns.count) {
        ColumnDefinition *dragCol = _columns[_draggingColumn];
        CGFloat dragX = _dragStartX - _scrollOffset;
        NSRect dragRect = NSMakeRect(dragX, 0, dragCol.width, height);

        // Semi-transparent background
        [[fb2k_ui::headerBackgroundColor(_accentMode) colorWithAlphaComponent:0.9] setFill];
        NSRectFill(dragRect);

        [self drawHeaderCell:dragCol inRect:dragRect highlighted:YES sorted:[self showsSortIndicatorFor:dragCol]];

        // Border
        [fb2k_ui::focusRingColor() setStroke];
        NSBezierPath *borderPath = [NSBezierPath bezierPathWithRect:NSInsetRect(dragRect, 0.5, 0.5)];
        [borderPath stroke];
    }

    // Bottom border (darker separator line)
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFillUsingOperation(NSMakeRect(0, height - hairline, width, hairline), NSCompositingOperationSourceOver);
}

- (void)setSortIndicatorIdentifier:(NSString *)identifier {
    if (identifier == _sortIndicatorIdentifier || [identifier isEqualToString:_sortIndicatorIdentifier]) return;
    _sortIndicatorIdentifier = [identifier copy];
    [self setNeedsDisplay:YES];
}

- (void)setSortIndicatorDescending:(BOOL)descending {
    if (descending == _sortIndicatorDescending) return;
    _sortIndicatorDescending = descending;
    if (_sortIndicatorIdentifier) [self setNeedsDisplay:YES];
}

+ (NSString *)sortKeyForColumn:(ColumnDefinition *)column {
    if (column.identifier.length > 0) return column.identifier;
    return [@"name:" stringByAppendingString:column.name ?: @""];
}

- (BOOL)showsSortIndicatorFor:(ColumnDefinition *)column {
    return _sortIndicatorIdentifier.length > 0 &&
           [[SimPlaylistHeaderBar sortKeyForColumn:column] isEqualToString:_sortIndicatorIdentifier];
}

// chevron.up or chevron.down at kChevronPointSize, tinted secondaryLabelColor: a template image drawn in the colour,
// resolved at draw time, so an appearance change needs no rebuild. Nil if the system has no such symbol.
- (NSImage *)chevronForDescending:(BOOL)descending {
    if (!_chevronImage || _chevronImageDescending != descending) {
        NSImage *symbol = [NSImage imageWithSystemSymbolName:(descending ? @"chevron.down" : @"chevron.up")
                                    accessibilityDescription:(descending ? @"Sorted descending" : @"Sorted ascending")];
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:kChevronPointSize
                                                                                             weight:NSFontWeightSemibold];
        _chevronImage = [symbol imageWithSymbolConfiguration:config];
        _chevronImageDescending = descending;
    }
    return _chevronImage;
}

// The chevron in its cell, kChevronTrailingInset from the trailing edge and centred in the bar's height.
- (void)drawSortChevronInRect:(NSRect)rect {
    NSImage *chevron = [self chevronForDescending:_sortIndicatorDescending];
    if (!chevron) return;
    const NSSize size = chevron.size;
    const NSRect target = NSMakeRect(NSMaxX(rect) - kChevronTrailingInset - size.width,
                                     NSMinY(rect) + floor((NSHeight(rect) - size.height) / 2), size.width, size.height);
    // The symbol's own pixels as a mask for the colour: what a template image draws as.
    NSImage *tinted = [NSImage imageWithSize:size
                                     flipped:NO
                              drawingHandler:^BOOL(NSRect bounds) {
                                  [chevron drawInRect:bounds];
                                  [[NSColor secondaryLabelColor] set];
                                  NSRectFillUsingOperation(bounds, NSCompositingOperationSourceAtop);
                                  return YES;
                              }];
    [tinted drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0
        respectFlipped:YES hints:nil];
}

- (void)drawHeaderCell:(ColumnDefinition *)column inRect:(NSRect)rect highlighted:(BOOL)highlighted sorted:(BOOL)sorted {
    if (highlighted) {
        [[fb2k_ui::textColor() colorWithAlphaComponent:0.06] setFill];
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
    }

    // Native header: 4px left padding, text vertically centered
    NSRect textRect = rect;
    textRect.origin.x += 4;
    textRect.size.width -= 8;  // 4px each side
    if (sorted) {
        // The chevron's room comes off the title, which truncates sooner (P9-7).
        textRect.size.width -= kChevronTitleCut;
        [self drawSortChevronInRect:rect];
    }

    if (NSWidth(textRect) <= 0) return;

    // Rebuilt only when the header size changes: drawRect: reaches this method
    // once per column per frame, on a live resize/drag path. The stored colour
    // is a dynamic system colour, so appearance changes still resolve at draw
    // time without a rebuild.
    if (!_headerTextAttrs || _headerTextAttrsSize != _headerSize) {
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        _headerTextAttrs = @{
            NSFontAttributeName: fb2k_ui::headerFont(_headerSize),
            NSForegroundColorAttributeName: fb2k_ui::headerTextColor(),
            NSParagraphStyleAttributeName: style
        };
        _headerTextAttrsSize = _headerSize;
    }
    NSDictionary *attrs = _headerTextAttrs;

    // Shorten only known built-ins and keep the original name for menus and sorting.
    NSString *title = column.name;
    NSSize textSize = [title sizeWithAttributes:attrs];
    if (textSize.width > NSWidth(textRect) && column.shortHeading &&
        [column.shortHeading sizeWithAttributes:attrs].width < textSize.width) {
        title = column.shortHeading;
        textSize = [title sizeWithAttributes:attrs];
    }
    const CGFloat spare = MAX(0, NSWidth(textRect) - ceil(textSize.width));
    if (column.alignment == ColumnAlignmentRight) textRect.origin.x += spare;
    if (column.alignment == ColumnAlignmentCenter) textRect.origin.x += floor(spare / 2);
    textRect.size.width -= spare;
    CGFloat yOffset = (rect.size.height - textSize.height) / 2.0;
    textRect.origin.y = yOffset;
    textRect.size.height = textSize.height;

    [title drawInRect:textRect withAttributes:attrs];
}

#pragma mark - Mouse Events

- (void)mouseDown:(NSEvent *)event {
    // Ctrl+click is the Mac's secondary click: the column menu, not a resize
    // or a column drag.
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];
        return;
    }

    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    // Check for resize handle first
    NSInteger resizeHandle = [self resizeHandleAtX:location.x];
    if (resizeHandle == kGroupColumn) {
        // Group column resize
        _resizingColumn = kGroupColumn;
        _resizeStartX = location.x;
        _resizeStartWidth = _groupColumnWidth;
        [[NSCursor resizeLeftRightCursor] push];
        return;
    } else if (resizeHandle >= 0) {
        // The locked column's edge drags the next column's left edge: that column narrows as the pointer goes right,
        // and the locked one takes the room, so the edge follows the pointer.
        _resizeFromLeftEdge = resizeHandle == _lockedColumnIndex;
        _resizingColumn = _resizeFromLeftEdge ? resizeHandle + 1 : resizeHandle;
        _resizeStartX = location.x;
        _resizeStartWidth = _columns[_resizingColumn].width;
        [[NSCursor resizeLeftRightCursor] push];
        return;
    }

    // Check for column header click
    NSInteger column = [self columnAtX:location.x];
    if (column >= 0) {
        _draggingColumn = column;
        _dragStartX = [self xOffsetForColumn:column] + _scrollOffset;
        _dropTargetIndex = kNoColumn;
        _pressPoint = location;
        _pressTravel = 0;
    }
}

// How far the pointer is from where the press went down, kept as the farthest it has been.
- (void)notePressAt:(NSPoint)location {
    const CGFloat travel = hypot(location.x - _pressPoint.x, location.y - _pressPoint.y);
    if (travel > _pressTravel) _pressTravel = travel;
}

- (void)mouseDragged:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    if (_resizingColumn == kGroupColumn) {
        // Resizing group column
        CGFloat delta = location.x - _resizeStartX;
        CGFloat newWidth = MAX(40, MIN(300, _resizeStartWidth + delta));  // Clamp 40-300

        if ([_delegate respondsToSelector:@selector(headerBar:didResizeGroupColumnToWidth:)]) {
            [_delegate headerBar:self didResizeGroupColumnToWidth:newWidth];
        }

        [self setNeedsDisplay:YES];

    } else if (_resizingColumn >= 0) {
        // The column list can be replaced mid-gesture (settings reload); a
        // stale index would go out of range.
        if (_resizingColumn >= (NSInteger)_columns.count) {
            _resizingColumn = kNoColumn;
            [NSCursor pop];
            return;
        }

        // Resizing regular column
        CGFloat delta = location.x - _resizeStartX;
        if (_resizeFromLeftEdge) delta = -delta;
        CGFloat newWidth = MAX(40, _resizeStartWidth + delta);  // Min width 40

        if ([_delegate respondsToSelector:@selector(headerBar:didResizeColumn:toWidth:)]) {
            [_delegate headerBar:self didResizeColumn:_resizingColumn toWidth:newWidth];
        }

        [self setNeedsDisplay:YES];

    } else if (_draggingColumn >= 0) {
        // Same stale-index concern as the resize branch above.
        if (_draggingColumn >= (NSInteger)_columns.count) {
            _draggingColumn = kNoColumn;
            _dropTargetIndex = kNoColumn;
            return;
        }
        [self notePressAt:location];

        // Dragging column for reorder
        CGFloat dragDelta = location.x - ([self xOffsetForColumn:_draggingColumn]);
        _dragStartX = [self xOffsetForColumn:_draggingColumn] + _scrollOffset + dragDelta;

        // Calculate drop target
        _dropTargetIndex = [self columnAtX:location.x];
        if (_dropTargetIndex < 0) {
            // Off the end
            if (location.x > [self xOffsetForColumn:_columns.count - 1]) {
                _dropTargetIndex = _columns.count;
            } else {
                _dropTargetIndex = 0;
            }
        }

        [self setNeedsDisplay:YES];
    }
}

- (void)mouseUp:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    if (_resizingColumn == kGroupColumn) {
        // Finished resizing group column
        [NSCursor pop];

        if ([_delegate respondsToSelector:@selector(headerBar:didFinishResizingGroupColumn:)]) {
            [_delegate headerBar:self didFinishResizingGroupColumn:_groupColumnWidth];
        }

        _resizingColumn = kNoColumn;

    } else if (_resizingColumn >= 0) {
        [NSCursor pop];

        if (_resizingColumn < (NSInteger)_columns.count &&
            [_delegate respondsToSelector:@selector(headerBar:didFinishResizingColumn:)]) {
            [_delegate headerBar:self didFinishResizingColumn:_resizingColumn];
        }

        _resizingColumn = kNoColumn;

    } else if (_draggingColumn >= 0) {
        if (_draggingColumn < (NSInteger)_columns.count &&
            _dropTargetIndex >= 0 && _dropTargetIndex != _draggingColumn &&
            _dropTargetIndex != _draggingColumn + 1) {
            // Reorder columns
            if ([_delegate respondsToSelector:@selector(headerBar:didReorderColumnFrom:to:)]) {
                [_delegate headerBar:self didReorderColumnFrom:_draggingColumn to:_dropTargetIndex];
            }
        } else {
            // A click, not a drag: a single one, released on its column, with the pointer never far from the press. A
            // double click's second release is clickCount 2, so it sorts once; a drag that came back doesn't sort.
            [self notePressAt:location];
            NSInteger clickedColumn = [self columnAtX:location.x];
            if (clickedColumn >= 0 && clickedColumn == _draggingColumn && event.clickCount == 1 &&
                _pressTravel < kClickSlop) {
                if ([_delegate respondsToSelector:@selector(headerBar:didClickColumn:)]) {
                    [_delegate headerBar:self didClickColumn:clickedColumn];
                }
            }
        }

        _draggingColumn = kNoColumn;
        _dropTargetIndex = kNoColumn;
        [self setNeedsDisplay:YES];
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint windowPoint = event.locationInWindow;
    NSPoint screenPoint = [[self window] convertPointToScreen:windowPoint];
    NSPoint location = [self convertPoint:windowPoint fromView:nil];

    if ([_delegate respondsToSelector:@selector(headerBar:showColumnMenuForColumn:atScreenPoint:)]) {
        [_delegate headerBar:self showColumnMenuForColumn:[self columnAtX:location.x] atScreenPoint:screenPoint];
    }
}

#pragma mark - Cursor

- (BOOL)hasResizeHandleAtX:(CGFloat)x {
    NSInteger resizeHandle = [self resizeHandleAtX:x];
    return resizeHandle == kGroupColumn || resizeHandle >= 0;
}

// From the geometry as it is now, so a scroll or a resize can't leave it stale. A resize
// gesture has pushed its own cursor, and keeps it wherever the pointer goes.
- (void)cursorUpdate:(NSEvent *)event {
    if (_resizingColumn != kNoColumn) return;

    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    _resizeCursorShown = [self hasResizeHandleAtX:location.x];
    [(_resizeCursorShown ? [NSCursor resizeLeftRightCursor] : [NSCursor arrowCursor]) set];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    // cursorUpdate: only comes on entering the tracking area, which is the whole bar, so
    // moving along it onto a divider has to ask too. This fires at 60-120 Hz: only on a change.
    if ([self hasResizeHandleAtX:location.x] != _resizeCursorShown) {
        [self cursorUpdate:event];
    }

    // Update hovered column
    NSInteger newHovered = [self columnAtX:location.x];
    if (newHovered != _hoveredColumn) {
        _hoveredColumn = newHovered;
        self.toolTip = newHovered >= 0 ? _columns[newHovered].name : nil;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event {
    [[NSCursor arrowCursor] set];
    _resizeCursorShown = NO;
    if (_hoveredColumn >= 0) {
        _hoveredColumn = kNoColumn;
        self.toolTip = nil;
        [self setNeedsDisplay:YES];
    }
}

@end
