//
//  PlaybackControlsView.mm
//  foo_jl_playback_controls_ext
//
//  Main container view implementation
//

#import "PlaybackControlsView.h"
#import <QuartzCore/QuartzCore.h>
#import "TrackInfoView.h"
#import "VolumeSliderView.h"

static const CGFloat kButtonSize = 24;  // compact layout
// Three-lane layout: transport buttons get bigger boxes and glyphs, play the biggest
static const CGFloat kLaneButtonSize = 28;
static const CGFloat kLaneGlyphSize = 14;
static const CGFloat kLanePlayGlyphSize = 18;

static NSPasteboardType const PlaybackButtonPasteboardType = @"com.foobar2000.playbackcontrols.button";

@interface PlaybackControlsView () <TrackInfoViewDelegate, VolumeSliderViewDelegate>

@property (nonatomic, strong) NSStackView *rootStack;   // rows: [info?] controls [info?]
@property (nonatomic, strong) NSStackView *stackView;  // the button row
@property (nonatomic, strong) NSLayoutConstraint *volumeFixedWidth;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *edgeMargins;       // compact layout
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *expandedSizing;    // three-lane layout
@property (nonatomic, strong) NSTextField *laneTimeLabel;  // time at one end of the button lane
@property (nonatomic, strong) NSLayoutConstraint *laneTimeLeading;
@property (nonatomic, strong) NSLayoutConstraint *laneTimeTrailing;
@property (nonatomic, strong) NSView *laneTimeView;        // its lane item, inset to line up with the title
@property (nonatomic, strong) NSView *transportLane;       // three lanes: buttons centered beside the time
@property (nonatomic, assign, readwrite) BOOL isExpanded;
@property (nonatomic, assign) BOOL expandCheckPending;
@property (nonatomic, strong) NSMutableArray<NSView *> *buttonViews;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *currentOrder;

// Transport buttons
@property (nonatomic, strong) NSButton *previousButton;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic, strong) NSButton *playPauseButton;
@property (nonatomic, strong) NSButton *nextButton;

// Volume and track info
@property (nonatomic, strong) VolumeSliderView *volumeSlider;
@property (nonatomic, strong) TrackInfoView *trackInfoView;

// Editing mode state
@property (nonatomic, assign, readwrite) BOOL isEditingMode;
@property (nonatomic, assign, readwrite) BOOL isCompactMode;
@property (nonatomic, strong, nullable) NSView *draggedView;
@property (nonatomic, assign) NSInteger dropTargetIndex;

// Long press
@property (nonatomic, strong) NSPressGestureRecognizer *longPressRecognizer;

@end

@implementation PlaybackControlsView

- (instancetype)initWithCompactMode:(BOOL)compact {
    self = [super initWithFrame:NSMakeRect(0, 0, 400, compact ? 28 : 36)];
    if (self) {
        _isCompactMode = compact;
        _isEditingMode = NO;
        _dropTargetIndex = -1;
        _showsTime = YES;
        _expandsWhenTall = YES;
        _laneTimeOnLeft = NO;
        _buttonViews = [NSMutableArray array];
        _currentOrder = [NSMutableArray arrayWithArray:@[@0, @1, @2, @3, @4, @5]];

        [self setupViews];
        [self setupGestureRecognizers];
        [self registerForDraggedTypes:@[PlaybackButtonPasteboardType]];
    }
    return self;
}

