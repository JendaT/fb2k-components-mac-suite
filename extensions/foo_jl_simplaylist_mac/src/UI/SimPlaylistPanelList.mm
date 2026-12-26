//
//  SimPlaylistPanelList.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistPanelList.h"
#import "../Core/ArtPlatform.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/SimPlaylistNotifications.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "AlbumArtPlaceholder.h"
#import "SimPlaylistDragItem.h"
#import "SimPlaylistDropPayload.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistListEvents.h"
#import "SimPlaylistPasteboardReader.h"
#import "SimPlaylistPlanPainter.h"
#import "SimPlaylistRoleBand.h"
#import "SimPlaylistStatusPill.h"
#include "../Core/CoreNames.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/jl_pasteboard.h"
#include "simplaylist/HeaderBarModel.h"
#include "simplaylist/RoleBandText.h"
#include "simplaylist/StatusViews.h"

using namespace jl::simplaylist;

namespace {

// What the plan names, asked of the controller.
struct InputTexts final : simplaylist::PlanTexts {
    InputTexts(PanelInput &i, SimPlaylistPanelList *v) : input(i), view(v) {}
    NSString *shown(int64_t index, int place) override { return jl::ns(input.rowText(index, place)); }
    NSString *glyph(int64_t index) override {
        const std::string_view glyph = input.rowGlyph(index);
        return glyph.empty() ? nil : jl::ns(glyph);
    }
    NSImage *cover(int64_t start) override {
        if (NSImage *image = simplaylist::art::imageOf(input.cover(start))) return image;
        return input.coverComes(start) ? AlbumArtPlaceholder.placeholderImage : nil;
    }
    void painted([[maybe_unused]] int64_t group, [[maybe_unused]] NSRect box, [[maybe_unused]] NSImage *cover) override {
        if (std::exchange(noted, group) != group) SPL_NOTE_ART(cover);
        SPL_NOTE_ART_RECT(view, (NSInteger)group, box, cover);
    }
    std::vector<HeadingRun> heading(int64_t group, int64_t subgroup, bool caption) override {
        if (subgroup < 0) SPL_NOTE_GROUP_BADGE(group);
        return input.heading(group, subgroup, caption);
    }
    PanelInput &input;
    [[maybe_unused]] SimPlaylistPanelList *const view;
    int64_t noted = -1;
};

struct PasteboardDrop final : simplaylist::PasteboardReader<PanelDrop> {
    PasteboardDrop(NSPasteboard *board, bool own) : PasteboardReader(board, nil), m_own(own) {}
    bool ours() const override { return m_own; }
    bool hasEntities() const override { return offers(jl_pb::kEntities); }
    bool hasTracks() const override {
        return offers(SimPlaylistPasteboardType) || offers(Fb2kLocationsPasteboardType) || offers(Fb2kLocationPasteboardType);
    }
    bool hasFiles() const override {
        return offers(NSPasteboardTypeFileURL) || offers(NSPasteboardTypeURL) ||
               (offers(NSPasteboardTypeString) && isSupportedUrlText(jl::str([_pb stringForType:NSPasteboardTypeString])));
    }
    const bool m_own;
};

NSDragOperation operationOf(DropEffect effect) {
    switch (effect) {
        case DropEffect::Move: return NSDragOperationMove;
        case DropEffect::Copy: return NSDragOperationCopy;
        case DropEffect::Link: return NSDragOperationLink;
        case DropEffect::None: break;
    }
    return NSDragOperationNone;
}

DropEffect effectOf(NSDragOperation operation) {
    if (operation & NSDragOperationMove) return DropEffect::Move;
    if (operation & NSDragOperationCopy) return DropEffect::Copy;
    if (operation & NSDragOperationLink) return DropEffect::Link;
    return DropEffect::None;
}

// The event's own number, which tells one press from another; -1 when no press is being handled.
NSInteger currentPress() {
    NSEvent *event = NSApp.currentEvent;
    switch (event.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown: return event.eventNumber;
        default: return -1;
    }
}

bool isPrimary(NSEvent *event) { return (event.modifierFlags & NSEventModifierFlagControl) == 0; }

PanelPointer pointerOf(NSEvent *event, NSView *view, jl::Point at) {
    PanelPointer p;
    static_cast<jl::PointerInput &>(p) = jl::pointer(event, view);
    p.at = at;
    p.time = event.timestamp;
    return p;
}

}  // namespace

#pragma mark - The list

@interface SimPlaylistPanelList () <NSDraggingSource, NSViewToolTipOwner>
@end

