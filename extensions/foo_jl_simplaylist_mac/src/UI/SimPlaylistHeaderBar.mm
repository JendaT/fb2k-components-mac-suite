//
//  SimPlaylistHeaderBar.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistHeaderBar.h"
#import "../Core/ColumnDefinition.h"

#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"
#include "simplaylist/HeaderBarModel.h"
#include "../Core/CoreNames.h"

#include <memory>

using jl::cg, jl::ns, jl::pointer, jl::rect, jl::size, jl::str;

static const CGFloat kChevronPointSize = 8;

@interface SimPlaylistHeaderBar ()
@property (nonatomic, assign) CGFloat scrollOffset;
@property (nonatomic, strong) NSTrackingArea *trackingArea;
@property (nonatomic, strong, nullable) NSDictionary *headerTextAttrs;
@property (nonatomic, assign) fb2k_ui::SizeVariant headerTextAttrsSize;
// The chevron as last made, by direction: rebuilt only when that changes.
@property (nonatomic, strong, nullable) NSImage *chevronImage;
@property (nonatomic, assign) BOOL chevronImageDescending;
- (void)modelWantsRedraw;
@end

namespace {

// What the model tells, passed on to the bar and its delegate. The bar owns it.
struct BarEvents final : HeaderEvents {
    explicit BarEvents(SimPlaylistHeaderBar *b) : bar(b) {}

    void groupResized(double width) override {
        if ([bar.delegate respondsToSelector:@selector(headerBar:didResizeGroupColumnToWidth:)])
            [bar.delegate headerBar:bar didResizeGroupColumnToWidth:width];
    }
    void groupResizeEnded(double width) override {
        if ([bar.delegate respondsToSelector:@selector(headerBar:didFinishResizingGroupColumn:)])
            [bar.delegate headerBar:bar didFinishResizingGroupColumn:width];
    }
    void columnResized(int column, double width) override {
        if ([bar.delegate respondsToSelector:@selector(headerBar:didResizeColumn:toWidth:)])
            [bar.delegate headerBar:bar didResizeColumn:column toWidth:width];
    }
    void columnResizeEnded(int column) override {
        if ([bar.delegate respondsToSelector:@selector(headerBar:didFinishResizingColumn:)])
            [bar.delegate headerBar:bar didFinishResizingColumn:column];
    }
    void columnMoved(int from, int before) override {
        if ([bar.delegate respondsToSelector:@selector(headerBar:didReorderColumnFrom:to:)])
            [bar.delegate headerBar:bar didReorderColumnFrom:from to:before];
    }
    void clicked(int column) override {
        if ([bar.delegate respondsToSelector:@selector(headerBar:didClickColumn:)])
            [bar.delegate headerBar:bar didClickColumn:column];
    }
    void menuWanted(int column, jl::Point at) override {
        if (![bar.delegate respondsToSelector:@selector(headerBar:showColumnMenuForColumn:atScreenPoint:)]) return;
        const NSPoint screenPoint = [bar.window convertPointToScreen:[bar convertPoint:cg(at) toView:nil]];
        [bar.delegate headerBar:bar showColumnMenuForColumn:column atScreenPoint:screenPoint];
    }
    void redraw() override { [bar modelWantsRedraw]; }
    void cursor(jl::Cursor c) override {
        [(c == jl::Cursor::ResizeColumn ? [NSCursor resizeLeftRightCursor] : [NSCursor arrowCursor]) set];
    }
    void toolTip(std::string text) override { bar.toolTip = text.empty() ? nil : ns(text); }

    __unsafe_unretained SimPlaylistHeaderBar *bar;
};

}  // namespace

@implementation SimPlaylistHeaderBar {
    std::unique_ptr<BarEvents> _events;
    std::unique_ptr<HeaderBarModel> _model;
    std::shared_ptr<jl::TextMeasurer> _measurer;
    HeaderMetrics _metrics;
    BOOL _drawing;
}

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
    _lockedColumnIndex = HeaderBarModel::kNoColumn;
    _events = std::make_unique<BarEvents>(self);
    _model = std::make_unique<HeaderBarModel>(_metrics, *_events);
    _measurer = jl::makeTextMeasurer();
}

// The columns are replaced from settings reloads and from the controller's own persist path, which can happen in the
// middle of a gesture: it ends, also when they are the same ones.
- (void)setColumns:(NSArray<ColumnDefinition *> *)columns {
    _columns = columns;
    [self updateModel];
    _model->columnsReplaced();
    self.toolTip = nil;
}

