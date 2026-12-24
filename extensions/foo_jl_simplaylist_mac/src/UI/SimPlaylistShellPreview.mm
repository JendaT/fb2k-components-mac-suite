//
//  SimPlaylistShellPreview.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistShellPreview.h.
//

#import "SimPlaylistShellPreview.h"

#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"

#include <algorithm>
#include <cmath>
#include <string>

namespace sp = simplaylist::shell_preview;
namespace prefs_text = simplaylist::prefs_text;

const NSSize SimPlaylistShellPreviewLargeSize = {600, 375};
const CGFloat SimPlaylistShellPreviewInset = 14;

namespace {

constexpr CGFloat kCaptionGap = 8;         // between the enlarged drawing and its caption
constexpr CGFloat kCaptionFontSize = 11;   // as the card's hints
constexpr CGFloat kNameFontSize = 11;      // a panel's name, medium
constexpr CGFloat kNoteFontSize = 10;      // the line under it
constexpr CGFloat kTabFontSize = 9;        // a page title in the switcher
constexpr CGFloat kMinFontSize = 7;        // a name shrinks to fit its panel, down to this
constexpr CGFloat kPlatePadX = 6, kPlatePadY = 3;

NSString *ns(const char *text) {
    return [NSString stringWithUTF8String:text] ?: @"";
}

NSString *ns(const std::string &text) {
    return ns(text.c_str());
}

NSRect nsRect(const sp::Rect &r) {
    return NSMakeRect(r.x, r.y, r.width, r.height);
}

NSColor *rgb(unsigned value, CGFloat alpha = 1) {
    return [NSColor colorWithSRGBRed:((value >> 16) & 0xFF) / 255.0
                               green:((value >> 8) & 0xFF) / 255.0
                                blue:(value & 0xFF) / 255.0
                               alpha:alpha];
}

NSColor *white(CGFloat alpha) {
    return [NSColor colorWithWhite:1 alpha:alpha];
}

NSColor *black(CGFloat alpha) {
    return [NSColor colorWithWhite:0 alpha:alpha];
}

// The colours under the current drawing appearance: the shell's Glass look approximated (its canvas, panels at a
// translucent fill with a hairline, the bar a little lighter), decoration in the label colour faint, the accent colour
// for what plays.
struct Palette {
    NSColor *canvas, *windowEdge, *panel, *panelEdge, *band, *ink, *strongInk, *selected, *dashed, *plate, *tabTrack,
        *tabSelected, *accent, *accentBand, *pressed;
};

Palette palette() {
    NSAppearanceName best = [NSAppearance.currentDrawingAppearance
        bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    const bool dark = [best isEqualToString:NSAppearanceNameDarkAqua];
    Palette p;
    p.canvas = dark ? rgb(0x18181B) : rgb(0xE2E2E8);
    p.windowEdge = dark ? white(0.18) : black(0.16);
    p.panel = dark ? white(0.075) : white(0.82);
    p.panelEdge = dark ? white(0.1) : black(0.08);
    p.band = dark ? white(0.12) : white(0.6);
    p.ink = dark ? white(0.26) : black(0.17);
    p.strongInk = dark ? white(0.6) : black(0.45);
    p.selected = dark ? white(0.09) : black(0.065);
    p.dashed = dark ? white(0.45) : black(0.38);
    p.plate = dark ? rgb(0x2C2C30, 0.94) : white(0.95);
    p.tabTrack = dark ? white(0.09) : black(0.07);
    p.tabSelected = dark ? white(0.24) : white(1);
    p.accent = NSColor.controlAccentColor;
    p.accentBand = [NSColor.controlAccentColor colorWithAlphaComponent:dark ? 0.24 : 0.16];
    p.pressed = dark ? white(0.08) : black(0.08);
    return p;
}

NSBezierPath *rounded(NSRect rect, CGFloat radius) {
    radius = std::max<CGFloat>(0, std::min({radius, NSWidth(rect) / 2, NSHeight(rect) / 2}));
    return [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
}

void fill(NSRect rect, CGFloat radius, NSColor *color) {
    if (NSWidth(rect) <= 0 || NSHeight(rect) <= 0) return;
    [color setFill];
    [rounded(rect, radius) fill];
}

// A 1 pt outline inside the rect, solid or dashed.
void stroke(NSRect rect, CGFloat radius, NSColor *color, CGFloat dash) {
    if (NSWidth(rect) <= 1 || NSHeight(rect) <= 1) return;
    NSBezierPath *path = rounded(NSInsetRect(rect, 0.5, 0.5), radius - 0.5);
    path.lineWidth = 1;
    if (dash > 0) {
        const CGFloat pattern[] = {dash, dash * 0.7};
        [path setLineDash:pattern count:2 phase:0];
    }
    [color setStroke];
    [path stroke];
}

// A line of decoration: a bar with round ends.
void fillLine(const sp::Rect &r, NSColor *color) {
    fill(nsRect(r), std::min(r.width, r.height) / 2, color);
}

// One line of a name, its font shrunk until it fits `width`.
NSAttributedString *fitted(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color, CGFloat width) {
    NSAttributedString *line = nil;
    for (; size >= kMinFontSize; size -= 0.5) {
        line = [[NSAttributedString alloc]
            initWithString:text
                attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:size weight:weight],
                              NSForegroundColorAttributeName: color }];
        if (line.size.width <= width) break;
    }
    return line;
}

// A name and the line under it (none when note is nil), centred on a plate in area.
void drawName(NSString *name, NSString *note, NSRect area, const Palette &p) {
    const CGFloat width = NSWidth(area) - 2 * kPlatePadX - 2;
    if (width <= 0) return;
    NSAttributedString *first = fitted(name, kNameFontSize, NSFontWeightMedium, NSColor.labelColor, width);
    NSAttributedString *second = note ? fitted(note, kNoteFontSize, NSFontWeightRegular, NSColor.secondaryLabelColor, width)
                                      : nil;
    const NSSize a = first.size, b = second ? second.size : NSZeroSize;
    const CGFloat textWidth = std::ceil(std::max(a.width, b.width)), textHeight = std::ceil(a.height + b.height);
    const NSRect plate = NSMakeRect(std::round(NSMidX(area) - textWidth / 2 - kPlatePadX),
                                    std::round(NSMidY(area) - textHeight / 2 - kPlatePadY), textWidth + 2 * kPlatePadX,
                                    textHeight + 2 * kPlatePadY);
    fill(plate, 6, p.plate);
    [first drawAtPoint:NSMakePoint(NSMidX(plate) - a.width / 2, NSMinY(plate) + kPlatePadY)];
    if (second) [second drawAtPoint:NSMakePoint(NSMidX(plate) - b.width / 2, NSMinY(plate) + kPlatePadY + a.height)];
}

// A page title centred in its segment of the switcher, labelColor for the selected page.
void drawTab(NSString *title, const sp::Rect &segment, bool selected) {
    NSAttributedString *text = fitted(title, kTabFontSize, selected ? NSFontWeightMedium : NSFontWeightRegular,
                                      selected ? NSColor.labelColor : NSColor.secondaryLabelColor, segment.width - 4);
    const NSSize size = text.size;
    [text drawAtPoint:NSMakePoint(segment.midX() - size.width / 2, segment.midY() - size.height / 2)];
}

// The drawing in bounds (a flipped view's), see the header.
void drawPreview(NSRect bounds, const sp::Installed &installed, bool labelled, bool pressed) {
    const sp::Layout l = sp::shellPreviewLayout(NSWidth(bounds), NSHeight(bounds));
    const Palette p = palette();
    const CGFloat dash = std::max<CGFloat>(2.5, 11 * l.scale);
    const CGFloat slotRadius = std::min<CGFloat>(l.radius * 0.75, l.controls.height / 2);

    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *move = [NSAffineTransform transform];
    [move translateXBy:NSMinX(bounds) yBy:NSMinY(bounds)];
    [move concat];

    // The window, its buttons.
    const NSRect window = nsRect(l.window);
    fill(window, l.windowRadius, p.canvas);
    NSColor *lights[3] = {rgb(0xFF5F57), rgb(0xFEBC2E), rgb(0x28C840)};
    for (int i = 0; i < 3; i++) {
        [lights[i] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:nsRect(l.lights[i])] fill];
    }

