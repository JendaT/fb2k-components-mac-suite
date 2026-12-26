//
//  JLSearchResultsView.mm
//  foo_simplaylist_mac
//

#import "JLSearchResultsView.h"

#import "../../../../shared/UIStyles.h"

#include "../Core/CoreNames.h"
#include "Bridge.h"
#include "Services.h"

#include <algorithm>
#include <optional>
#include <vector>

using SearchSession::ItemType;
using SearchSession::RowState;

static_assert(static_cast<NSInteger>(ItemType::SourceHeader) == JLSearchResultItemSourceHeader &&
              static_cast<NSInteger>(ItemType::SectionTitle) == JLSearchResultItemSectionTitle &&
              static_cast<NSInteger>(ItemType::Row) == JLSearchResultItemRow &&
              static_cast<NSInteger>(ItemType::ShowAll) == JLSearchResultItemShowAll);
static_assert(static_cast<NSInteger>(RowState::Filled) == JLSearchResultRowFilled &&
              static_cast<NSInteger>(RowState::Stale) == JLSearchResultRowStale &&
              static_cast<NSInteger>(RowState::Placeholder) == JLSearchResultRowPlaceholder &&
              static_cast<NSInteger>(RowState::Blank) == JLSearchResultRowBlank);
static_assert(static_cast<NSInteger>(SearchRowVerbs::Verb::Return) == JLSearchResultVerbReturn &&
              static_cast<NSInteger>(SearchRowVerbs::Verb::Show) == JLSearchResultVerbShow &&
              static_cast<NSInteger>(SearchRowVerbs::Verb::Queue) == JLSearchResultVerbQueue);

namespace {

SearchResultItem coreItem(JLSearchResultItem *item) {
    return {.type = static_cast<ItemType>(item.type),
            .state = static_cast<RowState>(item.state),
            .source = item.source,
            .section = jl::str(item.section),
            .title = jl::str(item.title),
            .subtitle = jl::str(item.subtitle),
            .detail = jl::str(item.detail),
            .duration = item.duration,
            .badge = jl::str(item.badge),
            .badgeNote = jl::str(item.badgeNote),
            .usable = static_cast<bool>(item.usable)};
}

jl::TextMeasurer &measurer() {
    static const auto *made = new std::shared_ptr<jl::TextMeasurer>(jl::makeTextMeasurer());
    return **made;
}

NSColor *colourOf(const SearchResultRun &run) {
    NSColor *colour = [NSColor labelColor];
    switch (run.colour) {
        case SearchResultColour::Text: break;
        case SearchResultColour::SecondaryText: colour = [NSColor secondaryLabelColor]; break;
        case SearchResultColour::SelectedText: colour = [NSColor alternateSelectedControlTextColor]; break;
        case SearchResultColour::Link: colour = [NSColor linkColor]; break;
        case SearchResultColour::Bar: colour = [NSColor quaternaryLabelColor]; break;
    }
    return run.alpha ? [colour colorWithAlphaComponent:*run.alpha] : colour;
}

void draw(const SearchResultText &text) {
    NSMutableParagraphStyle *truncating = [[NSMutableParagraphStyle alloc] init];
    truncating.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font = jl::font(text.font);
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    for (const SearchResultRun &run : text.runs) {
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:jl::ns(run.text)
                                                                    attributes:@{NSFontAttributeName : font,
                                                                                 NSForegroundColorAttributeName : colourOf(run),
                                                                                 NSParagraphStyleAttributeName : truncating}]];
    }
    const CGFloat height = std::ceil([out boundingRectWithSize:NSMakeSize(10000, 1000)
                                                       options:NSStringDrawingUsesLineFragmentOrigin].size.height);
    [out drawWithRect:NSMakeRect(text.box.x, SearchResultsModel::textTop(text.box, height), text.box.w, height)
              options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine];
}

// The key itself, not what a dead key before it makes of its text: an accent, then Q, still queues. A line feed isn't Return.
jl::KeyInput pressedKey(NSEvent *event) {
    NSString *keys = event.charactersIgnoringModifiers;
    if (keys.length == 0 || [keys characterAtIndex:0] == NSNewlineCharacter) return {};
    const std::optional<jl::KeyInput> key = jl::key(event);
    if (key && key->key != jl::Key::Character) return *key;
    return {.key = jl::Key::Character,
            .text = jl::str([keys substringToIndex:1]),
            .modifiers = jl::modifiers(event.modifierFlags),
            .repeat = static_cast<bool>(event.isARepeat)};
}

NSBezierPath *rounded(const jl::Rect &rect, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:jl::cg(rect) xRadius:radius yRadius:radius];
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

