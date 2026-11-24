//
//  SimPlaylistStatusPill.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStatusPill.h.
//

#import "SimPlaylistStatusPill.h"

#import "IconGlyphs.h"
#import "SimPlaylistStatusPopover.h"
#import "../../../../shared/UIStyles.h"

#include <algorithm>
#include <cmath>

using simplaylist::status::Line;
using simplaylist::status::State;

namespace {

// Inside the capsule: padding at each end, and the gap between the glyph and the text.
const CGFloat kPadding = 8;
const CGFloat kGlyphGap = 4;
// The fill's opacity, the same in classic, glass and shell.
const CGFloat kFillAlpha = 0.94;
// The bar: 2 points high, inset 8 at each side, 3 above the bottom; the pill keeps it at least 48 wide.
const CGFloat kBarHeight = 2;
const CGFloat kBarInset = 8;
const CGFloat kBarBottom = 3;
const CGFloat kMinBarWidth = 48;

NSFont *textFont() {
    return [NSFont monospacedDigitSystemFontOfSize:fb2k_ui::kStatusBarFontSize weight:NSFontWeightRegular];
}

// As List's decoration gutter draws its glyphs: the system font at the text's size.
NSFont *glyphFont() {
    return [NSFont systemFontOfSize:fb2k_ui::kStatusBarFontSize];
}

NSParagraphStyle *truncatingStyle() {
    static NSParagraphStyle *style = [] {
        NSMutableParagraphStyle *s = [[NSMutableParagraphStyle alloc] init];
        s.lineBreakMode = NSLineBreakByTruncatingTail;
        return (NSParagraphStyle *)[s copy];
    }();
    return style;
}

NSString *stringFrom(const std::string &utf8) {
    return [[NSString alloc] initWithBytes:utf8.data() length:utf8.size() encoding:NSUTF8StringEncoding] ?: @"";
}

bool hasBar(const Line &line) {
    return simplaylist::status::barFraction(line.done, line.total).has_value();
}

// The y of a line box for font whose cap height is centred in [top, top + height], in a flipped view.
CGFloat lineTopCentringCaps(NSFont *font, CGFloat top, CGFloat height) {
    return std::round(top + (height + font.capHeight) / 2 - font.ascender);
}

CGFloat lineHeight(NSFont *font) {
    return std::ceil(font.ascender - font.descender) + 1;
}

}  // namespace

NSColor *SimPlaylistStatusGlyphColor(State state) {
    switch (state) {
        case State::Succeeded: return [NSColor systemGreenColor];
        case State::Failed: return [NSColor systemRedColor];
        case State::Queued:
        case State::Running: break;
    }
    return fb2k_ui::secondaryTextColor();
}

NSColor *SimPlaylistStatusBarColor(State state) {
    switch (state) {
        case State::Succeeded: return [NSColor systemGreenColor];
        case State::Failed: return [NSColor systemRedColor];
        case State::Queued:
        case State::Running: break;
    }
    return fb2k_ui::accentColor();
}

void SimPlaylistStatusDrawBar(NSRect track, double fraction, State state) {
    [fb2k_ui::separatorColor() setFill];
    [[NSBezierPath bezierPathWithRect:track] fill];
    const double clamped = std::clamp(fraction, 0.0, 1.0);
    const CGFloat filled = std::round(NSWidth(track) * clamped);
    if (filled <= 0) return;
    [SimPlaylistStatusBarColor(state) setFill];
    [[NSBezierPath bezierPathWithRect:NSMakeRect(NSMinX(track), NSMinY(track), filled, NSHeight(track))] fill];
}

BOOL SimPlaylistStatusCapsuleContains(NSRect rect, NSPoint point) {
    if (!NSPointInRect(point, rect)) return NO;
    const CGFloat radius = std::min(NSWidth(rect), NSHeight(rect)) / 2;
    const CGFloat leftCentre = NSMinX(rect) + radius, rightCentre = NSMaxX(rect) - radius;
    const CGFloat centreX = point.x < leftCentre ? leftCentre : (point.x > rightCentre ? rightCentre : point.x);
    const CGFloat centreY = std::clamp(point.y, NSMinY(rect) + radius, NSMaxY(rect) - radius);
    const CGFloat dx = point.x - centreX, dy = point.y - centreY;
    return dx * dx + dy * dy <= radius * radius;
}

@interface SimPlaylistStatusPill () <SimPlaylistStatusPopoverDelegate>
@end

@implementation SimPlaylistStatusPill {
    __weak NSScrollView *_scrollView;
    __weak NSView *_forwardTarget;
    Line _line;
    NSString *_text;     // _line.text
    NSString *_glyph;    // _line.icon's glyph, nil for none
    BOOL _hasContent;    // what the layer holds is _line and _stale: a redraw has been asked for since they last changed
    BOOL _hasFrame;      // the clip has room for the pill (pillFrame)
    BOOL _goneReported;  // statusPillPanelDidGoAway: sent, and the panel not back yet
    SimPlaylistStatusPopover *_popover;
    NSTimeInterval _closingPressTime;  // the timestamp of the press that closed the popover, 0 for none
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
    return _line;
}

- (void)showLine:(const Line &)line stale:(BOOL)stale {
    const bool changed = !_hasContent || !(line == _line) || stale != _stale;
    if (changed) {
        if (line.text != _line.text || !_text) _text = stringFrom(line.text);
        _glyph = glyphForIconId(static_cast<uint32_t>(line.icon));
        _line = line;
        _stale = stale;
        self.toolTip = _text.length > 0 ? _text : nil;
    }
    _showsLine = YES;
    const BOOL resized = [self placeReportingResize];
    if (changed || resized) [self requestRedraw];
    _hasContent = YES;
    [self updateHidden];
}

