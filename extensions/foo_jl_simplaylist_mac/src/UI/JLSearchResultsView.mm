//
//  JLSearchResultsView.mm
//  foo_simplaylist_mac
//

#import "JLSearchResultsView.h"

#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <cmath>

namespace {

constexpr CGFloat kLineHeight = 22;
constexpr CGFloat kTopPadding = 4;
constexpr CGFloat kSideInset = 12;
constexpr CGFloat kRowInset = 20;  // a row's text and Show all, under their section's title
constexpr CGFloat kGap = 8;
constexpr CGFloat kBadgePadding = 4;
constexpr CGFloat kBadgeHeight = 14;
constexpr CGFloat kBarHeight = 8;  // a placeholder's grey bars
constexpr CGFloat kSelectionInset = 4;
constexpr CGFloat kStaleAlpha = 0.4;
constexpr CGFloat kDragDistance = 4;  // how far a press on a row moves before it drags the row (U3-1 P5)

NSFont *rowFont() {
    return [NSFont systemFontOfSize:[NSFont systemFontSize]];
}

NSFont *titleFont() {
    return [NSFont systemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightSemibold];
}

NSFont *headerFont() {
    return [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize] + 1];
}

NSFont *durationFont() {
    return [NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular];
}

NSFont *badgeFont() {
    return [NSFont systemFontOfSize:9 weight:NSFontWeightBold];
}

NSParagraphStyle *truncating() {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    return style;
}

// One line of text, vertically centred in the line, cut at the right with an ellipsis.
void drawLine(NSAttributedString *text, NSRect line, CGFloat x, CGFloat right) {
    if (right <= x || text.length == 0) return;
    const CGFloat height = std::ceil([text boundingRectWithSize:NSMakeSize(10000, 1000)
                                                        options:NSStringDrawingUsesLineFragmentOrigin].size.height);
    const NSRect rect = NSMakeRect(x, NSMinY(line) + std::floor((NSHeight(line) - height) / 2), right - x, height);
    [text drawWithRect:rect options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine];
}

bool isUsable(NSArray<JLSearchResultItem *> *items, NSInteger index) {
    return index >= 0 && index < (NSInteger)items.count && items[(NSUInteger)index].usable;
}

}  // namespace

@implementation JLSearchResultItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _section = @"";
        _title = @"";
        _subtitle = @"";
        _detail = @"";
        _badge = @"";
        _badgeNote = @"";
    }
    return self;
}

@end

@class JLSearchResultsRows;

// A usable item as the accessibility tree sees it: a row of the rows view's list.
@interface JLSearchResultsRowElement : NSAccessibilityElement
@property (nonatomic, weak) JLSearchResultsRows *rows;
@property (nonatomic) NSInteger index;
@end

// The rows: drawn in one drawRect:, first responder for the keys, the accessibility list.
@interface JLSearchResultsRows : NSView <NSViewToolTipOwner, NSDraggingSource>
@property (nonatomic, weak) JLSearchResultsView *owner;
@property (nonatomic, copy) NSArray<JLSearchResultItem *> *items;
@property (nonatomic) NSInteger selectedIndex;
- (CGFloat)contentHeight;
- (NSRect)frameOfItemAtIndex:(NSInteger)index;
- (NSInteger)itemIndexAtPoint:(NSPoint)point;
- (BOOL)selectIndex:(NSInteger)index notify:(BOOL)notify;
- (void)performVerb:(JLSearchResultVerb)verb index:(NSInteger)index;
- (BOOL)isFocusedRows;
@end

@implementation JLSearchResultsRowElement

- (BOOL)isAccessibilityFocused {
    JLSearchResultsRows *rows = self.rows;
    return rows && rows.isFocusedRows && rows.selectedIndex == self.index;
}

- (BOOL)isAccessibilitySelected {
    return self.rows.selectedIndex == self.index;
}

- (BOOL)accessibilityPerformPress {
    JLSearchResultsRows *rows = self.rows;
    if (!rows) return NO;
    [rows selectIndex:self.index notify:YES];
    [rows performVerb:JLSearchResultVerbReturn index:self.index];
    return YES;
}