@implementation SimPlaylistPanelList {
    BOOL _drawn;
    NSInteger _focusingPress;   // the press that gave it the focus, -1 for none
    NSTrackingArea *_area;
    SimPlaylistDragReads *_promises;   // of the drag, if it promised files
    std::shared_ptr<PanelInput> _dragInput;   // whom the drag's end is told, also once the panel has gone
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _focusingPress = -1;
    _fillsBackground = YES;
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    self.layer.drawsAsynchronously = YES;
    // A container may be made as narrow as the user likes.
    for (const auto way : {NSLayoutConstraintOrientationHorizontal, NSLayoutConstraintOrientationVertical}) {
        [self setContentHuggingPriority:1 forOrientation:way];
        [self setContentCompressionResistancePriority:1 forOrientation:way];
    }
    [self registerForDraggedTypes:@[
        SimPlaylistPasteboardType, jl_pb::kEntities, TidalBrowserPasteboardType, Fb2kLocationPasteboardType,
        Fb2kLocationsPasteboardType, NSPasteboardTypeFileURL, NSPasteboardTypeURL, NSPasteboardTypeString
    ]];
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSPoint)corner {
    return self.enclosingScrollView ? self.enclosingScrollView.contentView.bounds.origin : NSZeroPoint;
}

- (NSPoint)documentPoint:(jl::Point)visible {
    const NSPoint corner = self.corner;
    return NSMakePoint(visible.x + corner.x, visible.y + corner.y);
}

- (jl::Point)visiblePoint:(NSPoint)inWindow {
    const NSPoint point = [self convertPoint:inWindow fromView:nil], corner = self.corner;
    return {point.x - corner.x, point.y - corner.y};
}

#pragma mark Drawing

- (void)drawRect:(NSRect)dirtyRect {
    SPL_CONSOLE_ASIDE();
    SPL_DRAWS(self);
    SPL_BEGIN(draw);
    [super drawRect:dirtyRect];
    if (_fillsBackground) {
        [fb2k_ui::backgroundColor() setFill];
        NSRectFill(dirtyRect);
    }
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return;
    // Its rows come from the dirty rect: on a scroll AppKit asks for the strip that came into view alone.
    const RowPaintPlan plan = input->listPlan(jl::rect(self.visibleRect), jl::rect(dirtyRect));
    InputTexts texts(*input, self);
    NSWindow *window = self.window;
    simplaylist::PlanPainter(window, window ? window.backingScaleFactor : 1, plan, texts).paint(self.visibleRect, dirtyRect);
    SPL_END(draw);
    SPL_ON_DRAW(self, dirtyRect);
    if (_drawn) return;
    _drawn = YES;
    __weak SimPlaylistPanelList *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistPanelList *list = weakSelf;
        if (const std::shared_ptr<PanelInput> to = list ? list->_input : nullptr) to->firstDrawn();
    });
}

#pragma mark Where it is

- (void)sceneChanged {
    if (const std::shared_ptr<PanelInput> input = _input) input->sceneChanged();
}

- (void)viewDidHide {
    [super viewDidHide];
    [self sceneChanged];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self sceneChanged];
    [self revealed];
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in [self windowNotifications]) {
        if (self.window) [center removeObserver:self name:name object:self.window];
        if (newWindow) [center addObserver:self selector:@selector(sceneChanged) name:name object:newWindow];
    }
}

- (NSArray<NSNotificationName> *)windowNotifications {
    return @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification, NSWindowDidMiniaturizeNotification,
             NSWindowDidDeminiaturizeNotification];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self sceneChanged];
    [self revealed];
}

// The welcome sheet may be waiting for a panel that can be seen.
- (void)revealed {
    if (!self.window || self.isHiddenOrHasHiddenAncestor) return;
    [NSNotificationCenter.defaultCenter postNotificationName:SimPlaylistViewRevealedNotification object:self];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    if (const std::shared_ptr<PanelInput> input = _input) input->themeChanged();
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    [self removeAllToolTips];
    [self addToolTipRect:self.bounds owner:self userData:NULL];
    if (_area) return;
    // In the active app, also in a window that isn't the key one: a link says where it leads there too.
    _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                         options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate |
                                                 NSTrackingInVisibleRect | NSTrackingActiveInActiveApp
                                           owner:self
                                        userInfo:nil];
    [self addTrackingArea:_area];
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return nil;
    const NSPoint corner = self.corner;
    const std::string text = input->listToolTip({point.x - corner.x, point.y - corner.y}).text;
    return text.empty() ? nil : jl::ns(text);
}

- (NSString *)accessibilityHelp {
    const std::string caption = _input ? _input->spoken(PanelPart::List) : std::string();
    return caption.empty() ? [super accessibilityHelp] : jl::ns(caption);
}