+ (instancetype)itemWith:(const SearchResultItem &)item {
    JLSearchResultItem *out = [[self alloc] init];
    out.type = static_cast<JLSearchResultItemType>(item.type);
    out.state = static_cast<JLSearchResultRowState>(item.state);
    out.source = (NSInteger)item.source;
    out.section = jl::ns(item.section);
    out.title = jl::ns(item.title);
    out.subtitle = jl::ns(item.subtitle);
    out.detail = jl::ns(item.detail);
    out.duration = item.duration;
    out.badge = jl::ns(item.badge);
    out.badgeNote = jl::ns(item.badgeNote);
    out.usable = item.usable;
    return out;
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
- (SearchResultsModel &)model;
- (void)selectionChanged;
- (void)selectionShown:(NSInteger)index moved:(BOOL)moved;
- (void)startDragOf:(NSInteger)index;
- (NSImage *)imageOfLine:(NSRect)line;
- (BOOL)isFocusedRows;
@end

namespace {

struct RowsEvents final : SearchResultsEvents {
    __weak JLSearchResultsRows *weakRows = nil;

    void selectionChanged() override { [weakRows selectionChanged]; }
    void selectionShown(int64_t index, bool moved) override { [weakRows selectionShown:(NSInteger)index moved:moved]; }
    void selected(int64_t index) override {
        JLSearchResultsView *owner = weakRows.owner;
        if (owner.onSelect) owner.onSelect((NSInteger)index);
    }
    void verb(SearchRowVerbs::Verb verb, int64_t index) override {
        JLSearchResultsView *owner = weakRows.owner;
        if (owner.onVerb) owner.onVerb(static_cast<JLSearchResultVerb>(verb), (NSInteger)index);
    }
    void markSource(int64_t source) override {
        JLSearchResultsView *owner = weakRows.owner;
        if (owner.onMarkSource) owner.onMarkSource((NSInteger)source);
    }
    void toField() override {
        JLSearchResultsView *owner = weakRows.owner;
        if (owner.onMoveToField) owner.onMoveToField();
    }
    void takeFocus() override {
        JLSearchResultsRows *rows = weakRows;
        [rows.window makeFirstResponder:rows];
    }
    void drag(int64_t index) override { [weakRows startDragOf:(NSInteger)index]; }
};

}  // namespace

@implementation JLSearchResultsRowElement

- (BOOL)isAccessibilityFocused {
    JLSearchResultsRows *rows = self.rows;
    return rows && rows.isFocusedRows && rows.model.selected() == self.index;
}

- (BOOL)isAccessibilitySelected {
    JLSearchResultsRows *rows = self.rows;
    return rows && rows.model.selected() == self.index;
}

- (BOOL)accessibilityPerformPress {
    JLSearchResultsRows *rows = self.rows;
    if (!rows) return NO;
    rows.model.activate(self.index);
    return YES;
}

@end

@implementation JLSearchResultsRows {
    NSArray<JLSearchResultItem *> *_items;
    NSArray<JLSearchResultsRowElement *> *_elements;  // built when the accessibility tree asks; nil after a change
    NSEvent *_dragEvent;                              // the move the model is handling
    RowsEvents _events;
    std::optional<SearchResultsModel> _model;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _items = @[];
        _events.weakRows = self;
        _model.emplace(_events);
        _model->setWidth(NSWidth(self.bounds));
    }
    return self;
}

- (SearchResultsModel &)model {
    return *_model;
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
    std::vector<SearchResultItem> core;
    core.reserve(_items.count);
    for (JLSearchResultItem *item in _items) core.push_back(coreItem(item));
    _model->setItems(std::move(core));
    _elements = nil;
    [self placeToolTips];
    [self setNeedsDisplay:YES];
    NSAccessibilityPostNotification(self, NSAccessibilityLayoutChangedNotification);
}

- (void)selectionChanged {
    [self setNeedsDisplay:YES];
    NSAccessibilityPostNotification(self, NSAccessibilitySelectedChildrenChangedNotification);
}

- (void)selectionShown:(NSInteger)index moved:(BOOL)moved {
    [self scrollRectToVisible:jl::cg(_model->frameOf(index))];
    if (!moved || !self.isFocusedRows) return;
    for (JLSearchResultsRowElement *element in [self rowElements]) {
        if (element.index == index) NSAccessibilityPostNotification(element, NSAccessibilityFocusedUIElementChangedNotification);
    }
}