@end

@implementation JLSearchResultsRows {
    NSArray<JLSearchResultItem *> *_items;
    NSInteger _selectedIndex;
    NSArray<JLSearchResultsRowElement *> *_elements;  // built when the accessibility tree asks; nil after a change
    NSInteger _dragFrom;  // the usable item a press landed on, until it moves far enough to drag it; -1 for none
    NSPoint _pressedAt;   // where, in this view
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = @[];
        _selectedIndex = -1;
        _dragFrom = -1;
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)becomeFirstResponder {
    const BOOL became = [super becomeFirstResponder];
    if (became) [self focusChanged];
    return became;
}

- (BOOL)resignFirstResponder {
    const BOOL resigned = [super resignFirstResponder];
    if (resigned) [self focusChanged];
    return resigned;
}

- (void)focusChanged {
    [self setNeedsDisplay:YES];
    JLSearchResultsView *owner = self.owner;
    if (owner.onFocusChanged) owner.onFocusChanged();
}

- (BOOL)isFocusedRows {
    return self.window != nil && self.window.firstResponder == self;
}

- (NSArray<JLSearchResultItem *> *)items {
    return _items;
}

- (void)setItems:(NSArray<JLSearchResultItem *> *)items {
    _items = [items copy] ?: @[];
    // A press waiting to drag is for the item it landed on: new items (Local's next delivery) may put another one at its
    // index, so it drags nothing.
    _dragFrom = -1;
    if (!isUsable(_items, _selectedIndex)) _selectedIndex = -1;
    _elements = nil;
    [self placeToolTips];
    [self setNeedsDisplay:YES];
    NSAccessibilityPostNotification(self, NSAccessibilityLayoutChangedNotification);
}

- (NSInteger)selectedIndex {
    return _selectedIndex;
}

- (void)setSelectedIndex:(NSInteger)index {
    [self selectIndex:index notify:NO];
}

// The selection at index (none for an index that isn't a usable item), shown; notify: tell the element, which marks the
// item's source. YES when an item is selected.
- (BOOL)selectIndex:(NSInteger)index notify:(BOOL)notify {
    const NSInteger selected = isUsable(_items, index) ? index : -1;
    const BOOL changed = selected != _selectedIndex;
    _selectedIndex = selected;
    if (changed) {
        [self setNeedsDisplay:YES];
        NSAccessibilityPostNotification(self, NSAccessibilitySelectedChildrenChangedNotification);
    }
    if (selected < 0) return NO;
    [self scrollRectToVisible:[self frameOfItemAtIndex:selected]];
    if (changed && self.isFocusedRows) {
        for (JLSearchResultsRowElement *element in [self rowElements]) {
            if (element.index == selected) {
                NSAccessibilityPostNotification(element, NSAccessibilityFocusedUIElementChangedNotification);
            }
        }
    }
    JLSearchResultsView *owner = self.owner;
    if (notify && owner.onSelect) owner.onSelect(selected);
    return YES;
}

- (CGFloat)contentHeight {
    return _items.count == 0 ? 0 : kTopPadding + (CGFloat)_items.count * kLineHeight + kTopPadding;
}

- (NSRect)frameOfItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_items.count) return NSZeroRect;
    return NSMakeRect(0, kTopPadding + (CGFloat)index * kLineHeight, self.bounds.size.width, kLineHeight);
}

- (NSInteger)itemIndexAtPoint:(NSPoint)point {
    if (point.x < 0 || point.x >= self.bounds.size.width || point.y < kTopPadding) return -1;
    const NSInteger index = (NSInteger)std::floor((point.y - kTopPadding) / kLineHeight);
    return index >= 0 && index < (NSInteger)_items.count ? index : -1;
}

- (void)setFrameSize:(NSSize)newSize {
    const BOOL widthChanged = newSize.width != self.frame.size.width;
    [super setFrameSize:newSize];
    if (widthChanged) {
        _elements = nil;
        [self placeToolTips];
    }
}

#pragma mark - Drawing