    // The panels and the bar: filled with a hairline, or dashed and empty.
    auto panel = [&](const sp::Rect &r, bool shown, NSColor *fillColor) {
        if (shown) {
            fill(nsRect(r), l.radius, fillColor);
            stroke(nsRect(r), l.radius, p.panelEdge, 0);
        } else {
            stroke(nsRect(r), l.radius, p.dashed, dash);
        }
    };
    panel(l.sidebar, installed.sidebar, p.panel);
    panel(l.pages, true, p.panel);
    panel(l.inspector, installed.inspector, p.panel);
    panel(l.bar, true, p.band);
    if (!installed.seekbar) stroke(nsRect(l.seekbar), slotRadius, p.dashed, dash);

    // The sidebar's playlists, the first highlighted.
    if (installed.sidebar) {
        fill(nsRect(l.selectedPlaylist), l.radius / 2, p.selected);
        for (const sp::Rect &line : l.sidebarLines) fillLine(line, p.ink);
    }

    // The header: the switcher, its first page selected, and the pane's toggle (an outline with the pane folded to a
    // line at its bottom).
    const NSRect track = NSUnionRect(nsRect(l.tabs[0]), nsRect(l.tabs[1]));
    fill(track, NSHeight(track) / 2, p.tabTrack);
    const CGFloat segmentInset = std::max<CGFloat>(0.5, NSHeight(track) * 0.1);
    fill(NSInsetRect(nsRect(l.tabs[0]), segmentInset, segmentInset), NSHeight(track) / 2, p.tabSelected);
    stroke(nsRect(l.paneToggle), NSHeight(nsRect(l.paneToggle)) * 0.3, p.ink, 0);
    {
        const sp::Rect &t = l.paneToggle;
        const double h = std::max(1.0, t.height * 0.12);
        fillLine({t.x + t.width * 0.25, t.y + t.height * 0.68 - h / 2, t.width * 0.5, h}, p.ink);
    }