- (void)setFrameSize:(NSSize)newSize {
    const BOOL widthChanged = newSize.width != self.frame.size.width;
    [super setFrameSize:newSize];
    if (widthChanged) {
        _model->setWidth(NSWidth(self.bounds));
        _elements = nil;
        [self placeToolTips];
    }
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    const bool focused = self.isFocusedRows && self.window.isKeyWindow;
    for (const SearchResultLine &line : _model->plan(jl::rect(dirtyRect), focused, measurer())) {
        if (line.selection) {
            [(focused ? [NSColor selectedContentBackgroundColor] : [NSColor unemphasizedSelectedContentBackgroundColor])
                setFill];
            [rounded(*line.selection, SearchResultsModel::kSelectionRadius) fill];
        }
        if (line.badge) {
            [colourOf(line.badgeLook) setStroke];
            [rounded(*line.badge, SearchResultsModel::kBadgeRadius) stroke];
        }
        for (const SearchResultText &text : line.texts) draw(text);
        if (!line.bars.empty()) [colourOf(line.barsLook) setFill];
        for (const jl::Rect &bar : line.bars) [rounded(bar, SearchResultsModel::kBadgeRadius) fill];
    }
}

#pragma mark - Tooltips

- (void)placeToolTips {
    [self removeAllToolTips];
    for (const SearchResultToolTip &each : _model->toolTips(measurer())) {
        [self addToolTipRect:jl::cg(each.at) owner:self userData:(void *)(intptr_t)each.index];
    }
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    const NSInteger index = (NSInteger)(intptr_t)data;
    return index >= 0 && index < (NSInteger)_items.count ? _items[(NSUInteger)index].badgeNote : @"";
}

#pragma mark - Keys and the mouse

- (void)keyDown:(NSEvent *)event {
    if (!_model->key(pressedKey(event))) [super keyDown:event];
}

- (void)mouseDown:(NSEvent *)event {
    _model->press(jl::pointer(event, self));
}

- (void)mouseDragged:(NSEvent *)event {
    _dragEvent = event;
    _model->drag(jl::pointer(event, self));
    _dragEvent = nil;
}

// The owner's writer, or no drag.
- (void)startDragOf:(NSInteger)index {
    NSDraggingItem *item = [self.owner draggingItemAtIndex:index];
    if (!item) return;
    NSDraggingSession *session = [self beginDraggingSessionWithItems:@[item] event:_dragEvent source:self];
    session.animatesToStartingPositionsOnCancelOrFail = YES;
}

- (void)mouseUp:(NSEvent *)event {
    _model->release();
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
    for (const SearchResultHeard &line : _model->heard()) {
        JLSearchResultsRowElement *element = [[JLSearchResultsRowElement alloc] init];
        element.rows = self;
        element.index = (NSInteger)line.index;
        element.accessibilityParent = self;
        element.accessibilityRole = NSAccessibilityRowRole;
        element.accessibilityLabel = jl::ns(line.label);
        element.accessibilityFrameInParentSpace = jl::cg(line.at);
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
    return @(SearchResultsModel::kListLabel);
}

- (NSArray *)accessibilityChildren {
    return [self rowElements];
}

- (NSArray *)accessibilitySelectedChildren {
    for (JLSearchResultsRowElement *element in [self rowElements]) {
        if (element.index == _model->selected()) return @[element];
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
    return SearchResultsModel::kLineHeight;
}

+ (CGFloat)topPadding {
    return SearchResultsModel::kPadding;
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
    [_rows setFrameSize:NSMakeSize(clip.width, std::max<CGFloat>(clip.height, _rows.model.contentHeight()))];
}

- (NSArray<JLSearchResultItem *> *)items {
    return _rows.items;
}

- (void)setItems:(NSArray<JLSearchResultItem *> *)items {
    _rows.items = items;
    [self placeParts];
}

- (NSInteger)selectedIndex {
    return (NSInteger)_rows.model.selected();
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    _rows.model.select(selectedIndex, false);
}

- (BOOL)selectFirstUsable {
    return _rows.model.selectFirstUsable();
}

- (BOOL)selectFirstUsableOfSource:(NSInteger)source {
    return _rows.model.selectFirstUsableOf(source);
}

- (NSView *)rowsView {
    return _rows;
}

- (BOOL)hasFocus {
    return _rows.isFocusedRows;
}

- (NSRect)frameOfItemAtIndex:(NSInteger)index {
    return jl::cg(_rows.model.frameOf(index));
}

- (NSInteger)itemIndexAtPoint:(NSPoint)point {
    return (NSInteger)_rows.model.itemAt(jl::point(point));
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
    if (!_rows.model.usable(index) || !_dragWriter) return nil;
    id<NSPasteboardWriting> writer = _dragWriter(index);
    if (!writer) return nil;
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:writer];
    const NSRect line = [self frameOfItemAtIndex:index];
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
    return jl::ns(SearchResultsModel::durationText(seconds));
}

+ (NSString *)accessibilityLabelOf:(JLSearchResultItem *)item {
    return jl::ns(SearchResultsModel::labelOf(coreItem(item)));
}

@end