- (void)setupViews {
    // Outer column: the button row, plus the track info line when it sits above or below
    self.rootStack = [[NSStackView alloc] init];
    self.rootStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.rootStack.spacing = 4;  // between the track info line and the buttons
    self.rootStack.alignment = NSLayoutAttributeLeading;
    self.rootStack.translatesAutoresizingMaskIntoConstraints = NO;

    [self addSubview:self.rootStack];

    // Content stays centered vertically; extra panel height becomes empty space.
    // 10pt at the sides. In the compact layout the 2pt top/bottom margins set the
    // panel's minimum height (see updateSizingConstraints for the three-lane one).
    [NSLayoutConstraint activateConstraints:@[
        [self.rootStack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [self.rootStack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],
        [self.rootStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    self.edgeMargins = @[
        [self.rootStack.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:2],
        [self.rootStack.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-2]
    ];
    [NSLayoutConstraint activateConstraints:self.edgeMargins];

    self.stackView = [[NSStackView alloc] init];
    self.stackView.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.stackView.spacing = 2;
    self.stackView.alignment = NSLayoutAttributeCenterY;
    self.stackView.distribution = NSStackViewDistributionFill;
    self.stackView.translatesAutoresizingMaskIntoConstraints = NO;

    // arrangeViewsInOrder places the row in rootStack, or in transportLane for three lanes
    self.transportLane = [[NSView alloc] init];
    self.transportLane.translatesAutoresizingMaskIntoConstraints = NO;

    // Create buttons
    [self createTransportButtons];

    // Create volume slider
    [self createVolumeSlider];

    // Create track info view
    [self createTrackInfoView];
    [self createLaneTimeLabel];

    // Add views in default order
    [self arrangeViewsInOrder];
}

- (void)createTransportButtons {
    // Previous button
    self.previousButton = [self createButtonWithSymbol:@"backward.fill"
                                                action:@selector(previousTapped:)
                                                   tag:PlaybackButtonTypePrevious];

    // Stop button (hidden in compact mode)
    self.stopButton = [self createButtonWithSymbol:@"stop.fill"
                                            action:@selector(stopTapped:)
                                               tag:PlaybackButtonTypeStop];
    self.stopButton.hidden = self.isCompactMode;

    // Play/Pause button
    self.playPauseButton = [self createButtonWithSymbol:@"play.fill"
                                                 action:@selector(playPauseTapped:)
                                                    tag:PlaybackButtonTypePlayPause];

    // Next button
    self.nextButton = [self createButtonWithSymbol:@"forward.fill"
                                            action:@selector(nextTapped:)
                                               tag:PlaybackButtonTypeNext];

    // Store button views
    [self.buttonViews addObject:self.previousButton];
    [self.buttonViews addObject:self.stopButton];
    [self.buttonViews addObject:self.playPauseButton];
    [self.buttonViews addObject:self.nextButton];
}

- (NSButton *)createButtonWithSymbol:(NSString *)symbolName
                              action:(SEL)action
                                 tag:(NSInteger)tag {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbolName
                                                           accessibilityDescription:nil]
                                          target:self
                                          action:action];
    button.bezelStyle = NSBezelStyleTexturedRounded;
    button.bordered = NO;
    button.tag = tag;
    button.translatesAutoresizingMaskIntoConstraints = NO;

    [NSLayoutConstraint activateConstraints:@[
        [button.widthAnchor constraintEqualToConstant:24],
        [button.heightAnchor constraintEqualToConstant:24]
    ]];

    return button;
}

- (void)createVolumeSlider {
    self.volumeSlider = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal];
    self.volumeSlider.delegate = self;
    self.volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;

    // Fixed width next to inline track info; otherwise it stretches to fill the row
    CGFloat width = self.isCompactMode ? 60 : 100;
    self.volumeFixedWidth = [self.volumeSlider.widthAnchor constraintEqualToConstant:width];
    [self.volumeSlider setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [self.volumeSlider.widthAnchor constraintGreaterThanOrEqualToConstant:50],
        [self.volumeSlider.heightAnchor constraintEqualToConstant:22]
    ]];

    [self.buttonViews addObject:self.volumeSlider];
}

- (void)createTrackInfoView {
    self.trackInfoView = [[TrackInfoView alloc] init];
    self.trackInfoView.delegate = self;
    self.trackInfoView.translatesAutoresizingMaskIntoConstraints = NO;
    self.trackInfoView.hidden = self.isCompactMode;

    // Track info should expand to fill available space
    [self.trackInfoView setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];

    [self.buttonViews addObject:self.trackInfoView];
}