- (void)hidePill {
    _showsLine = NO;
    [self closePopover];
    [self updateHidden];
}

// C3: no popover stays open on a hidden pill, whatever hid it. -hidePill has closed it already; the clip losing its room
// for the pill (pillFrame) is the other way, which the host can't see, as the panel still reads as visible. The delegate
// hears that close as any other (statusPillPopoverDidClose:, once), so the host applies the rule and reads again.
- (void)updateHidden {
    const BOOL hide = !(_showsLine && _hasFrame);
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
    CGFloat content = 0;
    if (_glyph) content += std::ceil([_glyph sizeWithAttributes:@{NSFontAttributeName: glyphFont()}].width);
    if (_text.length > 0) {
        if (content > 0) content += kGlyphGap;
        content += std::ceil([_text sizeWithAttributes:@{NSFontAttributeName: textFont()}].width);
    }
    if (hasBar(_line)) content = std::max(content, kMinBarWidth);
    return kPadding + content + kPadding;
}

- (void)placementDidChange:(NSNotification *)notification {
    if ([self placeReportingResize] && _hasContent) [self requestRedraw];
}

// The root's resize moves the pill by its margins after the scroll view's clip, below it, has placed it from its new
// frame, which would move it twice: placed again from the clip, it ends where pillFrame says.
- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
    [super resizeWithOldSuperviewSize:oldSize];
    [self place];
}

- (void)place {
    if ([self placeReportingResize] && _hasContent) [self requestRedraw];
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
    _hasFrame = frame.has_value();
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
    const NSRect bounds = self.bounds;
    const CGFloat radius = std::min(NSWidth(bounds), NSHeight(bounds)) / 2;
    [[fb2k_ui::headerBackgroundColor(fb2k_ui::AccentMode::None) colorWithAlphaComponent:kFillAlpha] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius] fill];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5)
                                                           xRadius:radius - 0.5
                                                           yRadius:radius - 0.5];
    border.lineWidth = 1;
    [fb2k_ui::separatorColor() setStroke];
    [border stroke];

    // With the bar, the text centres in the band above it.
    const bool bar = hasBar(_line);
    const CGFloat barTop = NSHeight(bounds) - kBarBottom - kBarHeight;
    const CGFloat bandHeight = bar ? barTop : NSHeight(bounds);
    CGFloat x = kPadding;
    const CGFloat right = NSWidth(bounds) - kPadding;

    if (_glyph) {
        NSFont *font = glyphFont();
        NSDictionary *attributes = @{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: SimPlaylistStatusGlyphColor(_line.state),
        };
        const CGFloat width = std::ceil([_glyph sizeWithAttributes:attributes].width);
        // Alone, the glyph sits in the middle.
        if (_text.length == 0) x = std::round((NSWidth(bounds) - width) / 2);
        [_glyph drawAtPoint:NSMakePoint(x, lineTopCentringCaps(font, 0, bandHeight)) withAttributes:attributes];
        x += width + kGlyphGap;
    }
    if (_text.length > 0 && right > x) {
        NSFont *font = textFont();
        NSDictionary *attributes = @{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: _stale ? fb2k_ui::secondaryTextColor() : fb2k_ui::textColor(),
            NSParagraphStyleAttributeName: truncatingStyle(),
        };
        [_text drawInRect:NSMakeRect(x, lineTopCentringCaps(font, 0, bandHeight), right - x, lineHeight(font))
           withAttributes:attributes];
    }
    if (bar) {
        SimPlaylistStatusDrawBar(NSMakeRect(kBarInset, barTop, NSWidth(bounds) - 2 * kBarInset, kBarHeight),
                                 *simplaylist::status::barFraction(_line.done, _line.total), _line.state);
    }
}

#pragma mark - The mouse

// Only the capsule takes the mouse: a corner of its frame is the list's.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (hit != self) return hit;
    const NSPoint local = [self convertPoint:point fromView:self.superview];
    return SimPlaylistStatusCapsuleContains(self.bounds, local) ? self : nil;
}

// A transient popover closes at a press outside it, the pill included, and AppKit then hands that press on here: it
// doesn't open the popover again, so a click on the pill closes an open popover.
- (void)mouseDown:(NSEvent *)event {
    const BOOL closedByThisPress = _closingPressTime > 0 && event.timestamp == _closingPressTime;
    _closingPressTime = 0;
    // A Control-click is a right-click, which does nothing here.
    if (closedByThisPress || (event.modifierFlags & NSEventModifierFlagControl) != 0) return;
    [self openPopover];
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
    if (popover.shown || self.hidden || !_showsLine || ![popover canPresentRelativeToView:self]) return;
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
    _closingPressTime = event.type == NSEventTypeLeftMouseDown ? event.timestamp : 0;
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
    if (!self.isHiddenOrHasHiddenAncestor) _goneReported = NO;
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
        _goneReported = NO;
    } else {
        [self panelWentAway];
    }
}

- (void)panelWentAway {
    if (!_goneReported) {
        _goneReported = YES;
        [_delegate statusPillPanelDidGoAway:self];
    }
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
    NSString *state = @(simplaylist::status::stateWord(_line.state));
    return _text.length > 0 ? [NSString stringWithFormat:@"%@, %@", _text, state] : state;
}

- (BOOL)accessibilityPerformPress {
    [self openPopover];
    return self.popoverShown;
}

@end