#pragma mark The focus

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    _focusingPress = currentPress();
    if (const std::shared_ptr<PanelInput> input = _input) input->focusChanged(true);
    return YES;
}

- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    if (const std::shared_ptr<PanelInput> input = _input) input->focusChanged(false);
    return YES;
}

#pragma mark The mouse

- (void)mouseDown:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return;
    const jl::Point at = [self visiblePoint:event.locationInWindow];
    if (!isPrimary(event)) return input->menuWanted(PanelPart::List, at);
    PanelPointer pointer = pointerOf(event, self, at);
    pointer.focuses = _focusingPress >= 0 && event.eventNumber == _focusingPress;
    input->pressed(PanelPart::List, pointer);
}

- (void)mouseDragged:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) {
        input->dragged(PanelPart::List, pointerOf(event, self, [self visiblePoint:event.locationInWindow]));
    }
}

- (void)mouseUp:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) {
        input->released(PanelPart::List, pointerOf(event, self, [self visiblePoint:event.locationInWindow]));
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) input->menuWanted(PanelPart::List, [self visiblePoint:event.locationInWindow]);
}

- (void)mouseMoved:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) input->hovered(PanelPart::List, [self visiblePoint:event.locationInWindow]);
}

- (void)mouseExited:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) input->hovered(PanelPart::List, std::nullopt);
}

- (void)cursorUpdate:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input || !input->cursorWanted(PanelPart::List, [self visiblePoint:event.locationInWindow])) [super cursorUpdate:event];
}

- (void)scrollWheel:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (input && input->wheel(simplaylist::wheelInput(event), simplaylist::wheelPhaseOf(event.phase))) return;
#if SIMPLAYLIST_PROBE
    _probeWheels++;
#endif
    [super scrollWheel:event];
}

#pragma mark Keys

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    // Key equivalents walk the whole view tree, focused or not.
    const std::shared_ptr<PanelInput> input = _input;
    const std::optional<jl::KeyInput> key = input && self.window.firstResponder == self ? simplaylist::shortcutKey(event) : std::nullopt;
    if (!key) return [super performKeyEquivalent:event];
    const NSEventModifierFlags others = NSEventModifierFlagDeviceIndependentFlagsMask &
        ~(NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
    const bool deletes = key->key == jl::Key::Backspace || key->key == jl::Key::Delete;   // the forward one has the function flag
    if (((event.modifierFlags & others) == 0 || deletes) && input->shortcut(*key)) return YES;
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    const std::optional<jl::KeyInput> key = simplaylist::listKey(event);
    if (!input || !key || !input->key(*key)) [super keyDown:event];
}

#pragma mark Its own drag

- (BOOL)beginDragOf:(SimPlaylistDragSource *)source count:(NSUInteger)count {
    NSEvent *event = NSApp.currentEvent;
    id<NSPasteboardWriting> first = [SimPlaylistDragItem firstItemForWriters:source.fileWriters
                                                                internalData:source.internalData
                                                               entitiesPlist:source.entitiesPlist
                                                                       reads:source.reads];
    if (!first || !event) return NO;
    NSImage *image = [NSImage imageWithSize:NSMakeSize(200, 30) flipped:YES drawingHandler:^BOOL(NSRect bounds) {
        [[NSColor colorWithWhite:0.3 alpha:0.7] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:5 yRadius:5] fill];
        NSString *text = [NSString stringWithFormat:@"%lu items", (unsigned long)count];
        NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: NSColor.whiteColor};
        const NSSize size = [text sizeWithAttributes:attrs];
        [text drawAtPoint:NSMakePoint((NSWidth(bounds) - size.width) / 2, (NSHeight(bounds) - size.height) / 2) withAttributes:attrs];
        return YES;
    }];
    // One item, whatever the count: AppKit stacks several, each a little lower, away from the pointer.
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:first];
    const NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    item.draggingFrame = NSMakeRect(at.x - 100, at.y - 15, 200, 30);
    item.imageComponentsProvider = ^{
        NSDraggingImageComponent *component = [[NSDraggingImageComponent alloc] initWithKey:NSDraggingImageComponentIconKey];
        component.contents = image;
        component.frame = NSMakeRect(0, 0, 200, 30);
        return @[component];
    };
    _promises = source.promised ? source.reads : nil;
    _dragging = YES;
    _dragInput = _input;
    NSDraggingSession *session = [self beginDraggingSessionWithItems:@[item] event:event source:self];
    // Finder takes the files from here when there are several.
    if (source.fileWriters.count > 1) [session.draggingPasteboard writeObjects:source.fileWriters];
    return YES;
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    // Not Delete or Link, which would let any destination have them of the user's own files.
    const bool moves = context == NSDraggingContextWithinApplication || _dragMovesFiles;
    return moves ? NSDragOperationMove | NSDragOperationCopy : NSDragOperationCopy;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation {
    _dragging = NO;
    if (SimPlaylistDragReads *reads = _promises) {
        _promises = nil;
        simplaylist::retractDragPromises(session, point, operation, reads);
    }
    if (const std::shared_ptr<PanelInput> input = std::exchange(_dragInput, nullptr)) input->dragEnded(effectOf(operation));
}

