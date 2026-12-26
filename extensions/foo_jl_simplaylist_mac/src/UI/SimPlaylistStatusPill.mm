//
//  SimPlaylistStatusPill.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStatusPill.h.
//

#import "SimPlaylistStatusPill.h"

#import "SimPlaylistStatusPopover.h"
#import "../../../../shared/UIStyles.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"

#include <algorithm>
#include <memory>

using jl::cg, jl::ns;
using simplaylist::status::Line;
using simplaylist::status::PillPlan;
using simplaylist::status::TextPiece;
using simplaylist::status::Tint;

namespace {

NSParagraphStyle *truncatingStyle() {
    static NSParagraphStyle *style = [] {
        NSMutableParagraphStyle *s = [[NSMutableParagraphStyle alloc] init];
        s.lineBreakMode = NSLineBreakByTruncatingTail;
        return (NSParagraphStyle *)[s copy];
    }();
    return style;
}

}  // namespace

NSColor *SimPlaylistStatusColor(Tint tint) {
    switch (tint) {
        case Tint::Text: return fb2k_ui::textColor();
        case Tint::SecondaryText: return fb2k_ui::secondaryTextColor();
        case Tint::Accent: return fb2k_ui::accentColor();
        case Tint::Good: return [NSColor systemGreenColor];
        case Tint::Bad: return [NSColor systemRedColor];
    }
    return fb2k_ui::textColor();
}

void SimPlaylistStatusDrawBar(const simplaylist::status::BarPiece &bar) {
    [fb2k_ui::separatorColor() setFill];
    [[NSBezierPath bezierPathWithRect:cg(bar.track)] fill];
    if (bar.done.w <= 0) return;
    [SimPlaylistStatusColor(bar.tint) setFill];
    [[NSBezierPath bezierPathWithRect:cg(bar.done)] fill];
}

void SimPlaylistStatusDrawPill(const PillPlan &plan, NSRect bounds) {
    [[fb2k_ui::headerBackgroundColor(fb2k_ui::AccentMode::None) colorWithAlphaComponent:PillPlan::kFillAlpha] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:plan.radius yRadius:plan.radius] fill];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:cg(plan.border)
                                                           xRadius:plan.borderRadius
                                                           yRadius:plan.borderRadius];
    border.lineWidth = 1;
    [fb2k_ui::separatorColor() setStroke];
    [border stroke];

    if (plan.glyph) {
        [ns(plan.glyph->text) drawAtPoint:cg(plan.glyph->box).origin
                           withAttributes:@{
                               NSFontAttributeName: jl::font(plan.glyph->font),
                               NSForegroundColorAttributeName: SimPlaylistStatusColor(plan.glyph->tint),
                           }];
    }
    if (plan.text) {
        [ns(plan.text->text) drawInRect:cg(plan.text->box)
                         withAttributes:@{
                             NSFontAttributeName: jl::font(plan.text->font),
                             NSForegroundColorAttributeName: SimPlaylistStatusColor(plan.text->tint),
                             NSParagraphStyleAttributeName: truncatingStyle(),
                         }];
    }
    if (plan.bar) SimPlaylistStatusDrawBar(*plan.bar);
}

@interface SimPlaylistStatusPill () <SimPlaylistStatusPopoverDelegate>
@end

@implementation SimPlaylistStatusPill {
    __weak NSScrollView *_scrollView;
    __weak NSView *_forwardTarget;
    simplaylist::status::PillModel _model;
    std::shared_ptr<jl::TextMeasurer> _measurer;
    SimPlaylistStatusPopover *_popover;
}

+ (instancetype)pillAboveScrollView:(NSScrollView *)scrollView forwardingTo:(NSView *)playlistView {
    NSView *root = scrollView.superview;
    if (!root) return nil;
    SimPlaylistStatusPill *pill = [[self alloc] initWithScrollView:scrollView forwardingTo:playlistView];
    [root addSubview:pill positioned:NSWindowAbove relativeTo:scrollView];
    // At the root's bottom right through a host's resize, between the clip's own frame changes.
    pill.autoresizingMask = NSViewMinXMargin | (root.isFlipped ? NSViewMinYMargin : NSViewMaxYMargin);
    NSClipView *clip = scrollView.contentView;
    clip.postsFrameChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:pill
                                             selector:@selector(placementDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:clip];
    [[NSNotificationCenter defaultCenter] addObserver:pill
                                             selector:@selector(placementDidChange:)
                                                 name:NSPreferredScrollerStyleDidChangeNotification
                                               object:nil];
    [pill place];
    return pill;
}

