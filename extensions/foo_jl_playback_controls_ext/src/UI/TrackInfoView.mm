//
//  TrackInfoView.mm
//  foo_jl_playback_controls_ext
//
//  Two-row track info display implementation
//

#import "TrackInfoView.h"
#include "Bridge.h"
#include "playback_controls/ControlsState.h"
#include "playback_controls/TrackInfo.h"

namespace track_info = jl::playback_controls::track_info;

@interface TrackInfoView ()

@property (nonatomic, strong) NSTextField *topRowLabel;
@property (nonatomic, strong) NSTextField *bottomRowLabel;
@property (nonatomic, strong) NSTrackingArea *trackingArea;
@property (nonatomic, assign) BOOL isHovering;
@property (nonatomic, assign) BOOL isPressed;

@end

@implementation TrackInfoView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initSingleRow {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _singleRow = YES;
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
    _topRowText = @(jl::playback_controls::kNotPlaying);
    _bottomRowText = @"";
    _topRowFont = jl::font(track_info::topFont(_singleRow));
    _bottomRowFont = jl::font(track_info::bottomFont());
    _topRowColor = [NSColor labelColor];
    _bottomRowColor = [NSColor secondaryLabelColor];
    _isHovering = NO;
    _enabled = YES;

    [self setupViews];
    [self setupTrackingArea];
}

- (void)setupViews {
    if (_singleRow) {
        [self setupSingleRowViews];
        return;
    }

    // Top row label (artist - title)
    self.topRowLabel = [NSTextField labelWithString:self.topRowText];
    self.topRowLabel.font = self.topRowFont;
    self.topRowLabel.textColor = self.topRowColor;
    self.topRowLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.topRowLabel.translatesAutoresizingMaskIntoConstraints = NO;

    // Bottom row label (time info)
    self.bottomRowLabel = [NSTextField labelWithString:self.bottomRowText];
    self.bottomRowLabel.font = self.bottomRowFont;
    self.bottomRowLabel.textColor = self.bottomRowColor;
    self.bottomRowLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.bottomRowLabel.translatesAutoresizingMaskIntoConstraints = NO;

    // Stack them vertically
    NSStackView *stack = [[NSStackView alloc] init];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 0;
    stack.alignment = NSLayoutAttributeLeading;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    [stack addArrangedSubview:self.topRowLabel];
    [stack addArrangedSubview:self.bottomRowLabel];

    [self addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:track_info::kInset],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-track_info::kInset],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
    ]];
}

// The single row: one label, inset 2 on the leading side, flush on the
// trailing side, centred vertically. The host pins the height (16 pt in the
// stacked layout); the width is whatever the host gives, with no minimum.
- (void)setupSingleRowViews {
    self.topRowLabel = [NSTextField labelWithString:self.topRowText];
    self.topRowLabel.font = self.topRowFont;
    self.topRowLabel.textColor = self.topRowColor;
    self.topRowLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.topRowLabel.usesSingleLineMode = YES;
    self.topRowLabel.allowsDefaultTighteningForTruncation = YES;
    self.topRowLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.topRowLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                               forOrientation:NSLayoutConstraintOrientationHorizontal];

    [self addSubview:self.topRowLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.topRowLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:track_info::kSingleInset],
        [self.topRowLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.topRowLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
    ]];
}

- (void)setupTrackingArea {
    self.trackingArea = [[NSTrackingArea alloc]
                         initWithRect:self.bounds
                         options:(NSTrackingMouseEnteredAndExited |
                                 NSTrackingActiveInActiveApp |
                                 NSTrackingInVisibleRect)
                         owner:self
                         userInfo:nil];
    [self addTrackingArea:self.trackingArea];
}

#pragma mark - Property Setters

- (void)setTopRowText:(NSString *)topRowText {
    _topRowText = [topRowText copy];
    self.topRowLabel.stringValue = topRowText ?: @"";
}