#pragma mark Drops

- (PasteboardDrop)dropOf:(id<NSDraggingInfo>)info {
    id source = info.draggingSource;
    return PasteboardDrop(info.draggingPasteboard, [source isKindOfClass:[SimPlaylistPanelList class]] && [source dragging]);
}

- (BOOL)copies {
    return _optionHeld ? _optionHeld.boolValue : (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    return [self draggingUpdated:info];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return NSDragOperationNone;
    PasteboardDrop drop = [self dropOf:info];
    return operationOf(input->dragOver(drop, [self visiblePoint:info.draggingLocation], [self copies]));
}

- (void)draggingExited:(id<NSDraggingInfo>)info {
    if (const std::shared_ptr<PanelInput> input = _input) input->dragLeft();
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)info {
    return YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return NO;
    PasteboardDrop drop = [self dropOf:info];
    return input->dropped(drop, [self visiblePoint:info.draggingLocation], [self copies]);
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)info {
    if (const std::shared_ptr<PanelInput> input = _input) input->dragLeft();
}

@end

#pragma mark - The header, the band and the pill

@implementation SimPlaylistPanelPart {
    PanelPart _part;
    BandBack _back;
    __weak SimPlaylistPanelList *_list;
    NSTrackingArea *_area;
}

- (instancetype)initWithPart:(PanelPart)part list:(SimPlaylistPanelList *)list {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _part = part;
    _list = list;
    if (part == PanelPart::Band) {
        _button = [NSButton buttonWithTitle:@"" target:self action:@selector(buttonClicked:)];
        _button.bezelStyle = NSBezelStyleInline;
        _button.controlSize = NSControlSizeSmall;
        _button.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
        _button.hidden = YES;
        [self addSubview:_button];
        _backButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:nil]
                                         target:self
                                         action:@selector(backClicked:)];
        _backButton.bordered = NO;
        _backButton.refusesFirstResponder = YES;
        _backButton.accessibilityLabel = jl::ns(kBandBackTitle);
        _backButton.toolTip = [NSString stringWithFormat:@"%@ (\u2318[)", _backButton.accessibilityLabel];
        _backButton.accessibilityHelp = _backButton.toolTip;
        _backButton.hidden = YES;
        [self addSubview:_backButton];
    }
    if (part == PanelPart::StatusPill) {
        self.hidden = YES;
        // Above the scroll view, which has a layer; and nothing past its bounds, where a longer line's drawing would stay.
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        self.clipsToBounds = YES;
        [self registerForDraggedTypes:list.registeredDraggedTypes];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)renew {
    if (_part == PanelPart::Band && _input) {
        const BandButton next = _input->bandButton();
        _button.title = jl::ns(next.title);
        _button.toolTip = next.toolTip.empty() ? nil : jl::ns(next.toolTip);
        _button.hidden = next.title.empty();
        _back = _input->bandBack();
        _backButton.enabled = _back.enabled;
        [self placeButtons];
    }
    if (_part == PanelPart::StatusPill && _input) {
        const std::string line = _input->spoken(_part);
        self.accessibilityLabel = jl::ns(line);
    }
    [self setNeedsDisplayInRect:self.bounds];
}

- (std::optional<jl::Rect>)buttonBox {
    return _button.hidden ? std::nullopt : std::optional(jl::rect(_button.frame));
}

- (void)placeButtons {
    if (_part != PanelPart::Band) return;
    const jl::Size size = jl::size(self.bounds.size);
    if (!_button.hidden) {
        [_button sizeToFit];
        _button.frame = jl::cg(roleBandButton(size, jl::size(_button.frame.size)));
    }
    const std::optional<jl::Rect> back = roleBandBack(size, [self buttonBox]);
    if (back) _backButton.frame = jl::cg(*back);
    _backButton.hidden = !_back.shown || !back;
}