    // The playlist's rows, the third playing.
    fill(nsRect(l.playingRow), l.radius / 2, p.accentBand);
    for (size_t i = 0; i < l.rowTitles.size(); i++) {
        fillLine(l.rowTitles[i], (int)i == sp::kPlayingRow ? p.accent : p.ink);
        fillLine(l.rowTimes[i], (int)i == sp::kPlayingRow ? p.accent : p.ink);
    }

    // The biography's lines.
    if (installed.inspector) {
        for (const sp::Rect &line : l.inspectorLines) fillLine(line, p.ink);
    }

    // The transport, and the waveform played to about a third.
    for (int i = 0; i < 3; i++) {
        [p.strongInk setFill];
        [[NSBezierPath bezierPathWithOvalInRect:nsRect(l.transport[i])] fill];
    }
    if (installed.seekbar) {
        for (size_t i = 0; i < l.wave.size(); i++) fillLine(l.wave[i], i < l.played ? p.accent : p.ink);
    }

    if (labelled) {
        drawTab(ns(prefs_text::kShellPreviewPlaylistTab), l.tabs[0], true);
        drawTab(ns(prefs_text::kShellPreviewNowPlayingTab), l.tabs[1], false);
        NSString *missing = ns(prefs_text::kShellPreviewNotInstalled);
        drawName(ns(prefs_text::kShellPreviewSidebar), installed.sidebar ? nil : missing, nsRect(l.sidebar), p);
        drawName(ns(prefs_text::kShellPreviewPlaylist), ns(prefs_text::kShellPreviewNowPlaying), nsRect(l.body), p);
        drawName(ns(prefs_text::kShellPreviewInspector), installed.inspector ? nil : missing, nsRect(l.inspector), p);
        // The bar's slots are a line tall: one line each, the controls' right of the transport.
        const double after = l.transport[2].maxX() + l.gap;
        drawName(ns(prefs_text::kShellPreviewControls), nil,
                 NSMakeRect(after, l.controls.y, l.controls.maxX() - after, l.controls.height), p);
        drawName(ns(sp::panelName(prefs_text::kShellPreviewSeekbar, installed.seekbar)), nil, nsRect(l.seekbar), p);
    }

