//
//  TrackInfoView.mm
//  foo_jl_playback_controls_ext
//
//  Two-row track info display implementation
//

#import "TrackInfoView.h"

@interface TrackInfoView ()

@property (nonatomic, strong) NSTextField *topRowLabel;
@property (nonatomic, strong) NSTextField *bottomRowLabel;
@property (nonatomic, strong) NSStackView *rowStack;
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
    _topRowText = @"Not Playing";
    _bottomRowText = @"";
    _topRowFont = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    _bottomRowFont = [NSFont systemFontOfSize:10 weight:NSFontWeightRegular];
    _topRowColor = [NSColor labelColor];
    _bottomRowColor = [NSColor secondaryLabelColor];
    _isHovering = NO;
    _showsBottomRow = YES;
    _titleAlignment = NSTextAlignmentLeft;
    if (_singleRow) {
        _topRowFont = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    }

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

    // Title truncates first; the time keeps its full width
    [self.topRowLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                               forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.topRowLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.bottomRowLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.bottomRowLabel setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *stack = [[NSStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:self.topRowLabel];
    [stack addArrangedSubview:self.bottomRowLabel];
    self.rowStack = stack;
    [self applyLineMode];

    [self addSubview:stack];

    // Pin all edges so the view's height is the text height
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
        [stack.topAnchor constraintEqualToAnchor:self.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:60]
    ]];
}

- (void)applyLineMode {
    if (self.singleLine) {
        self.rowStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        self.rowStack.alignment = NSLayoutAttributeFirstBaseline;
        self.rowStack.distribution = NSStackViewDistributionFill;
        self.rowStack.spacing = 6;
        self.topRowLabel.font = [TrackInfoView singleLineTitleFont];
        self.bottomRowLabel.font = [TrackInfoView singleLineTimeFont];
    } else {
        self.rowStack.orientation = NSUserInterfaceLayoutOrientationVertical;
        self.rowStack.alignment = NSLayoutAttributeLeading;
        self.rowStack.spacing = 0;
        self.topRowLabel.font = self.topRowFont;
        self.bottomRowLabel.font = self.bottomRowFont;
    }
}

+ (NSFont *)singleLineTitleFont {
    return [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
}

+ (NSFont *)singleLineTimeFont {
    return [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular];
}

static CGFloat labelHeight(NSFont *font) {
    NSTextField *probe = [NSTextField labelWithString:@"Ag"];
    probe.font = font;
    return ceil(probe.fittingSize.height);
}

- (CGFloat)heightForSingleLine:(BOOL)singleLine showsTime:(BOOL)showsTime {
    if (singleLine) {
        CGFloat h = labelHeight([TrackInfoView singleLineTitleFont]);
        return showsTime ? fmax(h, labelHeight([TrackInfoView singleLineTimeFont])) : h;
    }
    CGFloat h = labelHeight(self.topRowFont);
    return showsTime ? h + labelHeight(self.bottomRowFont) : h;
}

- (void)setTitleAlignment:(NSTextAlignment)titleAlignment {
    _titleAlignment = titleAlignment;
    self.topRowLabel.alignment = titleAlignment;
}

- (void)setShowsBottomRow:(BOOL)showsBottomRow {
    _showsBottomRow = showsBottomRow;
    // Hidden arranged views are detached, so the title takes the freed space
    self.bottomRowLabel.hidden = !showsBottomRow;
}

- (void)setSingleLine:(BOOL)singleLine {
    if (_singleLine == singleLine) return;
    _singleLine = singleLine;
    [self applyLineMode];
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
        [self.topRowLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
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
    self.alphaValue = 0.7;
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
            [[[NSColor labelColor] colorWithAlphaComponent:0.06] setFill];
        } else {
            [[NSColor colorWithWhite:0.5 alpha:0.1] setFill];
        }
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:self.bounds
                                                             xRadius:4
                                                             yRadius:4];
        [path fill];
    }
}

- (BOOL)isFlipped {
    return YES;
}

@end