// The model's state from what the bar has now. Before each use of it: the delegate changes a column's width in place.
- (void)updateModel {
    HeaderMetrics metrics;
    metrics.height = fb2k_ui::headerHeight(_headerSize);
    metrics.handle = fb2k_ui::kResizeHandleWidth;
    metrics.font.size = fb2k_ui::headerFontSize(_headerSize);
    if (_sortIndicatorIdentifier.length > 0) metrics.chevron = size([self chevronForDescending:_sortIndicatorDescending].size);
    if (metrics.height != _metrics.height || metrics.font != _metrics.font || metrics.chevron != _metrics.chevron) {
        _metrics = metrics;
        _model->setMetrics(metrics);
    }

    HeaderState state;
    state.columns.reserve(_columns.count);
    for (ColumnDefinition *column in _columns) {
        state.columns.push_back({str(column.identifier), str(column.name), str(column.shortHeading), column.width,
                                 column.alignment == ColumnAlignmentRight    ? jl::Align::Right
                                 : column.alignment == ColumnAlignmentCenter ? jl::Align::Centre
                                                                             : jl::Align::Left});
    }
    state.groupWidth = _groupColumnWidth;
    state.gutter = _decorationGutterWidth;
    state.scroll = _scrollOffset;
    state.locked = static_cast<int>(_lockedColumnIndex);
    state.sortId = str(_sortIndicatorIdentifier);
    state.sortDescending = _sortIndicatorDescending;
    _model->setState(std::move(state));
}

- (void)modelWantsRedraw {
    if (!_drawing) [self setNeedsDisplay:YES];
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

- (NSRect)rectOfColumn:(NSInteger)columnIndex {
    [self updateModel];
    return cg(_model->rectOf(static_cast<int>(columnIndex)));
}

// For the tests: HeaderBarModel::kGroupColumn for the group column's handle, kNoColumn for none, else the column.
- (NSInteger)resizeHandleAtX:(CGFloat)x {
    [self updateModel];
    return _model->handleAt(x);
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    _drawing = YES;
    [self updateModel];
    _drawing = NO;
    const HeaderPlan plan = _model->plan(size(self.bounds.size), self.window.backingScaleFactor, rect(dirtyRect), *_measurer);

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
        NSRectFillUsingOperation(NSMakeRect(0, 0, NSWidth(self.bounds), 1), NSCompositingOperationSourceOver);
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

    if (plan.groupDivider) [self drawDivider:cg(*plan.groupDivider)];
    // Column by column: at a width that isn't whole a cell's fill meets the divider before it.
    auto cell = plan.cells.begin();
    int column = plan.firstDivider;
    for (const jl::Rect &divider : plan.dividers) {
        if (cell != plan.cells.end() && cell->column == column) [self drawHeaderCell:*cell++];
        [self drawDivider:cg(divider)];
        column++;
    }

    // Drop indicator during drag
    if (plan.dropMark) {
        [fb2k_ui::focusRingColor() setFill];
        NSRectFill(cg(*plan.dropMark));
    }
    if (plan.dragged) {
        [[fb2k_ui::headerBackgroundColor(_accentMode) colorWithAlphaComponent:plan.draggedAlpha] setFill];
        NSRectFill(cg(plan.dragged->box));
        [self drawHeaderCell:*plan.dragged];
        [fb2k_ui::focusRingColor() setStroke];
        [[NSBezierPath bezierPathWithRect:cg(plan.draggedBorder)] stroke];
    }

    // Bottom border (darker separator line)
    [fb2k_ui::headerBottomBorderColor() setFill];
    NSRectFillUsingOperation(cg(plan.bottomLine), NSCompositingOperationSourceOver);
}

- (void)drawDivider:(NSRect)divider {
    [fb2k_ui::headerDividerColor() setFill];
    NSRectFillUsingOperation(divider, NSCompositingOperationSourceOver);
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
    return ns(HeaderColumn{.id = str(column.identifier), .name = str(column.name)}.sortKey());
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

- (void)drawSortChevron:(BOOL)descending inRect:(NSRect)target {
    NSImage *chevron = [self chevronForDescending:descending];
    // The symbol's own pixels as a mask for the colour: what a template image draws as.
    NSImage *tinted = [NSImage imageWithSize:target.size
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

- (void)drawHeaderCell:(const HeaderCell &)cell {
    if (cell.highlighted) {
        [[fb2k_ui::textColor() colorWithAlphaComponent:0.06] setFill];
        NSRectFillUsingOperation(cg(cell.box), NSCompositingOperationSourceOver);
    }
    if (cell.chevron) [self drawSortChevron:cell.chevronDown inRect:cg(*cell.chevron)];
    if (cell.title.empty()) return;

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
    [ns(cell.title) drawInRect:cg(cell.titleBox) withAttributes:_headerTextAttrs];
}

#pragma mark - Mouse Events

- (void)mouseDown:(NSEvent *)event {
    [self updateModel];
    _model->press(pointer(event, self));
}

- (void)mouseDragged:(NSEvent *)event {
    [self updateModel];
    _model->drag(pointer(event, self));
}

- (void)mouseUp:(NSEvent *)event {
    [self updateModel];
    _model->release(pointer(event, self));
}

- (void)rightMouseDown:(NSEvent *)event {
    [self updateModel];
    _model->press(pointer(event, self));
}

// From the geometry as it is now, so a scroll or a resize can't leave it stale. It only comes on entering the tracking
// area, which is the whole bar: along the bar mouseMoved: asks.
- (void)cursorUpdate:(NSEvent *)event {
    [self updateModel];
    _model->cursorWanted(pointer(event, self).at);
}

- (void)mouseMoved:(NSEvent *)event {
    [self updateModel];
    _model->hover(pointer(event, self).at);
}

- (void)mouseExited:(NSEvent *)event {
    [self updateModel];
    _model->hover(std::nullopt);
}

@end