    if (pressed) fill(window, l.windowRadius, p.pressed);
    stroke(window, l.windowRadius, p.windowEdge, 0);
    [NSGraphicsContext restoreGraphicsState];
}

}  // namespace

@implementation SimPlaylistShellPreviewView {
    sp::Installed _installed;
    BOOL _labelled;
}

- (instancetype)initWithFrame:(NSRect)frame installed:(sp::Installed)installed labelled:(BOOL)labelled {
    self = [super initWithFrame:frame];
    if (self) {
        _installed = installed;
        _labelled = labelled;
    }
    return self;
}

- (sp::Installed)installed {
    return _installed;
}

- (BOOL)labelled {
    return _labelled;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    drawPreview(self.bounds, _installed, _labelled, false);
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityImageRole;
}

- (NSString *)accessibilityLabel {
    return _labelled ? ns(sp::description(_installed)) : ns(prefs_text::kShellPreviewCaption);
}

@end

@implementation SimPlaylistShellPreviewButton {
    sp::Installed _installed;
    NSPopover *_popover;
}

- (instancetype)initWithFrame:(NSRect)frame installed:(sp::Installed)installed {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _installed = installed;
    self.title = @"";
    self.bordered = NO;
    self.imagePosition = NSNoImage;
    self.target = self;
    self.action = @selector(togglePopover:);
    self.toolTip = ns(prefs_text::kShellPreviewTooltip);
    self.accessibilityLabel = self.toolTip;
    return self;
}

- (sp::Installed)installed {
    return _installed;
}

- (BOOL)isFlipped {
    return YES;
}

// Drawn here, not by the cell or into a layer.
- (BOOL)wantsUpdateLayer {
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    drawPreview(self.bounds, _installed, false, self.cell.isHighlighted);
}

- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

- (NSRect)focusRingMaskBounds {
    return self.bounds;
}

- (void)drawFocusRingMask {
    const sp::Layout l = sp::shellPreviewLayout(NSWidth(self.bounds), NSHeight(self.bounds));
    [rounded(self.bounds, l.windowRadius) fill];
}

- (NSPopover *)popover {
    if (_popover) return _popover;
    const NSSize size = SimPlaylistShellPreviewLargeSize;
    const CGFloat inset = SimPlaylistShellPreviewInset;
    NSTextField *caption = [NSTextField wrappingLabelWithString:ns(sp::caption(_installed))];
    caption.font = [NSFont systemFontOfSize:kCaptionFontSize];
    caption.textColor = NSColor.secondaryLabelColor;
    caption.preferredMaxLayoutWidth = size.width;
    const CGFloat captionHeight = std::ceil([caption.cell cellSizeForBounds:NSMakeRect(0, 0, size.width, 10000)].height);

    // Not flipped: the caption at the bottom, the drawing above it.
    NSView *content = [[NSView alloc]
        initWithFrame:NSMakeRect(0, 0, size.width + 2 * inset, inset + captionHeight + kCaptionGap + size.height + inset)];
    caption.frame = NSMakeRect(inset, inset, size.width, captionHeight);
    SimPlaylistShellPreviewView *drawing = [[SimPlaylistShellPreviewView alloc]
        initWithFrame:NSMakeRect(inset, inset + captionHeight + kCaptionGap, size.width, size.height)
            installed:_installed
             labelled:YES];
    [content addSubview:drawing];
    [content addSubview:caption];

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = content;
    _popover = [[NSPopover alloc] init];
    _popover.contentViewController = controller;
    _popover.behavior = NSPopoverBehaviorTransient;
    return _popover;
}

- (void)togglePopover:(id)sender {
    NSPopover *popover = self.popover;
    if (popover.shown) {
        [popover performClose:nil];
        return;
    }
    if (self.window == nil) return;
    [popover showRelativeToRect:self.bounds ofView:self preferredEdge:NSRectEdgeMaxY];
}

- (void)closePopover {
    if (_popover.shown) [_popover close];
}

@end