// A row's right end: the duration, then the badge left of it. Each rect is empty when the row has none.
- (void)rightPartsOf:(JLSearchResultItem *)item
                line:(NSRect)line
            duration:(NSRect *)durationRect
               badge:(NSRect *)badgeRect {
    CGFloat right = NSWidth(line) - kSideInset;
    *durationRect = NSZeroRect;
    *badgeRect = NSZeroRect;
    NSString *duration = [JLSearchResultsView durationText:item.duration];
    if (duration.length > 0) {
        const NSSize size = [duration sizeWithAttributes:@{NSFontAttributeName: durationFont()}];
        const CGFloat width = std::ceil(size.width);
        *durationRect = NSMakeRect(right - width, NSMinY(line), width, NSHeight(line));
        right -= width + kGap;
    }
    if (item.badge.length > 0) {
        const NSSize size = [item.badge sizeWithAttributes:@{NSFontAttributeName: badgeFont()}];
        const CGFloat width = std::ceil(size.width) + 2 * kBadgePadding;
        *badgeRect = NSMakeRect(right - width, NSMinY(line) + std::floor((NSHeight(line) - kBadgeHeight) / 2), width,
                                kBadgeHeight);
    }
}

- (void)drawRow:(JLSearchResultItem *)item line:(NSRect)line selected:(BOOL)selected emphasized:(BOOL)emphasized {
    const CGFloat alpha = item.state == JLSearchResultRowStale ? kStaleAlpha : 1;
    NSColor *primary = selected && emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor labelColor];
    NSColor *secondary =
        selected && emphasized ? [NSColor alternateSelectedControlTextColor] : [NSColor secondaryLabelColor];
    primary = [primary colorWithAlphaComponent:alpha];
    secondary = [secondary colorWithAlphaComponent:alpha * (selected && emphasized ? 0.85 : 1)];
    NSRect durationRect, badgeRect;
    [self rightPartsOf:item line:line duration:&durationRect badge:&badgeRect];
    CGFloat right = NSWidth(line) - kSideInset;
    if (!NSIsEmptyRect(durationRect)) {
        NSAttributedString *duration = [[NSAttributedString alloc]
            initWithString:[JLSearchResultsView durationText:item.duration]
                attributes:@{NSFontAttributeName: durationFont(), NSForegroundColorAttributeName: secondary}];
        drawLine(duration, durationRect, NSMinX(durationRect), NSMaxX(durationRect) + 1);
        right = NSMinX(durationRect) - kGap;
    }
    if (!NSIsEmptyRect(badgeRect)) {
        NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(badgeRect, 0.5, 0.5) xRadius:3 yRadius:3];
        [secondary setStroke];
        [outline stroke];
        NSAttributedString *badge = [[NSAttributedString alloc]
            initWithString:item.badge
                attributes:@{NSFontAttributeName: badgeFont(), NSForegroundColorAttributeName: secondary}];
        drawLine(badge, badgeRect, NSMinX(badgeRect) + kBadgePadding, NSMaxX(badgeRect));
        right = NSMinX(badgeRect) - kGap;
    }
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc]
        initWithString:item.title
            attributes:@{NSFontAttributeName: rowFont(), NSForegroundColorAttributeName: primary,
                         NSParagraphStyleAttributeName: truncating()}];
    NSString *more = item.subtitle;
    if (item.detail.length > 0) more = more.length > 0 ? [NSString stringWithFormat:@"%@ · %@", more, item.detail] : item.detail;
    if (more.length > 0) {
        [text appendAttributedString:[[NSAttributedString alloc]
                                         initWithString:[@"   " stringByAppendingString:more]
                                             attributes:@{NSFontAttributeName: rowFont(),
                                                          NSForegroundColorAttributeName: secondary,
                                                          NSParagraphStyleAttributeName: truncating()}]];
    }
    drawLine(text, line, kRowInset, right);
}