- (void)setBottomRowText:(NSString *)bottomRowText {
    _bottomRowText = [bottomRowText copy];
    self.bottomRowLabel.stringValue = bottomRowText ?: @"";
}

- (void)setTopRowFont:(NSFont *)topRowFont {
    _topRowFont = topRowFont;
    self.topRowLabel.font = topRowFont;
}

- (void)setBottomRowFont:(NSFont *)bottomRowFont {
    _bottomRowFont = bottomRowFont;
    self.bottomRowLabel.font = bottomRowFont;
}

- (void)setTopRowColor:(NSColor *)topRowColor {
    _topRowColor = topRowColor;
    [self showColour];
}

- (void)setBottomRowColor:(NSColor *)bottomRowColor {
    _bottomRowColor = bottomRowColor;
    self.bottomRowLabel.textColor = bottomRowColor;
}

- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) return;
    _enabled = enabled;
    [self showColour];
    [self.window invalidateCursorRectsForView:self];
}

- (BOOL)isHighlighted {
    return self.isHovering && self.enabled;
}

- (void)showColour {
    self.topRowLabel.textColor = self.isHighlighted ? [NSColor controlAccentColor] : self.topRowColor;
    [self setNeedsDisplay:YES];
}

#pragma mark - Mouse Events

- (void)mouseEntered:(NSEvent *)event {
    self.isHovering = YES;
    [self showColour];
}

- (void)mouseExited:(NSEvent *)event {
    self.isHovering = NO;
    [self showColour];
}

- (void)resetCursorRects {
    if (self.enabled) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}

- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) {
        [super mouseDown:event];
        return;
    }
    // Visual feedback
    self.isPressed = YES;
    self.alphaValue = track_info::kPressedAlpha;
}

- (void)mouseUp:(NSEvent *)event {
    if (!self.isPressed) {
        [super mouseUp:event];
        return;
    }
    self.isPressed = NO;
    self.alphaValue = 1.0;

    // Check if mouse is still inside
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(location, self.bounds)) [self click];
}

- (BOOL)click {
    if (!self.enabled) return NO;
    [self.delegate trackInfoViewDidClick:self];
    return YES;
}

#pragma mark - Keyboard and accessibility, as a button has them

- (BOOL)acceptsFirstResponder {
    return self.enabled && NSApp.fullKeyboardAccessEnabled;
}

- (void)keyDown:(NSEvent *)event {
    const auto key = jl::key(event);
    if (!key || key->key != jl::Key::Space || key->modifiers != 0) {
        [super keyDown:event];
    } else if (!key->repeat) {
        [self click];
    }
}

- (NSRect)focusRingMaskBounds {
    return self.bounds;
}

- (void)drawFocusRingMask {
    [[self outline] fill];
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityButtonRole;
}

- (NSArray *)accessibilityChildren {
    return nil;
}

- (id)accessibilityValue {
    if (_singleRow || self.bottomRowText.length == 0) return self.topRowText;
    return [NSString stringWithFormat:@"%@, %@", self.topRowText, self.bottomRowText];
}

- (BOOL)isAccessibilityEnabled {
    return self.enabled;
}

- (BOOL)accessibilityPerformPress {
    return [self click];
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    // Draw subtle background on hover
    if (self.isHighlighted) {
        if (_singleRow) {
            [[[NSColor labelColor] colorWithAlphaComponent:track_info::hoverAlpha(true)] setFill];
        } else {
            [[NSColor colorWithWhite:track_info::kHoverGrey alpha:track_info::hoverAlpha(false)] setFill];
        }
        [[self outline] fill];
    }
}

- (NSBezierPath *)outline {
    return [NSBezierPath bezierPathWithRoundedRect:self.bounds
                                           xRadius:track_info::kHoverRadius
                                           yRadius:track_info::kHoverRadius];
}

- (BOOL)isFlipped {
    return YES;
}

@end