- (void)createLaneTimeLabel {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    label.textColor = [NSColor secondaryLabelColor];
    label.alignment = NSTextAlignmentRight;
    label.lineBreakMode = NSLineBreakByClipping;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    // Keeps its full width over button centering; clips only when the buttons can't fit
    [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.laneTimeLabel = label;

    // Same 4pt inset as the title text in TrackInfoView, so the two line up
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:label];
    // Inset on the outer side; buildTransportLane sets which side that is
    self.laneTimeLeading = [label.leadingAnchor constraintEqualToAnchor:container.leadingAnchor];
    self.laneTimeTrailing = [label.trailingAnchor constraintEqualToAnchor:container.trailingAnchor];
    [NSLayoutConstraint activateConstraints:@[
        self.laneTimeLeading,
        self.laneTimeTrailing,
        [label.topAnchor constraintEqualToAnchor:container.topAnchor],
        [label.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];
    self.laneTimeView = container;
}

- (void)arrangeViewsInOrder {
    // Take everything out of both stacks, then rebuild
    for (NSView *view in self.stackView.arrangedSubviews.copy) {
        [self.stackView removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    for (NSView *view in self.rootStack.arrangedSubviews.copy) {
        [self.rootStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [self.stackView removeFromSuperview];
    [self.laneTimeView removeFromSuperview];
    BOOL expanded = self.isExpanded;
    [self applyButtonSizes];

    // Add views in current order
    for (NSNumber *index in self.currentOrder) {
        NSInteger idx = index.integerValue;
        if (idx >= 0 && idx < (NSInteger)self.buttonViews.count) {
            NSView *view = self.buttonViews[idx];

            // Skip hidden items in compact mode
            if (self.isCompactMode) {
                if (idx == PlaybackButtonTypeStop || idx == PlaybackButtonTypeTrackInfo) {
                    continue;
                }
            }
            // Track info only joins the button row when inline
            if (idx == PlaybackButtonTypeTrackInfo &&
                (expanded || self.trackInfoPosition != PlaybackTrackInfoPositionInline)) {
                continue;
            }
            // Three lanes: volume gets its own lane
            if (idx == PlaybackButtonTypeVolume && expanded) {
                continue;
            }

            [self.stackView addArrangedSubview:view];
        }
    }
    if (expanded) {
        [self buildTransportLane];
    } else {
        [self.rootStack addArrangedSubview:self.stackView];
        [self.stackView.widthAnchor constraintEqualToAnchor:self.rootStack.widthAnchor].active = YES;
    }

    [self applyRowSpacing];
    [self placeTrackInfo];
    if (expanded) {
        [self.rootStack addArrangedSubview:self.volumeSlider];
        [self.volumeSlider.widthAnchor constraintEqualToAnchor:self.rootStack.widthAnchor].active = YES;
    }
    [self applyTimeVisibility];
    [self updateSizingConstraints];
}

#pragma mark - Three-lane layout

// The time sits at one end of the lane (laneTimeOnLeft) and the buttons are
// centered in the space between the time and the other end. On a narrow panel
// the buttons give up centering first; the time clips only when the buttons
// can't fit at all.
- (void)buildTransportLane {
    NSView *lane = self.transportLane;
    [lane addSubview:self.laneTimeView];
    [lane addSubview:self.stackView];
    [self.rootStack addArrangedSubview:lane];

    BOOL left = self.laneTimeOnLeft;
    // 4pt on the outer side, same as the title text in TrackInfoView, so the two line up
    self.laneTimeLabel.alignment = left ? NSTextAlignmentLeft : NSTextAlignmentRight;
    self.laneTimeLeading.constant = left ? 4 : 0;
    self.laneTimeTrailing.constant = left ? 0 : -4;

    NSLayoutGuide *space = [[NSLayoutGuide alloc] init];
    [lane addLayoutGuide:space];
    NSLayoutConstraint *center = [self.stackView.centerXAnchor constraintEqualToAnchor:space.centerXAnchor];
    center.priority = NSLayoutPriorityDefaultLow;

    NSArray<NSLayoutConstraint *> *sides;
    if (left) {
        sides = @[
            [self.laneTimeView.leadingAnchor constraintEqualToAnchor:lane.leadingAnchor],
            [self.stackView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.laneTimeView.trailingAnchor
                                                                      constant:8],
            [self.stackView.trailingAnchor constraintLessThanOrEqualToAnchor:lane.trailingAnchor],
            [space.leadingAnchor constraintEqualToAnchor:self.laneTimeView.trailingAnchor],
            [space.trailingAnchor constraintEqualToAnchor:lane.trailingAnchor],
        ];
    } else {
        sides = @[
            [self.laneTimeView.trailingAnchor constraintEqualToAnchor:lane.trailingAnchor],
            [self.stackView.leadingAnchor constraintGreaterThanOrEqualToAnchor:lane.leadingAnchor],
            [self.stackView.trailingAnchor constraintLessThanOrEqualToAnchor:self.laneTimeView.leadingAnchor
                                                                    constant:-8],
            [space.leadingAnchor constraintEqualToAnchor:lane.leadingAnchor],
            [space.trailingAnchor constraintEqualToAnchor:self.laneTimeView.leadingAnchor],
        ];
    }
    [NSLayoutConstraint activateConstraints:sides];
    [NSLayoutConstraint activateConstraints:@[
        [lane.widthAnchor constraintEqualToAnchor:self.rootStack.widthAnchor],
        [lane.heightAnchor constraintEqualToConstant:kLaneButtonSize],
        [self.laneTimeView.centerYAnchor constraintEqualToAnchor:lane.centerYAnchor],
        [self.stackView.centerYAnchor constraintEqualToAnchor:lane.centerYAnchor],
        center,
    ]];
}

- (void)setLaneTitleOnRight:(BOOL)laneTitleOnRight {
    if (_laneTitleOnRight == laneTitleOnRight) return;
    _laneTitleOnRight = laneTitleOnRight;
    [self applyTimeVisibility];
}

- (void)setLaneTimeOnLeft:(BOOL)laneTimeOnLeft {
    if (_laneTimeOnLeft == laneTimeOnLeft) return;
    _laneTimeOnLeft = laneTimeOnLeft;
    if (self.isExpanded) [self refreshLayout];
}

// Bigger boxes and glyphs for the transport buttons in three lanes
- (void)applyButtonSizes {
    BOOL big = self.isExpanded;
    CGFloat box = big ? kLaneButtonSize : kButtonSize;
    for (NSButton *button in @[self.previousButton, self.stopButton, self.playPauseButton, self.nextButton]) {
        for (NSLayoutConstraint *c in button.constraints) {
            if (c.firstItem == button && c.secondItem == nil &&
                (c.firstAttribute == NSLayoutAttributeWidth || c.firstAttribute == NSLayoutAttributeHeight)) {
                c.constant = box;
            }
        }
        CGFloat glyph = (button == self.playPauseButton) ? kLanePlayGlyphSize : kLaneGlyphSize;
        button.symbolConfiguration = big ? [NSImageSymbolConfiguration configurationWithPointSize:glyph
                                                                                           weight:NSFontWeightRegular]
                                         : nil;
    }
    self.stackView.spacing = big ? 6 : 2;
}

static const CGFloat kVolumeHeight = 22;
static const CGFloat kExpandedMargin = 6;

// Content height of the compact layout for the current settings
- (CGFloat)compactContentHeight {
    switch (self.trackInfoPosition) {
        case PlaybackTrackInfoPositionInline:
            return fmax(kButtonSize, [self.trackInfoView heightForSingleLine:NO showsTime:self.showsTime]);
        case PlaybackTrackInfoPositionTop:
        case PlaybackTrackInfoPositionBottom:
            return [self.trackInfoView heightForSingleLine:YES showsTime:self.showsTime]
                   + self.rootStack.spacing + kButtonSize;
        default:
            return kButtonSize;
    }
}

// Content height of title / buttons + time / volume
- (CGFloat)expandedContentHeight {
    return [self.trackInfoView heightForSingleLine:YES showsTime:NO]
           + self.rootStack.spacing + kLaneButtonSize + self.rootStack.spacing + kVolumeHeight;
}

- (BOOL)shouldExpand {
    if (self.isCompactMode || !self.expandsWhenTall) return NO;
    if (self.trackInfoPosition == PlaybackTrackInfoPositionHidden) return NO;
    return NSHeight(self.bounds) >= self.expandedContentHeight + 2 * kExpandedMargin;
}

// The panel's minimum height must stay the compact one, or it could never be
// dragged small enough to switch back. So in three lanes the edge margins
// become optional and a plain minimum height takes over.
- (void)updateSizingConstraints {
    if (self.expandedSizing) {
        [NSLayoutConstraint deactivateConstraints:self.expandedSizing];
        self.expandedSizing = nil;
    }
    if (!self.isExpanded) {
        [NSLayoutConstraint activateConstraints:self.edgeMargins];
        return;
    }
    [NSLayoutConstraint deactivateConstraints:self.edgeMargins];
    NSLayoutConstraint *top = [self.rootStack.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor
                                                                                     constant:kExpandedMargin];
    NSLayoutConstraint *bottom = [self.rootStack.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor
                                                                                         constant:-kExpandedMargin];
    top.priority = NSLayoutPriorityDefaultLow;
    bottom.priority = NSLayoutPriorityDefaultLow;
    NSLayoutConstraint *minHeight = [self.heightAnchor constraintGreaterThanOrEqualToConstant:
                                     self.compactContentHeight + 4];
    self.expandedSizing = @[top, bottom, minHeight];
    [NSLayoutConstraint activateConstraints:self.expandedSizing];
}

- (void)applyTimeVisibility {
    // In three lanes the time moves from the title line to the button lane
    self.trackInfoView.showsBottomRow = self.showsTime && !self.isExpanded;
    self.trackInfoView.titleAlignment = (self.isExpanded && self.laneTitleOnRight) ? NSTextAlignmentRight
                                                                                  : NSTextAlignmentLeft;
    // Transparent rather than hidden: it is the lane's stretching item, and a
    // hidden view would leave the stack with only fixed-width buttons
    self.laneTimeLabel.alphaValue = self.showsTime ? 1.0 : 0.0;
}

- (void)setCompactMode:(BOOL)compact {
    if (_isCompactMode == compact) return;
    _isCompactMode = compact;
    // What setupViews decided from the mode; refreshLayout redoes the rest
    self.stopButton.hidden = compact;
    self.volumeFixedWidth.constant = compact ? 60 : 100;
    [self refreshLayout];
}

// Rebuild if the layout should switch between compact and three lanes
- (void)refreshLayout {
    BOOL editing = self.isEditingMode;
    if (editing) [self stopJiggleAnimation];
    self.isExpanded = [self shouldExpand];
    [self arrangeViewsInOrder];
    if (editing) [self startJiggleAnimation];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    // Switch after the current layout pass, not inside it
    if (self.expandCheckPending) return;
    self.expandCheckPending = YES;
    __weak PlaybackControlsView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        PlaybackControlsView *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.expandCheckPending = NO;
        if ([strongSelf shouldExpand] != strongSelf.isExpanded) {
            [strongSelf refreshLayout];
        }
    });
}

- (void)setExpandsWhenTall:(BOOL)expandsWhenTall {
    if (_expandsWhenTall == expandsWhenTall) return;
    _expandsWhenTall = expandsWhenTall;
    [self refreshLayout];
}

// Small gap between the transport icons and the volume slider, on whichever side they meet
- (void)applyRowSpacing {
    static const CGFloat kVolumeGap = 8;
    NSArray<NSView *> *row = self.stackView.arrangedSubviews;
    for (NSView *view in row) {
        [self.stackView setCustomSpacing:NSStackViewSpacingUseDefault afterView:view];
    }
    NSUInteger v = [row indexOfObject:self.volumeSlider];
    if (v == NSNotFound) return;
    if (v > 0 && row[v - 1] != self.trackInfoView) {
        [self.stackView setCustomSpacing:kVolumeGap afterView:row[v - 1]];
    }
    if (v + 1 < row.count && row[v + 1] != self.trackInfoView) {
        [self.stackView setCustomSpacing:kVolumeGap afterView:self.volumeSlider];
    }
}

- (void)setShowsTime:(BOOL)showsTime {
    if (_showsTime == showsTime) return;
    _showsTime = showsTime;
    [self refreshLayout];  // changes the heights the layouts need
}

- (void)setTrackInfoPosition:(PlaybackTrackInfoPosition)position {
    if (_trackInfoPosition == position) return;
    _trackInfoPosition = position;
    [self refreshLayout];
}

// Put the track info on its own line above/below the buttons, or leave it in the row.
// Three lanes always put it on top.
- (void)placeTrackInfo {
    PlaybackTrackInfoPosition pos = self.trackInfoPosition;
    BOOL ownLine = self.isExpanded ||
                   (pos == PlaybackTrackInfoPositionTop || pos == PlaybackTrackInfoPositionBottom);

    self.trackInfoView.hidden = self.isCompactMode || pos == PlaybackTrackInfoPositionHidden;
    self.trackInfoView.singleLine = ownLine;
    self.volumeFixedWidth.active = (pos == PlaybackTrackInfoPositionInline && !self.isCompactMode &&
                                    !self.isExpanded);

    if (ownLine && !self.isCompactMode) {
        BOOL onTop = self.isExpanded || pos == PlaybackTrackInfoPositionTop;
        NSUInteger index = onTop ? 0 : self.rootStack.arrangedSubviews.count;
        [self.rootStack insertArrangedSubview:self.trackInfoView atIndex:index];
        [self.trackInfoView.widthAnchor constraintEqualToAnchor:self.rootStack.widthAnchor].active = YES;
    }
}

#pragma mark - Gesture Recognizers

- (void)setupGestureRecognizers {
    self.longPressRecognizer = [[NSPressGestureRecognizer alloc]
                                initWithTarget:self
                                action:@selector(handleLongPress:)];
    self.longPressRecognizer.minimumPressDuration = 0.5;
    [self addGestureRecognizer:self.longPressRecognizer];
}

- (void)handleLongPress:(NSPressGestureRecognizer *)recognizer {
    if (recognizer.state == NSGestureRecognizerStateBegan) {
        [self.delegate controlsViewDidRequestEditMode:self];
    }
}

#pragma mark - Button Actions

- (void)previousTapped:(id)sender {
    [self.delegate controlsViewDidTapPrevious:self];
}

- (void)stopTapped:(id)sender {
    [self.delegate controlsViewDidTapStop:self];
}

- (void)playPauseTapped:(id)sender {
    [self.delegate controlsViewDidTapPlayPause:self];
}

- (void)nextTapped:(id)sender {
    [self.delegate controlsViewDidTapNext:self];
}

#pragma mark - Context Menu

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    [self.delegate controlsViewDidRequestContextMenu:self atPoint:location];
}

#pragma mark - State Updates

- (void)updatePlayPauseState:(BOOL)isPlaying isPaused:(BOOL)isPaused {
    NSString *symbolName;
    if (!isPlaying) {
        symbolName = @"play.fill";
    } else if (isPaused) {
        symbolName = @"play.fill";
    } else {
        symbolName = @"pause.fill";
    }

    self.playPauseButton.image = [NSImage imageWithSystemSymbolName:symbolName
                                           accessibilityDescription:nil];
}

- (void)setVolumeFillColor:(NSColor *)volumeFillColor {
    _volumeFillColor = volumeFillColor;
    self.volumeSlider.fillColor = volumeFillColor;
}

- (void)updateVolume:(float)volumeDB {
    [self.volumeSlider setVolumeDB:volumeDB];
}

- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp {
    [self.volumeSlider setStepVolume:value canStepDown:canStepDown canStepUp:canStepUp];
}

- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow {
    self.trackInfoView.topRowText = topRow;
    self.trackInfoView.bottomRowText = bottomRow;
    self.laneTimeLabel.stringValue = bottomRow ?: @"";
}

#pragma mark - Button Order

- (NSArray<NSNumber *> *)buttonOrder {
    return [self.currentOrder copy];
}

- (void)setButtonOrder:(NSArray<NSNumber *> *)order {
    self.currentOrder = [order mutableCopy];
    [self arrangeViewsInOrder];
}

#pragma mark - Editing Mode

- (void)enterEditingMode {
    self.isEditingMode = YES;
    [self startJiggleAnimation];
}

- (void)exitEditingMode {
    self.isEditingMode = NO;
    [self stopJiggleAnimation];
}

- (void)startJiggleAnimation {
    for (NSView *view in self.stackView.arrangedSubviews) {
        view.wantsLayer = YES;

        CABasicAnimation *rotation = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        rotation.fromValue = @(-0.03);
        rotation.toValue = @(0.03);
        rotation.duration = 0.1;
        rotation.repeatCount = HUGE_VALF;
        rotation.autoreverses = YES;
        [view.layer addAnimation:rotation forKey:@"jiggle"];
    }
}

- (void)stopJiggleAnimation {
    for (NSView *view in self.stackView.arrangedSubviews) {
        [view.layer removeAnimationForKey:@"jiggle"];
    }
}

#pragma mark - Drag and Drop Source

- (void)mouseDown:(NSEvent *)event {
    if (!self.isEditingMode) {
        [super mouseDown:event];
        return;
    }

    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    // Find which view was clicked
    for (NSView *view in self.stackView.arrangedSubviews) {
        if (NSPointInRect(location, [self rowFrameOf:view])) {
            self.draggedView = view;
            break;
        }
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.isEditingMode || !self.draggedView) {
        [super mouseDragged:event];
        return;
    }

    // Calculate drag distance
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    NSRect draggedFrame = [self rowFrameOf:self.draggedView];
    NSPoint viewCenter = NSMakePoint(NSMidX(draggedFrame), NSMidY(draggedFrame));
    CGFloat distance = hypot(location.x - viewCenter.x, location.y - viewCenter.y);

    // Start drag if moved enough
    if (distance > 5) {
        NSInteger idx = [self.stackView.arrangedSubviews indexOfObject:self.draggedView];
        NSData *data = [NSKeyedArchiver archivedDataWithRootObject:@(idx)
                                             requiringSecureCoding:NO
                                                             error:nil];

        NSDraggingItem *draggingItem = [[NSDraggingItem alloc]
                                        initWithPasteboardWriter:[[NSPasteboardItem alloc] init]];

        NSPasteboardItem *pbItem = [[NSPasteboardItem alloc] init];
        [pbItem setData:data forType:PlaybackButtonPasteboardType];
        draggingItem = [[NSDraggingItem alloc] initWithPasteboardWriter:pbItem];

        // Create drag image
        NSImage *dragImage = [self imageOfView:self.draggedView];
        draggingItem.draggingFrame = draggedFrame;
        draggingItem.imageComponentsProvider = ^NSArray<NSDraggingImageComponent *> *{
            NSDraggingImageComponent *component =
                [NSDraggingImageComponent draggingImageComponentWithKey:NSDraggingImageComponentIconKey];
            component.contents = dragImage;
            component.frame = NSMakeRect(0, 0, dragImage.size.width, dragImage.size.height);
            return @[component];
        };

        [self beginDraggingSessionWithItems:@[draggingItem]
                                      event:event
                                     source:self];

        self.draggedView.alphaValue = 0.3;
    }
}

- (NSImage *)imageOfView:(NSView *)view {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];

    NSImage *image = [[NSImage alloc] initWithSize:view.bounds.size];
    [image addRepresentation:rep];
    return image;
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session
    sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return self.isEditingMode ? NSDragOperationMove : NSDragOperationNone;
}

- (void)draggingSession:(NSDraggingSession *)session
           endedAtPoint:(NSPoint)screenPoint
              operation:(NSDragOperation)operation {
    self.draggedView.alphaValue = 1.0;
    self.draggedView = nil;
}

#pragma mark - Drag and Drop Destination

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (!self.isEditingMode) return NSDragOperationNone;
    return NSDragOperationMove;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    if (!self.isEditingMode) return NSDragOperationNone;

    NSPoint location = [self convertPoint:[sender draggingLocation] fromView:nil];

    // Find target index based on position
    NSInteger targetIndex = 0;
    for (NSView *view in self.stackView.arrangedSubviews) {
        if (location.x > NSMidX([self rowFrameOf:view])) {
            targetIndex++;
        } else {
            break;
        }
    }

    self.dropTargetIndex = targetIndex;
    [self setNeedsDisplay:YES];

    return NSDragOperationMove;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    self.dropTargetIndex = -1;
    [self setNeedsDisplay:YES];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (!self.isEditingMode) return NO;

    NSPasteboard *pb = [sender draggingPasteboard];
    NSData *data = [pb dataForType:PlaybackButtonPasteboardType];

    if (!data) return NO;

    NSNumber *sourceIndex = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSNumber class]
                                                              fromData:data
                                                                 error:nil];
    if (!sourceIndex) return NO;

    NSInteger srcIdx = sourceIndex.integerValue;
    NSInteger dstIdx = self.dropTargetIndex;

    if (srcIdx < 0 || srcIdx >= (NSInteger)self.stackView.arrangedSubviews.count) return NO;
    if (dstIdx < 0) dstIdx = 0;
    if (dstIdx > (NSInteger)self.stackView.arrangedSubviews.count) {
        dstIdx = self.stackView.arrangedSubviews.count;
    }

    // Reorder in stack view
    NSView *view = self.stackView.arrangedSubviews[srcIdx];
    [self.stackView removeArrangedSubview:view];

    if (dstIdx > srcIdx) dstIdx--;
    if (dstIdx < 0) dstIdx = 0;

    [self.stackView insertArrangedSubview:view atIndex:dstIdx];
    [self applyRowSpacing];

    // Update current order
    [self updateOrderFromStackView];

    self.dropTargetIndex = -1;
    [self setNeedsDisplay:YES];

    [self.delegate controlsViewDidChangeButtonOrder:self];

    return YES;
}