- (void)drawPlaceholderBars:(NSRect)line showAll:(BOOL)showAll {
    [[NSColor quaternaryLabelColor] setFill];
    const CGFloat y = NSMinY(line) + std::floor((NSHeight(line) - kBarHeight) / 2);
    const CGFloat width = NSWidth(line);
    const CGFloat title = std::max<CGFloat>(0, std::min<CGFloat>(showAll ? 90 : 200, (width - kRowInset - kSideInset) * 0.45));
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(kRowInset, y, title, kBarHeight) xRadius:3 yRadius:3] fill];
    if (showAll || width < kRowInset + title + 2 * kGap + 32 + kSideInset) return;
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(width - kSideInset - 32, y, 32, kBarHeight) xRadius:3 yRadius:3]
        fill];
}

- (void)drawRect:(NSRect)dirtyRect {
    const BOOL emphasized = self.isFocusedRows && self.window.isKeyWindow;
    for (NSInteger i = 0; i < (NSInteger)_items.count; i++) {
        const NSRect line = [self frameOfItemAtIndex:i];
        if (!NSIntersectsRect(line, dirtyRect)) continue;
        JLSearchResultItem *item = _items[(NSUInteger)i];
        const BOOL selected = i == _selectedIndex;
        if (selected) {
            [(emphasized ? [NSColor selectedContentBackgroundColor] : [NSColor unemphasizedSelectedContentBackgroundColor])
                setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(line, kSelectionInset, 1) xRadius:4 yRadius:4] fill];
        }
        switch (item.type) {
            case JLSearchResultItemSourceHeader:
                drawLine([[NSAttributedString alloc]
                             initWithString:item.title
                                 attributes:@{NSFontAttributeName: headerFont(),
                                              NSForegroundColorAttributeName: [NSColor labelColor],
                                              NSParagraphStyleAttributeName: truncating()}],
                         line, kSideInset, NSWidth(line) - kSideInset);
                break;
            case JLSearchResultItemSectionTitle:
                drawLine([[NSAttributedString alloc]
                             initWithString:item.title
                                 attributes:@{NSFontAttributeName: titleFont(),
                                              NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                                              NSParagraphStyleAttributeName: truncating()}],
                         line, kSideInset, NSWidth(line) - kSideInset);
                break;
            case JLSearchResultItemRow:
                if (item.state == JLSearchResultRowFilled || item.state == JLSearchResultRowStale) {
                    [self drawRow:item line:line selected:selected emphasized:emphasized];
                } else if (item.state == JLSearchResultRowPlaceholder) {
                    [self drawPlaceholderBars:line showAll:NO];
                }
                break;
            case JLSearchResultItemShowAll:
                if (item.state == JLSearchResultRowFilled) {
                    NSColor *color = selected && emphasized ? [NSColor alternateSelectedControlTextColor]
                                                            : [NSColor linkColor];
                    drawLine([[NSAttributedString alloc]
                                 initWithString:item.title
                                     attributes:@{NSFontAttributeName: rowFont(), NSForegroundColorAttributeName: color,
                                                  NSParagraphStyleAttributeName: truncating()}],
                             line, kRowInset, NSWidth(line) - kSideInset);
                } else if (item.state == JLSearchResultRowPlaceholder) {
                    [self drawPlaceholderBars:line showAll:YES];
                }
                break;
        }
    }
}

#pragma mark - Tooltips

- (void)placeToolTips {
    [self removeAllToolTips];
    for (NSInteger i = 0; i < (NSInteger)_items.count; i++) {
        JLSearchResultItem *item = _items[(NSUInteger)i];
        if (item.type != JLSearchResultItemRow || item.badge.length == 0 || item.badgeNote.length == 0) continue;
        NSRect durationRect, badgeRect;
        [self rightPartsOf:item line:[self frameOfItemAtIndex:i] duration:&durationRect badge:&badgeRect];
        if (!NSIsEmptyRect(badgeRect)) [self addToolTipRect:badgeRect owner:self userData:(void *)(intptr_t)i];
    }
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    const NSInteger index = (NSInteger)(intptr_t)data;
    return index >= 0 && index < (NSInteger)_items.count ? _items[(NSUInteger)index].badgeNote : @"";
}

#pragma mark - Keys and the mouse

- (void)performVerb:(JLSearchResultVerb)verb index:(NSInteger)index {
    JLSearchResultsView *owner = self.owner;
    if (isUsable(_items, index) && owner.onVerb) owner.onVerb(verb, index);
}