- (void)setFrameSize:(NSSize)size {
    const BOOL changed = !NSEqualSizes(size, self.frame.size);
    [super setFrameSize:size];
    [self placeButtons];
    if (changed) [self setNeedsDisplay:YES];
}

- (void)buttonClicked:(id)sender {
    if (const std::shared_ptr<PanelInput> input = _input) input->bandPressed();
}

- (void)backClicked:(id)sender {
    if (const std::shared_ptr<PanelInput> input = _input) input->bandBackPressed();
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return;
#if SIMPLAYLIST_PROBE
    _probeDraws++;
#endif
    const NSRect bounds = self.bounds;
    const jl::Size size = jl::size(bounds.size);
    const PanelLook look = input->look();
    if (_part == PanelPart::Header) {
        SimPlaylistDrawHeader(input->headerPlan(size, jl::rect(dirtyRect)), bounds, look.headerSize, look.accent, !look.background.fill,
                              look.background.glassFinish);
    } else if (_part == PanelPart::Band) {
        SimPlaylistDrawBand(input->bandPlan(size, [self buttonBox]), bounds, look.accent, !look.background.fill);
    } else {
        SimPlaylistStatusDrawPill(input->pillPlan(size), bounds);
    }
}

#pragma mark The mouse

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_area || _part != PanelPart::Header) return;
    _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                         options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate |
                                                 NSTrackingInVisibleRect | NSTrackingActiveInKeyWindow
                                           owner:self
                                        userInfo:nil];
    [self addTrackingArea:_area];
}

// Only the capsule takes the mouse: a corner of its frame is the list's.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit != self || _part != PanelPart::StatusPill) return hit;
    return status::capsuleContains(jl::rect(self.bounds), jl::point([self convertPoint:point fromView:self.superview])) ? self : nil;
}

- (jl::Point)at:(NSEvent *)event {
    return jl::point([self convertPoint:event.locationInWindow fromView:nil]);
}

// A click on the band is the layout's, but for its button and its menu.
- (void)mouseDown:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input) return [super mouseDown:event];
    if (!isPrimary(event)) {
        if (_part != PanelPart::StatusPill) input->menuWanted(_part, [self at:event]);
    } else if (_part == PanelPart::Band) {
        [super mouseDown:event];
    } else {
        input->pressed(_part, pointerOf(event, self, [self at:event]));
    }
}

- (void)mouseDragged:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input || _part == PanelPart::Band) return [super mouseDragged:event];
    input->dragged(_part, pointerOf(event, self, [self at:event]));
}

- (void)mouseUp:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input || _part == PanelPart::Band) return [super mouseUp:event];
    input->released(_part, pointerOf(event, self, [self at:event]));
}

- (void)rightMouseDown:(NSEvent *)event {
    if (_part == PanelPart::StatusPill) return;   // it has no menu, nor is it the layout's there
    if (const std::shared_ptr<PanelInput> input = _input) input->menuWanted(_part, [self at:event]);
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return nil;
}

- (void)mouseMoved:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) input->hovered(_part, [self at:event]);
}

- (void)mouseExited:(NSEvent *)event {
    if (const std::shared_ptr<PanelInput> input = _input) input->hovered(_part, std::nullopt);
}

- (void)cursorUpdate:(NSEvent *)event {
    const std::shared_ptr<PanelInput> input = _input;
    if (!input || !input->cursorWanted(_part, [self at:event])) [super cursorUpdate:event];
}

- (BOOL)mouseDownCanMoveWindow {
    return _part == PanelPart::StatusPill ? NO : [super mouseDownCanMoveWindow];
}

// Over the pill the wheel and the drags are the list's.
- (void)scrollWheel:(NSEvent *)event {
    if (_part == PanelPart::StatusPill && _list) return [_list scrollWheel:event];
    [super scrollWheel:event];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    return [_list draggingEntered:info];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info {
    return [_list draggingUpdated:info];
}

- (void)draggingExited:(id<NSDraggingInfo>)info {
    [_list draggingExited:info];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)info {
    return [_list prepareForDragOperation:info];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    return [_list performDragOperation:info];
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)info {
    [_list concludeDragOperation:info];
}

#pragma mark Accessibility

- (BOOL)isAccessibilityElement {
    return _part == PanelPart::StatusPill ? YES : [super isAccessibilityElement];
}

- (NSAccessibilityRole)accessibilityRole {
    return _part == PanelPart::StatusPill ? NSAccessibilityButtonRole : [super accessibilityRole];
}

- (BOOL)accessibilityPerformPress {
    const std::shared_ptr<PanelInput> input = _input;
    return _part == PanelPart::StatusPill && input ? input->pillPressed() : NO;
}

@end