- (instancetype)initWithScrollView:(NSScrollView *)scrollView forwardingTo:(NSView *)playlistView {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _scrollView = scrollView;
        _forwardTarget = playlistView;
        _measurer = jl::makeTextMeasurer();
        // Hidden until a line shows; set before it has a superview, so no ancestor's hide is read into it.
        self.hidden = YES;
        // Above the layer-backed scroll view; drawn again only when asked (D5).
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        // Nothing past its bounds. From macOS 14 a view doesn't clip unless told, and AppKit then backs it with a content
        // layer wider than the view, for what it might draw past its edges. When the line narrows, the pill, anchored at
        // its right, moves its origin right; that layer kept the wider line's drawing past the new right edge, as only the
        // bounds are drawn again (P9S-G: "50" and a full bar right of "Probe 3/10" in the status trial's images).
        self.clipsToBounds = YES;
        NSArray<NSPasteboardType> *types = playlistView.registeredDraggedTypes;
        if (types.count > 0) [self registerForDraggedTypes:types];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// As the column header: y grows downward.
- (BOOL)isFlipped {
    return YES;
}

#pragma mark - The line

- (Line)line {
    return _model.line();
}

- (BOOL)stale {
    return _model.stale();
}

- (BOOL)showsLine {
    return _model.showsLine();
}

- (void)showLine:(const Line &)line stale:(BOOL)stale {
    const bool changed = _model.show(line, stale);
    if (changed) self.toolTip = line.text.empty() ? nil : ns(line.text);
    const BOOL resized = [self placeReportingResize];
    if (changed || resized) [self requestRedraw];
    [self updateHidden];
}

- (void)hidePill {
    _model.hide();
    [self closePopover];
    [self updateHidden];
}

// C3: no popover stays open on a hidden pill, whatever hid it. -hidePill has closed it already; the clip losing its room
// for the pill (pillFrame) is the other way, which the host can't see, as the panel still reads as visible. The delegate
// hears that close as any other (statusPillPopoverDidClose:, once), so the host applies the rule and reads again.
- (void)updateHidden {
    const BOOL hide = _model.hidden();
    if (self.hidden == hide) return;
    self.hidden = hide;
    if (hide) [self closePopover];
}

- (void)requestRedraw {
    [self setNeedsDisplayInRect:self.bounds];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self requestRedraw];
}

#pragma mark - Placement

- (CGFloat)naturalWidth {
    return simplaylist::status::pillWidth(_model.line(), *_measurer);
}

- (void)placementDidChange:(NSNotification *)notification {
    if ([self placeReportingResize] && _model.hasContent()) [self requestRedraw];
}

// The root's resize moves the pill by its margins after the scroll view's clip, below it, has placed it from its new
// frame, which would move it twice: placed again from the clip, it ends where pillFrame says.
- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
    [super resizeWithOldSuperviewSize:oldSize];
    [self place];
}

- (void)place {
    if ([self placeReportingResize] && _model.hasContent()) [self requestRedraw];
}

// Sets the frame pillFrame gives for the clip, in the root, with the overlay scroller's thickness when the scroll view's
// scrollers are overlay (legacy ones lie outside the clip); hides the pill when there's none. YES when its size changed.
- (BOOL)placeReportingResize {
    NSView *root = self.superview;
    NSScrollView *scrollView = _scrollView;
    if (!root || !scrollView) return NO;
    const NSRect bounds = root.bounds;
    // pillFrame works with y growing up, as in the panel's root; a flipped root is mirrored into that and back.
    const auto unflip = [&](NSRect rect) {
        if (root.isFlipped) rect.origin.y = NSMinY(bounds) + NSMaxY(bounds) - NSMaxY(rect);
        return rect;
    };
    const NSRect clip = unflip([root convertRect:scrollView.contentView.frame fromView:scrollView]);
    const CGFloat overlay = scrollView.scrollerStyle == NSScrollerStyleOverlay
                                ? [NSScroller scrollerWidthForControlSize:NSControlSizeRegular
                                                            scrollerStyle:NSScrollerStyleOverlay]
                                : 0;
    const auto frame = simplaylist::status::pillFrame({NSMinX(clip), NSMinY(clip), NSWidth(clip), NSHeight(clip)},
                                                      self.naturalWidth, overlay);
    _model.setRoom(frame.has_value());
    BOOL resized = NO;
    if (frame) {
        const NSRect next = unflip(NSMakeRect(frame->x, frame->y, frame->width, frame->height));
        resized = !NSEqualSizes(next.size, self.frame.size);
        if (!NSEqualRects(next, self.frame)) self.frame = next;
    }
    [self updateHidden];
    return resized;
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
#if SIMPLAYLIST_PROBE
    _probeStatusDraws++;
#endif
    const PillPlan plan = simplaylist::status::pillPlan(jl::size(self.bounds.size), _model.line(), _model.stale(), *_measurer);
    SimPlaylistStatusDrawPill(plan, self.bounds);
}

#pragma mark - The mouse