- (void)moveToField {
    JLSearchResultsView *owner = self.owner;
    if (owner.onMoveToField) owner.onMoveToField();
}

// Up or Down over the usable items; Up from the first goes to the field, Down past the last stays.
- (void)moveSelection:(int)direction {
    if (_selectedIndex < 0) {
        if (direction < 0) {
            [self moveToField];
        } else {
            [self.owner selectFirstUsable];
        }
        return;
    }
    NSInteger next = _selectedIndex + direction;
    while (next >= 0 && next < (NSInteger)_items.count && !_items[(NSUInteger)next].usable) next += direction;
    if (next >= 0 && next < (NSInteger)_items.count) {
        [self selectIndex:next notify:YES];
    } else if (direction < 0) {
        [self moveToField];
    }
}

// Left or Right (S46): the first usable row of the source before or after the selected row's that has one; stays at the ends.
- (void)moveToSource:(int)direction {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_items.count) return;
    const NSInteger from = _items[(NSUInteger)_selectedIndex].source;
    NSInteger found = -1;
    for (NSInteger i = _selectedIndex + direction; i >= 0 && i < (NSInteger)_items.count; i += direction) {
        JLSearchResultItem *item = _items[(NSUInteger)i];
        if (item.source == from || !item.usable) continue;
        if (found >= 0 && _items[(NSUInteger)found].source != item.source) break;
        found = i;
        if (direction > 0) break;  // going back, on to that source's first
    }
    if (found >= 0) [self selectIndex:found notify:YES];
}

- (void)keyDown:(NSEvent *)event {
    NSString *keys = event.charactersIgnoringModifiers;
    const unichar key = keys.length > 0 ? [keys characterAtIndex:0] : 0;
    const NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (flags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) {
        [super keyDown:event];
        return;
    }
    switch (key) {
        case NSUpArrowFunctionKey:
            [self moveSelection:-1];
            return;
        case NSDownArrowFunctionKey:
            [self moveSelection:1];
            return;
        case NSLeftArrowFunctionKey:
        case NSRightArrowFunctionKey:
            if (flags & (NSEventModifierFlagShift | NSEventModifierFlagOption)) break;
            [self moveToSource:key == NSRightArrowFunctionKey ? 1 : -1];
            return;
        case 0x1b:  // Esc
            [self moveToField];
            return;
        case '\r':
        case NSEnterCharacter:
            // Shift+Return acts as Return (U3-1 D9); Option+Return shows.
            [self performVerb:(flags & NSEventModifierFlagOption) ? JLSearchResultVerbShow : JLSearchResultVerbReturn
                        index:_selectedIndex];
            return;
        case 'q':
        case 'Q':
            if ((flags & NSEventModifierFlagOption) == 0) {
                [self performVerb:JLSearchResultVerbQueue index:_selectedIndex];
                return;
            }
            break;
        default:
            break;
    }
    [super keyDown:event];
}

- (void)mouseDown:(NSEvent *)event {
    _dragFrom = -1;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    const NSInteger index = [self itemIndexAtPoint:point];
    if (index < 0) return;
    JLSearchResultItem *item = _items[(NSUInteger)index];
    if (item.type == JLSearchResultItemSourceHeader) {
        JLSearchResultsView *owner = self.owner;
        if (owner.onMarkSource) owner.onMarkSource(item.source);
        return;
    }
    if (!item.usable) return;  // stale rows, placeholders, titles and blanks do nothing (D21)
    [self.window makeFirstResponder:self];
    [self selectIndex:index notify:YES];
    if (event.clickCount >= 2) {
        [self performVerb:JLSearchResultVerbReturn index:index];
        return;
    }
    _dragFrom = index;
    _pressedAt = point;
}

// A press on a usable row that moves kDragDistance or more drags it (U3-1 P5), once: the owner's writer, or no drag.
- (void)mouseDragged:(NSEvent *)event {
    if (_dragFrom < 0) return;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (std::hypot(point.x - _pressedAt.x, point.y - _pressedAt.y) < kDragDistance) return;
    const NSInteger index = _dragFrom;
    _dragFrom = -1;
    NSDraggingItem *item = [self.owner draggingItemAtIndex:index];
    if (!item) return;
    NSDraggingSession *session = [self beginDraggingSessionWithItems:@[item] event:event source:self];
    session.animatesToStartingPositionsOnCancelOrFail = YES;
}