- (void)updateOrderFromStackView {
    NSMutableArray<NSNumber *> *row = [NSMutableArray array];
    for (NSView *view in self.stackView.arrangedSubviews) {
        NSInteger idx = [self.buttonViews indexOfObject:view];
        if (idx != NSNotFound) {
            [row addObject:@(idx)];
        }
    }
    // Items not in the row right now (track info or volume on their own lane,
    // stop in compact mode) keep their slots; the row items fill the rest in
    // their new order
    NSSet<NSNumber *> *inRow = [NSSet setWithArray:row];
    NSMutableArray<NSNumber *> *merged = [NSMutableArray array];
    NSUInteger next = 0;
    for (NSNumber *idx in self.currentOrder) {
        if ([inRow containsObject:idx] && next < row.count) {
            [merged addObject:row[next++]];
        } else if (![inRow containsObject:idx]) {
            [merged addObject:idx];
        }
    }
    for (NSInteger idx = 0; idx < (NSInteger)self.buttonViews.count; idx++) {
        if (![merged containsObject:@(idx)]) {
            [merged addObject:@(idx)];
        }
    }
    self.currentOrder = merged;
}

// Frame of a button-row item in this view's coordinates
- (NSRect)rowFrameOf:(NSView *)view {
    return [self convertRect:view.frame fromView:self.stackView];
}