// Only the capsule takes the mouse: a corner of its frame is the list's.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit != self) return hit;
    const NSPoint local = [self convertPoint:point fromView:self.superview];
    return simplaylist::status::capsuleContains(jl::rect(self.bounds), jl::point(local)) ? self : nil;
}

// A transient popover closes at a press outside it, the pill included, and AppKit then hands that press on here: it
// doesn't open the popover again, so a click on the pill closes an open popover.
- (void)mouseDown:(NSEvent *)event {
    // A Control-click is a right-click, which does nothing here.
    if (_model.opensList(event.timestamp, (event.modifierFlags & NSEventModifierFlagControl) != 0)) [self openPopover];
}

- (void)rightMouseDown:(NSEvent *)event {
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return nil;
}

- (BOOL)acceptsFirstResponder {
    return NO;
}

- (BOOL)mouseDownCanMoveWindow {
    return NO;
}

// The list's own wheel handling, Ctrl-resize included (D11).
- (void)scrollWheel:(NSEvent *)event {
    NSView *target = _forwardTarget;
    if (target) {
        [target scrollWheel:event];
    } else {
        [super scrollWheel:event];
    }
}

#pragma mark - Drags, the list's (D11)

// The list reads draggingLocation in window coordinates, so what it finds under the pill is exact.
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSView *target = _forwardTarget;
    return [target respondsToSelector:_cmd] ? [target draggingEntered:sender] : NSDragOperationNone;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSView *target = _forwardTarget;
    return [target respondsToSelector:_cmd] ? [target draggingUpdated:sender] : NSDragOperationNone;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    NSView *target = _forwardTarget;
    if ([target respondsToSelector:_cmd]) [target draggingExited:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    NSView *target = _forwardTarget;
    return [target respondsToSelector:_cmd] ? [target prepareForDragOperation:sender] : NO;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSView *target = _forwardTarget;
    return [target respondsToSelector:_cmd] ? [target performDragOperation:sender] : NO;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)sender {
    NSView *target = _forwardTarget;
    if ([target respondsToSelector:_cmd]) [target concludeDragOperation:sender];
}

#pragma mark - The popover

- (SimPlaylistStatusPopover *)popover {
    if (!_popover) {
        _popover = [[SimPlaylistStatusPopover alloc] init];
        _popover.delegate = self;
    }
    return _popover;
}

- (void)setPopover:(SimPlaylistStatusPopover *)popover {
    if (popover == _popover) return;
    [_popover close];
    _popover.delegate = nil;
    _popover = popover;
    _popover.delegate = self;
}

- (BOOL)popoverShown {
    return _popover.shown;
}

- (void)openPopover {
    SimPlaylistStatusPopover *popover = self.popover;
    if (popover.shown || self.hidden || !_model.showsLine() || ![popover canPresentRelativeToView:self]) return;
    [_delegate statusPillWillOpenPopover:self];
    // The delegate may have hidden the pill meanwhile: then it hears the close it was promised.
    if (self.hidden || ![popover showRelativeToView:self]) [_delegate statusPillPopoverDidClose:self];
}

- (void)closePopover {
    [_popover close];
}

- (void)setPopoverItems:(const std::vector<simplaylist::status::Item> &)items {
    [self.popover setItems:items];
}

- (void)statusPopoverDidClose:(SimPlaylistStatusPopover *)popover {
    if (popover != _popover) return;
    NSEvent *event = NSApp.currentEvent;
    _model.listClosed(event.type == NSEventTypeLeftMouseDown ? std::optional<double>(event.timestamp) : std::nullopt);
    [_delegate statusPillPopoverDidClose:self];
}

#pragma mark - The panel going away (C3)

// The pill's own hide (no line, or no room) isn't the panel's: only an ancestor's hide of a shown pill is.
- (void)viewDidHide {
    [super viewDidHide];
    if (!self.hidden) [self panelWentAway];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if (!self.isHiddenOrHasHiddenAncestor) _model.panelBack();
}

// AppKit sends a nil window only when there was one: the panel is leaving it. Moving to another window, the popover
// can't follow.
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    if (!newWindow) {
        [self panelWentAway];
    } else if (newWindow != self.window) {
        [self closePopover];
    }
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) {
        _model.panelBack();
    } else {
        [self panelWentAway];
    }
}

- (void)panelWentAway {
    if (_model.panelGone()) [_delegate statusPillPanelDidGoAway:self];
    [self closePopover];
}

#pragma mark - Accessibility

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityButtonRole;
}

// "<text>, <state word>", or the state word alone for a line with no text.
- (NSString *)accessibilityLabel {
    return ns(simplaylist::status::pillSpoken(_model.line()));
}

- (BOOL)accessibilityPerformPress {
    [self openPopover];
    return self.popoverShown;
}

@end