- (void)mouseUp:(NSEvent *)event {
    _dragFrom = -1;
    [super mouseUp:event];
}

// Copy only, in the app and out of it, whatever "Drag to Finder moves files" says for a panel (D26).
- (NSDragOperation)draggingSession:(NSDraggingSession *)session
    sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return NSDragOperationCopy;
}

// The line as drawn: a drag's image.
- (NSImage *)imageOfLine:(NSRect)line {
    NSBitmapImageRep *rep = NSIsEmptyRect(line) ? nil : [self bitmapImageRepForCachingDisplayInRect:line];
    if (!rep) return nil;
    [self cacheDisplayInRect:line toBitmapImageRep:rep];
    NSImage *image = [[NSImage alloc] initWithSize:line.size];
    [image addRepresentation:rep];
    return image;
}

#pragma mark - Drops

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return NSDragOperationNone;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return NSDragOperationNone;
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return NO;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    return NO;
}

#pragma mark - Accessibility

- (NSArray<JLSearchResultsRowElement *> *)rowElements {
    if (_elements) return _elements;
    NSMutableArray<JLSearchResultsRowElement *> *elements = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)_items.count; i++) {
        JLSearchResultItem *item = _items[(NSUInteger)i];
        if (!item.usable) continue;
        JLSearchResultsRowElement *element = [[JLSearchResultsRowElement alloc] init];
        element.rows = self;
        element.index = i;
        element.accessibilityParent = self;
        element.accessibilityRole = NSAccessibilityRowRole;
        element.accessibilityLabel = [JLSearchResultsView accessibilityLabelOf:item];
        element.accessibilityFrameInParentSpace = [self frameOfItemAtIndex:i];
        [elements addObject:element];
    }
    _elements = elements;
    return _elements;
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityListRole;
}

- (NSString *)accessibilityLabel {
    return @"Search results";
}

- (NSArray *)accessibilityChildren {
    return [self rowElements];
}

- (NSArray *)accessibilitySelectedChildren {
    for (JLSearchResultsRowElement *element in [self rowElements]) {
        if (element.index == _selectedIndex) return @[element];
    }
    return @[];
}

@end

@implementation JLSearchResultsView {
    NSScrollView *_scroll;
    JLSearchResultsRows *_rows;
    NSVisualEffectView *_glass;
    BOOL _fill;
    BOOL _ownBlur;
}

+ (CGFloat)lineHeight {
    return kLineHeight;
}

+ (CGFloat)topPadding {
    return kTopPadding;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _fill = YES;
        // Nothing past its bounds (run18: the Glass-off shots had no field or strip). From macOS 14 a view doesn't clip
        // unless told, AppKit backs it with a content layer wider than the view, and drawRect:'s dirty rect reaches past
        // the bounds: the fill painted over the field and the strip, earlier siblings above it. As the status pill's.
        self.clipsToBounds = YES;
        _rows = [[JLSearchResultsRows alloc] initWithFrame:NSZeroRect];
        _rows.owner = self;
        _scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
        _scroll.drawsBackground = NO;
        _scroll.contentView.drawsBackground = NO;
        _scroll.borderType = NSNoBorder;
        _scroll.hasVerticalScroller = YES;
        _scroll.autohidesScrollers = YES;
        _scroll.automaticallyAdjustsContentInsets = NO;
        _scroll.documentView = _rows;
        [self addSubview:_scroll];
        [self placeParts];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [self placeParts];
}

// The scroll view over the whole view, the rows as wide as its clip and at least as tall, so they cover it.
- (void)placeParts {
    const NSRect bounds = self.bounds;
    _glass.frame = bounds;
    _scroll.frame = bounds;
    const NSSize clip = _scroll.contentView.bounds.size;
    [_rows setFrameSize:NSMakeSize(clip.width, std::max(clip.height, [_rows contentHeight]))];
}

