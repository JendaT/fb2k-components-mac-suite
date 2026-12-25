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

    // Minimum width
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:track_info::kMinWidth]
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
    if (_singleRow) {
        // The whole text, however much of it the row shows
        self.topRowLabel.toolTip = topRowText.length > 0 ? topRowText : nil;
    }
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
    if (!self.isHovering) {
        self.topRowLabel.textColor = topRowColor;
    }
}

- (void)setBottomRowColor:(NSColor *)bottomRowColor {
    _bottomRowColor = bottomRowColor;
    self.bottomRowLabel.textColor = bottomRowColor;
}

#pragma mark - Mouse Events

- (void)mouseEntered:(NSEvent *)event {
    self.isHovering = YES;
    self.topRowLabel.textColor = [NSColor controlAccentColor];

    // Change cursor to pointing hand
    [[NSCursor pointingHandCursor] push];

    if (_singleRow) {
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event {
    self.isHovering = NO;
    self.topRowLabel.textColor = self.topRowColor;

    [NSCursor pop];

    if (_singleRow) {
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event {
    // Visual feedback
    self.alphaValue = track_info::kPressedAlpha;
}

- (void)mouseUp:(NSEvent *)event {
    self.alphaValue = 1.0;

    // Check if mouse is still inside
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(location, self.bounds)) {
        [self.delegate trackInfoViewDidClick:self];
    }
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    // Draw subtle background on hover
    if (self.isHovering) {
        if (_singleRow) {
            [[[NSColor labelColor] colorWithAlphaComponent:track_info::hoverAlpha(true)] setFill];
        } else {
            [[NSColor colorWithWhite:track_info::kHoverGrey alpha:track_info::hoverAlpha(false)] setFill];
        }
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:self.bounds
                                                             xRadius:track_info::kHoverRadius
                                                             yRadius:track_info::kHoverRadius];
        [path fill];
    }
}

- (BOOL)isFlipped {
    return YES;
}

@end