#pragma mark - Drawing

- (void)setBackgroundFill:(NSColor *)backgroundFill {
    _backgroundFill = backgroundFill;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    if (self.backgroundFill) {
        [self.backgroundFill setFill];
        NSRectFill(dirtyRect);
    }

    // Draw drop indicator in editing mode
    if (self.isEditingMode && self.dropTargetIndex >= 0) {
        [[NSColor controlAccentColor] setFill];

        CGFloat x = 8;
        if (self.dropTargetIndex < (NSInteger)self.stackView.arrangedSubviews.count) {
            NSView *targetView = self.stackView.arrangedSubviews[self.dropTargetIndex];
            x = NSMinX([self rowFrameOf:targetView]) - 2;
        } else if (self.stackView.arrangedSubviews.count > 0) {
            NSView *lastView = self.stackView.arrangedSubviews.lastObject;
            x = NSMaxX([self rowFrameOf:lastView]) + 2;
        }

        NSRect lane = [self convertRect:self.stackView.frame fromView:self.stackView.superview];
        NSRect indicator = NSMakeRect(x, NSMinY(lane) - 2, 3, NSHeight(lane) + 4);
        [[NSBezierPath bezierPathWithRoundedRect:indicator xRadius:1.5 yRadius:1.5] fill];
    }
}

#pragma mark - TrackInfoViewDelegate

- (void)trackInfoViewDidClick:(TrackInfoView *)view {
    [self.delegate controlsViewDidTapTrackInfo:self];
}

#pragma mark - VolumeSliderViewDelegate

- (void)volumeSliderView:(VolumeSliderView *)view didChangeVolume:(float)volumeDB {
    [self.delegate controlsView:self didChangeVolume:volumeDB];
}

- (void)volumeSliderView:(VolumeSliderView *)view didStepVolume:(int)direction {
    if ([self.delegate respondsToSelector:@selector(controlsView:didStepVolume:)]) {
        [self.delegate controlsView:self didStepVolume:direction];
    }
}

@end