- (NSArray<JLSearchResultItem *> *)items {
    return _rows.items;
}

- (void)setItems:(NSArray<JLSearchResultItem *> *)items {
    _rows.items = items;
    [self placeParts];
}

- (NSInteger)selectedIndex {
    return _rows.selectedIndex;
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    _rows.selectedIndex = selectedIndex;
}

- (BOOL)selectFirstUsable {
    NSArray<JLSearchResultItem *> *items = _rows.items;
    for (NSInteger i = 0; i < (NSInteger)items.count; i++) {
        if (items[(NSUInteger)i].usable) return [_rows selectIndex:i notify:YES];
    }
    return NO;
}

- (BOOL)selectFirstUsableOfSource:(NSInteger)source {
    NSArray<JLSearchResultItem *> *items = _rows.items;
    for (NSInteger i = 0; i < (NSInteger)items.count; i++) {
        JLSearchResultItem *item = items[(NSUInteger)i];
        if (item.usable && item.source == source) return [_rows selectIndex:i notify:YES];
    }
    return [self selectFirstUsable];
}

- (NSView *)rowsView {
    return _rows;
}

- (BOOL)hasFocus {
    return _rows.isFocusedRows;
}

- (NSRect)frameOfItemAtIndex:(NSInteger)index {
    return [_rows frameOfItemAtIndex:index];
}

- (NSInteger)itemIndexAtPoint:(NSPoint)point {
    return [_rows itemIndexAtPoint:point];
}

- (BOOL)fill {
    return _fill;
}

- (void)setFill:(BOOL)fill {
    if (fill == _fill) return;
    _fill = fill;
    [self setNeedsDisplay:YES];
}

- (BOOL)ownBlur {
    return _ownBlur;
}

- (void)setOwnBlur:(BOOL)ownBlur {
    if (ownBlur == _ownBlur) return;
    _ownBlur = ownBlur;
    if (ownBlur) {
        // The shared helper, so the material and blending match the panels' glass.
        _glass = (NSVisualEffectView *)fb2k_ui::createGlassContainer(self.bounds);
        [self addSubview:_glass positioned:NSWindowBelow relativeTo:nil];
    } else {
        [_glass removeFromSuperview];
        _glass = nil;
    }
}

// The bounds' part of the dirty rect alone, which can reach past them (above).
- (void)drawRect:(NSRect)dirtyRect {
    if (!_fill) return;
    [fb2k_ui::backgroundColor() setFill];
    NSRectFill(NSIntersectionRect(dirtyRect, self.bounds));
}

- (NSDraggingItem *)draggingItemAtIndex:(NSInteger)index {
    if (!isUsable(_rows.items, index) || !_dragWriter) return nil;
    id<NSPasteboardWriting> writer = _dragWriter(index);
    if (!writer) return nil;
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:writer];
    const NSRect line = [_rows frameOfItemAtIndex:index];
    [item setDraggingFrame:line contents:[_rows imageOfLine:line]];
    return item;
}

- (NSDragOperation)dragOperationMaskForContext:(NSDraggingContext)context {
    NSDraggingSession *none = nil;
    return [_rows draggingSession:none sourceOperationMaskForDraggingContext:context];
}

- (void)refuseDragTypes:(NSArray<NSPasteboardType> *)types {
    if (types.count == 0) return;
    [self registerForDraggedTypes:types];
    [_rows registerForDraggedTypes:types];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return NSDragOperationNone;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return NSDragOperationNone;
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return NO;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    return NO;
}

+ (NSString *)durationText:(double)seconds {
    if (!(seconds > 0)) return @"";
    const long total = std::lround(seconds);
    const long hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60;
    if (hours > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", hours, minutes, rest];
    return [NSString stringWithFormat:@"%ld:%02ld", minutes, rest];
}

+ (NSString *)accessibilityLabelOf:(JLSearchResultItem *)item {
    if (!item.usable) return @"";
    if (item.type == JLSearchResultItemShowAll) return item.title;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in @[item.title, item.subtitle, item.section]) {
        if (part.length > 0) [parts addObject:part];
    }
    return [parts componentsJoinedByString:@", "];
}

@end
