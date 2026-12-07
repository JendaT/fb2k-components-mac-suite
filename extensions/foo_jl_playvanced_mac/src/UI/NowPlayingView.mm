#import "NowPlayingView.h"
#import "../Core/TrackInfo.h"
#import "../Core/ArtworkFetcher.h"
#import "PVSpectrumView.h"
#import "../Integration/PVSpectrumFeed.h"
#import "../../../../shared/UIStyles.h"
#import "../../../../shared/ShortcutHints.h"

static const CGFloat kBarHeight       = 52.0;
static const CGFloat kArtSize         = 40.0;
static const CGFloat kPadding         = 6.0;
static const CGFloat kButtonSize      = 28.0;   // play/pause circle
static const CGFloat kSmallButtonSize = 22.0;
static const CGFloat kButtonSpacing   = 2.0;
static const CGFloat kProgressHeight  = 4.0;
static const CGFloat kVolumeWidth     = 70.0;
static const CGFloat kRatingWidth     = 78.0;
static const CGFloat kTransportGap    = 8.0;
static const CGFloat kRightGap        = 6.0;
static const CGFloat kRowGap          = 6.0;   // transport row -> progress row
static const CGFloat kProgressRowHeight = 14.0;
static const CGFloat kMinColumnWidth  = 170.0;
static const CGFloat kMaxColumnWidth  = 560.0;

static NSPasteboardType const kSimPlaylistPBType = @"com.foobar2000.simplaylist.rows";

// Holds the shortcut hint pills above the bar; never takes a click.
@interface PVShortcutHintOverlay : NSView
@end

@implementation PVShortcutHintOverlay
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isFlipped { return YES; }
- (BOOL)isAccessibilityElement { return NO; }
@end

// Dark fade with a spinner over the cover while a song opens; never takes a click.
@interface PVLoadingOverlay : NSView
@property (nonatomic, assign) BOOL active;
@end

@implementation PVLoadingOverlay {
    NSProgressIndicator *_spinner;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        self.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.5].CGColor;
        self.layer.cornerRadius = 4.0;
        self.hidden = YES;
        _spinner = [[NSProgressIndicator alloc] init];
        _spinner.style = NSProgressIndicatorStyleSpinning;
        _spinner.controlSize = NSControlSizeSmall;
        _spinner.indeterminate = YES;
        _spinner.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];   // white on the dark fade
        [self addSubview:_spinner];
    }
    return self;
}

- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)layout {
    [super layout];
    const CGFloat size = 16.0;
    _spinner.frame = NSMakeRect((NSWidth(self.bounds) - size) / 2, (NSHeight(self.bounds) - size) / 2, size, size);
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    self.hidden = !active;
    if (!active) { [_spinner stopAnimation:nil]; return; }
    [_spinner startAnimation:nil];
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    self.alphaValue = 0;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.15;
        self.animator.alphaValue = 1.0;
    }];
}
@end

@interface NowPlayingView ()
@property (nonatomic, strong) PVLoadingOverlay *loadingOverlay;
@property (nonatomic, strong) PVShortcutHintOverlay *hintOverlay;
@property (nonatomic, strong, nullable) id hintToken;
@property (nonatomic, assign) BOOL hintsShown;
@property (nonatomic, strong) PVSpectrumView *spectrumView;
@property (nonatomic, strong) NSImageView *artworkView;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSTextField *artistLabel;
@property (nonatomic, strong) NSTextField *ratingLabel;
@property (nonatomic, strong) NSButton *prevButton;
@property (nonatomic, strong) NSButton *playPauseButton;
@property (nonatomic, strong) NSButton *nextButton;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic, strong) NSButton *shuffleButton;
@property (nonatomic, strong) NSButton *repeatButton;
@property (nonatomic, strong) NSButton *upNextButton;
@property (nonatomic, strong) NSButton *artViewButton;
@property (nonatomic, strong) NSButton *visualizerButton;
@property (nonatomic, strong) NSButton *fullScreenButton;
@property (nonatomic, strong) NSButton *muteButton;
@property (nonatomic, strong) NSSlider *progressSlider;
@property (nonatomic, strong) NSTextField *elapsedLabel;
@property (nonatomic, strong) NSTextField *remainingLabel;
@property (nonatomic, strong) NSSlider *volumeSlider;
@property (nonatomic, strong) NSTextField *upNextToastLabel;
@property (nonatomic, assign) NSUInteger upNextFeedbackToken;
@property (nonatomic, assign) BOOL isSeeking;
@property (nonatomic, assign) BOOL isDragTarget;
@property (nonatomic, strong) NSTrackingArea *trackInfoTrackingArea;
@property (nonatomic, strong) NSTrackingArea *ratingTrackingArea;
@property (nonatomic, assign) BOOL isTrackInfoHovering;
@property (nonatomic, assign) BOOL pressedArtist;   // mouse went down on the artist (else title)
@property (nonatomic, assign) NSInteger hoveredRatingValue;
@end

@implementation NowPlayingView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _playbackPosition = 0;
        _trackDuration = 0;
        _isPlaying = NO;
        _isPaused = NO;
        _volume = 1.0;
        _playbackOrder = 0;
        _isSeeking = NO;
        _hoveredRatingValue = 0;
        [self setupSubviews];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

#pragma mark - Track Info Hit Area

- (NSRect)trackInfoRect {
    if (_titleLabel.isHidden || !_trackInfo) return NSZeroRect;
    return NSUnionRect(_titleLabel.frame, _artistLabel.frame);
}

/// Spotify-style: the artist line opens the artist, everything else on the track text the album.
- (BOOL)isArtistAtPoint:(NSPoint)p {
    return !_artistLabel.isHidden && NSPointInRect(p, _artistLabel.frame);
}

/// Accent only the line the pointer is over (title, or artist).
- (void)updateTrackInfoHoverAtPoint:(NSPoint)p {
    BOOL artist = [self isArtistAtPoint:p];
    _titleLabel.textColor = artist ? fb2k_ui::textColor() : [NSColor controlAccentColor];
    _artistLabel.textColor = artist ? [NSColor controlAccentColor] : fb2k_ui::secondaryTextColor();
}

- (void)updateTrackInfoTrackingArea {
    if (_trackInfoTrackingArea) {
        [self removeTrackingArea:_trackInfoTrackingArea];
    }
    NSRect rect = [self trackInfoRect];
    if (NSIsEmptyRect(rect)) return;

    _trackInfoTrackingArea = [[NSTrackingArea alloc]
        initWithRect:rect
        options:(NSTrackingMouseEnteredAndExited |
                 NSTrackingMouseMoved |
                 NSTrackingActiveInActiveApp)
        owner:self
        userInfo:@{@"trackInfo": @YES}];
    [self addTrackingArea:_trackInfoTrackingArea];
}

/// The span the five stars actually draw in, not the label's fixed-width frame: the glyphs
/// are narrower than kRatingWidth, so splitting the whole frame into fifths put the 5th star
/// mostly in the 4th fifth.
- (NSRect)ratingRect {
    if (_ratingLabel.isHidden) return NSZeroRect;
    NSRect frame = _ratingLabel.frame;
    if (NSIsEmptyRect(frame)) return NSZeroRect;
    NSAttributedString *stars = _ratingLabel.attributedStringValue;
    if (stars.length == 0) {
        stars = [[NSAttributedString alloc] initWithString:@"★★★★★"
            attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightRegular]}];
    }
    CGFloat textX = [_ratingLabel.cell titleRectForBounds:_ratingLabel.bounds].origin.x;
    CGFloat width = MIN(ceil(stars.size.width), frame.size.width - textX);
    if (width < 1) return frame;
    return NSMakeRect(frame.origin.x + textX, frame.origin.y, width, frame.size.height);
}

- (void)updateRatingTrackingArea {
    if (_ratingTrackingArea) {
        [self removeTrackingArea:_ratingTrackingArea];
    }
    NSRect rect = [self ratingRect];
    if (NSIsEmptyRect(rect)) return;

    _ratingTrackingArea = [[NSTrackingArea alloc]
        initWithRect:rect
        options:(NSTrackingMouseEnteredAndExited |
                 NSTrackingMouseMoved |
                 NSTrackingActiveInActiveApp)
        owner:self
        userInfo:@{@"rating": @YES}];
    [self addTrackingArea:_ratingTrackingArea];
}

#pragma mark - Setup

- (void)setupSubviews {
    // Spectrum: first subview, so it sits behind every control; it never takes clicks.
    _spectrumView = [[PVSpectrumView alloc] initWithFrame:self.bounds];
    [self addSubview:_spectrumView];

    // Album art
    _artworkView = [[NSImageView alloc] init];
    _artworkView.imageScaling = NSImageScaleProportionallyUpOrDown;
    _artworkView.translatesAutoresizingMaskIntoConstraints = NO;
    _artworkView.wantsLayer = YES;
    _artworkView.layer.cornerRadius = 4.0;
    _artworkView.layer.masksToBounds = YES;
    [self addSubview:_artworkView];
    _loadingOverlay = [[PVLoadingOverlay alloc] init];
    [self addSubview:_loadingOverlay];

    // Title
    _titleLabel = [self makeLabel];
    _titleLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
    _titleLabel.textColor = fb2k_ui::textColor();
    [self addSubview:_titleLabel];

    // Artist
    _artistLabel = [self makeLabel];
    _artistLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    _artistLabel.textColor = fb2k_ui::secondaryTextColor();
    [self addSubview:_artistLabel];

    _ratingLabel = [self makeLabel];
    _ratingLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    _ratingLabel.alignment = NSTextAlignmentLeft;
    _ratingLabel.lineBreakMode = NSLineBreakByClipping;
    _ratingLabel.cell.truncatesLastVisibleLine = NO;
    [self addSubview:_ratingLabel];

    // Transport buttons
    _prevButton = [self makeTransportButton:@"backward.fill" size:kSmallButtonSize action:@selector(prevPressed:)];
    [self addSubview:_prevButton];

    _playPauseButton = [self makeTransportButton:@"play.fill" size:kButtonSize action:@selector(playPausePressed:)];
    _playPauseButton.wantsLayer = YES;
    _playPauseButton.layer.cornerRadius = kButtonSize / 2.0;
    [self updatePlayPauseColors];
    [self addSubview:_playPauseButton];

    _nextButton = [self makeTransportButton:@"forward.fill" size:kSmallButtonSize action:@selector(nextPressed:)];
    [self addSubview:_nextButton];

    // No Stop button (streaming-app style): Pause covers "stop listening", and Stop's dead
    // stopped state only confused Space/queue. Stop stays in foobar's Playback menu.

    _shuffleButton = [self makeTransportButton:@"shuffle" size:kSmallButtonSize action:@selector(shufflePressed:)];
    [self addSubview:_shuffleButton];

    _repeatButton = [self makeTransportButton:@"repeat" size:kSmallButtonSize action:@selector(repeatPressed:)];
    [self addSubview:_repeatButton];

    _upNextButton = [self makeTransportButton:@"list.bullet" size:kSmallButtonSize action:@selector(upNextPressed:)];
    _upNextButton.toolTip = @"Up Next";
    _upNextButton.image.accessibilityDescription = @"Up Next";
    [_upNextButton setAccessibilityLabel:@"Up Next"];
    [self addSubview:_upNextButton];

    _artViewButton = [self makeTransportButton:@"play.rectangle" size:kSmallButtonSize action:@selector(artViewPressed:)];
    _artViewButton.toolTip = @"Now Playing View";
    _artViewButton.image.accessibilityDescription = @"Now Playing View";
    [_artViewButton setAccessibilityLabel:@"Now Playing View"];
    [self addSubview:_artViewButton];

    _visualizerButton = [self makeTransportButton:@"waveform" size:kSmallButtonSize action:@selector(visualizerPressed:)];
    _visualizerButton.toolTip = @"Visualizer (\u2325\u2318V)";
    _visualizerButton.image.accessibilityDescription = @"Visualizer";
    [_visualizerButton setAccessibilityLabel:@"Visualizer"];
    [self addSubview:_visualizerButton];

    _fullScreenButton = [self makeTransportButton:@"arrow.up.left.and.arrow.down.right" size:kSmallButtonSize action:@selector(fullScreenPressed:)];
    _fullScreenButton.toolTip = @"Full Screen";
    [_fullScreenButton setAccessibilityLabel:@"Full Screen"];
    [self addSubview:_fullScreenButton];

    _muteButton = [self makeTransportButton:@"speaker.wave.2.fill" size:kSmallButtonSize action:@selector(mutePressed:)];
    [self addSubview:_muteButton];

    // Progress slider
    _progressSlider = [[NSSlider alloc] init];
    _progressSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _progressSlider.minValue = 0.0;
    _progressSlider.maxValue = 1.0;
    _progressSlider.doubleValue = 0.0;
    _progressSlider.target = self;
    _progressSlider.action = @selector(progressChanged:);
    _progressSlider.continuous = YES;
    [self addSubview:_progressSlider];

    // Elapsed time
    _elapsedLabel = [self makeTimeLabel];
    _elapsedLabel.alignment = NSTextAlignmentRight;
    [self addSubview:_elapsedLabel];

    // Remaining time
    _remainingLabel = [self makeTimeLabel];
    _remainingLabel.alignment = NSTextAlignmentLeft;
    [self addSubview:_remainingLabel];

    // Volume slider
    _volumeSlider = [[NSSlider alloc] init];
    _volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeSlider.minValue = 0.0;
    _volumeSlider.maxValue = 1.0;
    _volumeSlider.doubleValue = 1.0;
    _volumeSlider.target = self;
    _volumeSlider.action = @selector(volumeChanged:);
    _volumeSlider.continuous = YES;
    [self addSubview:_volumeSlider];

    // Transient "Added N to queue" label next to the Up Next button
    _upNextToastLabel = [self makeLabel];
    _upNextToastLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    _upNextToastLabel.textColor = [NSColor controlAccentColor];
    _upNextToastLabel.alignment = NSTextAlignmentRight;
    _upNextToastLabel.drawsBackground = YES;
    _upNextToastLabel.backgroundColor = [NSColor windowBackgroundColor];
    _upNextToastLabel.alphaValue = 0.0;
    _upNextToastLabel.hidden = YES;
    [self addSubview:_upNextToastLabel];

    // Shortcut hints (⌘ held): last subview, so it sits above the controls.
    _hintOverlay = [[PVShortcutHintOverlay alloc] initWithFrame:self.bounds];
    _hintOverlay.autoresizesSubviews = NO;
    _hintOverlay.wantsLayer = YES;
    _hintOverlay.alphaValue = 0.0;
    _hintOverlay.hidden = YES;
    [self addSubview:_hintOverlay];

    [self registerForDraggedTypes:@[kSimPlaylistPBType, NSPasteboardTypeFileURL]];

    [self updateMuteIcon];
    [self updateShuffleRepeatButtons];
}

- (NSTextField *)makeLabel {
    NSTextField *label = [[NSTextField alloc] init];
    label.bordered = NO;
    label.editable = NO;
    label.selectable = NO;
    label.drawsBackground = NO;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.cell.truncatesLastVisibleLine = YES;
    return label;
}

- (NSTextField *)makeTimeLabel {
    NSTextField *label = [self makeLabel];
    label.font = [NSFont monospacedDigitSystemFontOfSize:10.0 weight:NSFontWeightRegular];
    label.textColor = fb2k_ui::secondaryTextColor();
    label.stringValue = @"0:00";
    return label;
}

- (NSButton *)makeTransportButton:(NSString *)symbolName size:(CGFloat)size action:(SEL)action {
    NSButton *button = [[NSButton alloc] init];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bordered = NO;
    button.bezelStyle = NSBezelStyleRegularSquare;
    button.target = self;
    button.action = action;

    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:(size == kButtonSize ? 13 : 12)
        weight:NSFontWeightMedium
        scale:NSImageSymbolScaleMedium];

    NSImage *img = [[NSImage imageWithSystemSymbolName:symbolName
                                      accessibilityDescription:symbolName]
                    imageWithSymbolConfiguration:config];
    button.image = img;
    button.imagePosition = NSImageOnly;
    button.contentTintColor = fb2k_ui::textColor();

    [NSLayoutConstraint activateConstraints:@[
        [button.widthAnchor constraintEqualToConstant:size],
        [button.heightAnchor constraintEqualToConstant:size],
    ]];

    return button;
}

#pragma mark - Layout

- (void)layout {
    [super layout];
    _spectrumView.frame = self.bounds;

    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat midY = h / 2.0;

    // The full layout is always shown; stopped only changes enabled states
    // and what the track area displays.
    BOOL showSecondary = (w >= 500);
    _shuffleButton.hidden = !showSecondary;
    _repeatButton.hidden = !showSecondary;
    [self updateTransportEnabledStates];

    // Everything single-row (art, text stack, right icons) is centred on midY, which is also
    // the middle of the two-row centre column (transport row above, progress row below).
    CGFloat smallBtnY = midY - kSmallButtonSize / 2.0;

    // Narrow-width stages, applied in order until the centre column fits at its minimum:
    // 0 all shown (slider already shrinking), 1 rating hides, 2 text narrows, 3 volume slider
    // hides (mute stays), 4 Full Screen hides, 5 Visualizer hides, 6 Now Playing view hides, 7 Up Next hides.
    CGFloat baseText = (w < 500) ? 80.0 : (w < 700 ? 100.0 : 140.0);
    CGFloat transportW = showSecondary ? (4 * kSmallButtonSize + kButtonSize + 4 * kTransportGap)
                                       : (2 * kSmallButtonSize + kButtonSize + 2 * kTransportGap);
    CGFloat minColumn = MAX(transportW, kMinColumnWidth);

    int stage = 0;
    BOOL showRating, showVolume, showFS, showViz, showArt, showUpNext;
    CGFloat textWidth, leftEnd, rightW;
    for (;; stage++) {
        showRating = stage < 1;
        textWidth  = (stage >= 2) ? 56.0 : baseText;
        showVolume = stage < 3;
        showFS     = _artViewAvailable && stage < 4;
        showViz    = _visualizerAvailable && stage < 5;
        showArt    = _artViewAvailable && stage < 6;
        showUpNext = stage < 7;
        leftEnd = kPadding + kArtSize + kPadding + textWidth;
        rightW = kSmallButtonSize
               + (showVolume ? kButtonSpacing + kVolumeWidth : 0)
               + (showUpNext ? kRightGap + kSmallButtonSize : 0)
               + (showViz ? kRightGap + kSmallButtonSize : 0)
               + (showArt ? kRightGap + kSmallButtonSize : 0)
               + (showFS ? kRightGap + kSmallButtonSize : 0);
        CGFloat room = w - kPadding - rightW - leftEnd - 4 * kPadding;
        if (room >= minColumn || stage >= 7) break;
    }

    // Left group: art, then title / artist / rating stack
    CGFloat x = kPadding;
    _artworkView.frame = NSMakeRect(x, (h - kArtSize) / 2.0, kArtSize, kArtSize);
    _loadingOverlay.frame = _artworkView.frame;
    x += kArtSize + kPadding;
    _ratingLabel.hidden = !showRating;
    if (showRating) {
        _titleLabel.frame = NSMakeRect(x, midY - 22, textWidth, 15);
        _artistLabel.frame = NSMakeRect(x, midY - 7, textWidth, 14);
        _ratingLabel.frame = NSMakeRect(x, midY + 7, kRatingWidth, 15);
    } else {
        _titleLabel.frame = NSMakeRect(x, midY - 17, textWidth, 16);
        _artistLabel.frame = NSMakeRect(x, midY + 1, textWidth, 14);
        _ratingLabel.frame = NSZeroRect;
    }

    // Right group, laid out right to left: [mute][volume]  [Up Next] [Now Playing] [Visualizer] [Full Screen]
    CGFloat rightX = w - kPadding;
    _fullScreenButton.hidden = !showFS;
    if (showFS) {
        rightX -= kSmallButtonSize;
        _fullScreenButton.frame = NSMakeRect(rightX, smallBtnY, kSmallButtonSize, kSmallButtonSize);
        rightX -= kRightGap;
    }
    _visualizerButton.hidden = !showViz;
    if (showViz) {
        rightX -= kSmallButtonSize;
        _visualizerButton.frame = NSMakeRect(rightX, smallBtnY, kSmallButtonSize, kSmallButtonSize);
        rightX -= kRightGap;
    }
    _artViewButton.hidden = !showArt;
    if (showArt) {
        rightX -= kSmallButtonSize;
        _artViewButton.frame = NSMakeRect(rightX, smallBtnY, kSmallButtonSize, kSmallButtonSize);
        rightX -= kRightGap;
    }
    _upNextButton.hidden = !showUpNext;
    CGFloat upNextX = rightX - kSmallButtonSize;
    if (showUpNext) {
        _upNextButton.frame = NSMakeRect(upNextX, smallBtnY, kSmallButtonSize, kSmallButtonSize);
        rightX = upNextX - kRightGap;
    }
    _volumeSlider.hidden = !showVolume;
    if (showVolume) {
        rightX -= kVolumeWidth;
        _volumeSlider.frame = NSMakeRect(rightX, midY - 10, kVolumeWidth, 20);
        rightX -= kButtonSpacing;
    }
    rightX -= kSmallButtonSize;
    _muteButton.frame = NSMakeRect(rightX, smallBtnY, kSmallButtonSize, kSmallButtonSize);
    CGFloat rightStart = rightX;

    // Toast: right-aligned, ending just left of Up Next (or of the right group when it is hidden)
    {
        CGFloat toastAnchor = showUpNext ? upNextX : rightStart;
        CGFloat toastRight = toastAnchor - kButtonSpacing * 2;
        CGFloat toastLeft = leftEnd + kPadding;
        CGFloat toastWidth = MIN(170.0, MAX(0.0, toastRight - toastLeft));
        _upNextToastLabel.frame = NSMakeRect(toastRight - toastWidth, midY - 8, toastWidth, 16);
    }

    // Centre column: centred on the bar when possible, shifted clear of the side groups otherwise
    CGFloat colMin = leftEnd + 2 * kPadding;
    CGFloat colMax = rightStart - 2 * kPadding;
    CGFloat colW = MIN(kMaxColumnWidth, MAX(minColumn, w * 0.40));
    colW = MAX(minColumn, MIN(colW, colMax - colMin));
    CGFloat colX = MAX(colMin, MIN((w - colW) / 2.0, colMax - colW));
    CGFloat colTop = midY - (kButtonSize + kRowGap + kProgressRowHeight) / 2.0;

    // Transport row
    CGFloat tY = colTop + kButtonSize / 2.0;   // row centre
    CGFloat tx = colX + (colW - transportW) / 2.0;
    if (showSecondary) {
        _shuffleButton.frame = NSMakeRect(tx, tY - kSmallButtonSize / 2.0, kSmallButtonSize, kSmallButtonSize);
        tx += kSmallButtonSize + kTransportGap;
    }
    _prevButton.frame = NSMakeRect(tx, tY - kSmallButtonSize / 2.0, kSmallButtonSize, kSmallButtonSize);
    tx += kSmallButtonSize + kTransportGap;
    _playPauseButton.frame = NSMakeRect(tx, colTop, kButtonSize, kButtonSize);
    tx += kButtonSize + kTransportGap;
    _nextButton.frame = NSMakeRect(tx, tY - kSmallButtonSize / 2.0, kSmallButtonSize, kSmallButtonSize);
    tx += kSmallButtonSize + kTransportGap;
    if (showSecondary) {
        _repeatButton.frame = NSMakeRect(tx, tY - kSmallButtonSize / 2.0, kSmallButtonSize, kSmallButtonSize);
    }

    // Progress row: elapsed | slider | total
    CGFloat pY = colTop + kButtonSize + kRowGap + kProgressRowHeight / 2.0;
    CGFloat timeWidth = 36.0;
    _elapsedLabel.frame = NSMakeRect(colX, pY - 7, timeWidth, 14);
    _remainingLabel.frame = NSMakeRect(colX + colW - timeWidth, pY - 7, timeWidth, 14);
    CGFloat sliderLeft = colX + timeWidth + 6;
    CGFloat sliderWidth = MAX(40.0, colW - 2 * (timeWidth + 6));
    _progressSlider.frame = NSMakeRect(sliderLeft, pY - 10, sliderWidth, 20);

    [self updatePlayPauseColors];
    [self updateTrackInfoTrackingArea];
    [self updateRatingTrackingArea];

    _hintOverlay.frame = self.bounds;
    if (self.subviews.lastObject != _hintOverlay) {
        [self addSubview:_hintOverlay positioned:NSWindowAbove relativeTo:nil];
    }
    if (_hintsShown) [self rebuildShortcutHints];
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (_isDragTarget) {
        [[NSColor controlAccentColor] setStroke];
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 2, 2)
                                                            xRadius:4 yRadius:4];
        path.lineWidth = 3.0;
        [path stroke];
    }
}

#pragma mark - Drag Destination

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    if ([pb.types containsObject:kSimPlaylistPBType] ||
        [pb.types containsObject:NSPasteboardTypeFileURL]) {
        self.isDragTarget = YES;
        [self setNeedsDisplay:YES];
        return NSDragOperationCopy;
    }
    return NSDragOperationNone;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return _isDragTarget ? NSDragOperationCopy : NSDragOperationNone;
}

- (void)draggingExited:(nullable id<NSDraggingInfo>)sender {
    self.isDragTarget = NO;
    [self setNeedsDisplay:YES];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    return YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    self.isDragTarget = NO;
    [self setNeedsDisplay:YES];

    NSPasteboard *pb = [sender draggingPasteboard];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    // Prefer SimPlaylist internal type (carries foobar2000 paths)
    if ([pb.types containsObject:kSimPlaylistPBType]) {
        NSData *data = [pb dataForType:kSimPlaylistPBType];
        if (data) {
            NSDictionary *dragData = [NSKeyedUnarchiver
                unarchivedObjectOfClasses:[NSSet setWithObjects:
                    [NSDictionary class], [NSArray class],
                    [NSNumber class], [NSString class], nil]
                fromData:data error:nil];
            NSArray<NSString *> *dragPaths = dragData[@"paths"];
            if (dragPaths) [paths addObjectsFromArray:dragPaths];
        }
    }

    // Fallback to standard file URLs
    if (paths.count == 0 && [pb.types containsObject:NSPasteboardTypeFileURL]) {
        NSArray *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                          options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
        for (NSURL *url in urls) {
            if (url.path) [paths addObject:url.path];
        }
    }

    if (paths.count > 0 && [self.delegate respondsToSelector:@selector(nowPlayingViewDidReceiveDroppedPaths:)]) {
        [self.delegate nowPlayingViewDidReceiveDroppedPaths:paths];
        return YES;
    }
    return NO;
}

- (void)concludeDragOperation:(nullable id<NSDraggingInfo>)sender {
    self.isDragTarget = NO;
    [self setNeedsDisplay:YES];
}

#pragma mark - Actions

- (void)prevPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressPrevious];
}

- (void)playPausePressed:(id)sender {
    [self.delegate nowPlayingViewDidPressPlayPause];
}

- (void)nextPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressNext];
}

- (void)stopPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressStop];
}

- (void)shufflePressed:(id)sender {
    [self.delegate nowPlayingViewDidToggleShuffle];
}

- (void)repeatPressed:(id)sender {
    [self.delegate nowPlayingViewDidCycleRepeat];
}

- (void)fullScreenPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressFullScreen];
}

- (void)artViewPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressArtView];
}

- (void)visualizerPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressVisualizer];
}

- (void)upNextPressed:(id)sender {
    [self.delegate nowPlayingViewDidPressUpNext];
}

- (void)mutePressed:(id)sender {
    [self.delegate nowPlayingViewDidToggleMute];
}

- (void)progressChanged:(id)sender {
    double fraction = _progressSlider.doubleValue;
    [self.delegate nowPlayingViewDidSeekToPosition:fraction];
}

- (void)volumeChanged:(id)sender {
    float vol = (float)_volumeSlider.doubleValue;
    [self.delegate nowPlayingViewDidChangeVolume:vol];
}

#pragma mark - Property Setters

- (void)setArtworkImage:(NSImage *)artworkImage {
    _artworkImage = artworkImage;
    _spectrumView.artworkImage = artworkImage;
    _artworkView.image = artworkImage ?: [ArtworkFetcher placeholderImageOfSize:kArtSize];
    [self updatePlaceholderState];
}

- (void)setTrackInfo:(TrackInfo *)trackInfo {
    _trackInfo = trackInfo;
    if (trackInfo) {
        _titleLabel.stringValue = trackInfo.title ?: @"";
        _artistLabel.stringValue = trackInfo.artist ?: @"";
        [self updateRatingDisplayWithRating:[self ratingFromString:trackInfo.rating]];
    } else {
        _titleLabel.stringValue = @"";
        _artistLabel.stringValue = @"";
        [self updateRatingDisplayWithRating:0];
    }
    [self updatePlaceholderState];
    [self setNeedsLayout:YES];
}

// No track to show (stopped, Now Playing empty): muted placeholder art and
// "Nothing queued" in the track area.
- (void)updatePlaceholderState {
    const BOOL placeholder = (_trackInfo == nil && !_isPlaying);
    if (placeholder) {
        _titleLabel.stringValue = _statusText ?: @"Nothing queued";
        _titleLabel.textColor = [fb2k_ui::secondaryTextColor() colorWithAlphaComponent:0.6];
        _titleLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
        _artistLabel.stringValue = @"";
        if (!_artworkImage) _artworkView.image = [ArtworkFetcher placeholderImageOfSize:kArtSize];
        _artworkView.alphaValue = _artworkImage ? 1.0 : 0.45;
    } else {
        if (!_isTrackInfoHovering) _titleLabel.textColor = fb2k_ui::textColor();
        _titleLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
        _artworkView.alphaValue = 1.0;
    }
}

- (void)updateTransportEnabledStates {
    // isPlaying covers playing and paused.
    _playPauseButton.enabled = _isPlaying || _canStartPlayback;
    _playPauseButton.alphaValue = _playPauseButton.isEnabled ? 1.0 : 0.5;
    _prevButton.enabled = _isPlaying;
    _nextButton.enabled = _isPlaying;
    _stopButton.enabled = _isPlaying;
    _progressSlider.enabled = _isPlaying;
}

- (void)setCanStartPlayback:(BOOL)canStartPlayback {
    _canStartPlayback = canStartPlayback;
    [self updateTransportEnabledStates];
}

- (void)flashUpNextFeedback:(NSString *)text {
    const NSUInteger token = ++_upNextFeedbackToken;

    // Pulse: accent tint on the Up Next button, then back to its normal tint.
    _upNextButton.contentTintColor = [NSColor controlAccentColor];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.15;
        self->_upNextButton.animator.alphaValue = 0.35;
    } completionHandler:^{
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.3;
            self->_upNextButton.animator.alphaValue = 1.0;
        } completionHandler:nil];
    }];

    _upNextToastLabel.stringValue = text ?: @"";
    _upNextToastLabel.textColor = [NSColor controlAccentColor];
    _upNextToastLabel.hidden = NO;
    _upNextToastLabel.alphaValue = 1.0;
    [self setNeedsLayout:YES];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s->_upNextFeedbackToken != token) return;
        if (!s->_upNextActive) s->_upNextButton.contentTintColor = fb2k_ui::textColor();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s->_upNextFeedbackToken != token) return;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.4;
            s->_upNextToastLabel.animator.alphaValue = 0.0;
        } completionHandler:^{
            __strong typeof(weakSelf) s2 = weakSelf;
            if (s2 && s2->_upNextFeedbackToken == token) s2->_upNextToastLabel.hidden = YES;
        }];
    });
}

- (void)setPlaybackPosition:(double)playbackPosition {
    _playbackPosition = playbackPosition;
    if (!_isSeeking && _trackDuration > 0) {
        _progressSlider.doubleValue = playbackPosition / _trackDuration;
    }
    _elapsedLabel.stringValue = [self formatTime:playbackPosition];
    _remainingLabel.stringValue = [self formatTime:_trackDuration];
}

- (void)setStatusText:(NSString *)statusText {
    _statusText = [statusText copy];
    _loadingOverlay.active = _statusText.length > 0;
    [self updatePlaceholderState];
    [self setNeedsLayout:YES];
}

- (void)setIsPlaying:(BOOL)isPlaying {
    _isPlaying = isPlaying;
    [self updatePlayPauseIcon];
    [self updateTransportEnabledStates];
    [self updatePlaceholderState];
    [self setNeedsLayout:YES];
}

- (void)setIsPaused:(BOOL)isPaused {
    _isPaused = isPaused;
    [self updatePlayPauseIcon];
}

- (void)setVolume:(float)volume {
    _volume = volume;
    _volumeSlider.doubleValue = volume;
    [self updateMuteIcon];
}

- (void)setPlaybackOrder:(NSInteger)playbackOrder {
    _playbackOrder = playbackOrder;
    [self updateShuffleRepeatButtons];
}

- (void)setUpNextActive:(BOOL)upNextActive {
    _upNextActive = upNextActive;
    _upNextButton.contentTintColor = upNextActive ? [NSColor controlAccentColor] : fb2k_ui::textColor();
}

- (void)setArtViewAvailable:(BOOL)artViewAvailable {
    if (_artViewAvailable == artViewAvailable) return;
    _artViewAvailable = artViewAvailable;
    self.needsLayout = YES;
}

- (void)setVisualizerAvailable:(BOOL)visualizerAvailable {
    if (_visualizerAvailable == visualizerAvailable) return;
    _visualizerAvailable = visualizerAvailable;
    self.needsLayout = YES;
}

- (void)setVisualizerActive:(BOOL)visualizerActive {
    _visualizerActive = visualizerActive;
    _visualizerButton.contentTintColor = visualizerActive ? [NSColor controlAccentColor] : fb2k_ui::textColor();
}

- (void)setArtViewActive:(BOOL)artViewActive {
    _artViewActive = artViewActive;
    _artViewButton.contentTintColor = artViewActive ? [NSColor controlAccentColor] : fb2k_ui::textColor();
}

- (void)setFullScreenActive:(BOOL)fullScreenActive {
    _fullScreenActive = fullScreenActive;
    NSString *symbol = fullScreenActive ? @"arrow.down.right.and.arrow.up.left"
                                        : @"arrow.up.left.and.arrow.down.right";
    NSString *label = fullScreenActive ? @"Exit Full Screen" : @"Full Screen";
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:12 weight:NSFontWeightMedium scale:NSImageSymbolScaleMedium];
    _fullScreenButton.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
                               imageWithSymbolConfiguration:config];
    _fullScreenButton.toolTip = label;
    [_fullScreenButton setAccessibilityLabel:label];
    _fullScreenButton.contentTintColor = fullScreenActive ? [NSColor controlAccentColor] : fb2k_ui::textColor();
}

// White (dark mode) / label colour disc with the glyph in the bar background colour.
- (void)updatePlayPauseColors {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self->_playPauseButton.layer.backgroundColor = [NSColor labelColor].CGColor;
        self->_playPauseButton.contentTintColor = [NSColor windowBackgroundColor];
    }];
    _playPauseButton.alphaValue = _playPauseButton.isEnabled ? 1.0 : 0.5;
}

- (NSView *)upNextAnchorView {
    if (_upNextButton.isHidden || !_upNextButton.window) return nil;
    return _upNextButton;
}

- (void)updateMuteIcon {
    BOOL muted = (_volume <= 0.001f);
    NSString *symbol = muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill";
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:12 weight:NSFontWeightMedium scale:NSImageSymbolScaleMedium];
    _muteButton.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:symbol]
                         imageWithSymbolConfiguration:config];
    _muteButton.contentTintColor = muted ? [NSColor controlAccentColor] : fb2k_ui::textColor();
}

- (void)updateShuffleRepeatButtons {
    // Shuffle: active when order is 3 (Random), 4 (Shuffle tracks), 5 (Shuffle albums), 6 (Shuffle folders)
    BOOL shuffleActive = (_playbackOrder >= 3);
    _shuffleButton.contentTintColor = shuffleActive ? [NSColor controlAccentColor] : fb2k_ui::textColor();

    // Repeat: active when order is 1 (Repeat playlist) or 2 (Repeat track)
    BOOL repeatActive = (_playbackOrder == 1 || _playbackOrder == 2);
    BOOL repeatOne   = (_playbackOrder == 2);
    NSString *repeatSymbol = repeatOne ? @"repeat.1" : @"repeat";
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:12 weight:NSFontWeightMedium scale:NSImageSymbolScaleMedium];
    _repeatButton.image = [[NSImage imageWithSystemSymbolName:repeatSymbol accessibilityDescription:repeatSymbol]
                           imageWithSymbolConfiguration:config];
    _repeatButton.contentTintColor = repeatActive ? [NSColor controlAccentColor] : fb2k_ui::textColor();
}

- (void)updatePlayPauseIcon {
    NSString *symbol = (_isPlaying && !_isPaused) ? @"pause.fill" : @"play.fill";
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:13
        weight:NSFontWeightMedium
        scale:NSImageSymbolScaleMedium];
    _playPauseButton.image = [[NSImage imageWithSystemSymbolName:symbol
                                                accessibilityDescription:symbol]
                              imageWithSymbolConfiguration:config];
}

- (void)clearDisplay {
    _artworkImage = nil;
    _spectrumView.artworkImage = nil;
    _trackInfo = nil;
    _playbackPosition = 0;
    _trackDuration = 0;
    _isPlaying = NO;
    _isPaused = NO;
    _artworkView.image = nil;
    _titleLabel.stringValue = @"";
    _artistLabel.stringValue = @"";
    [self updateRatingDisplayWithRating:0];
    _progressSlider.doubleValue = 0;
    _elapsedLabel.stringValue = @"0:00";
    _remainingLabel.stringValue = @"0:00";
    [self updatePlayPauseIcon];
    [self updateTransportEnabledStates];
    [self updatePlaceholderState];
    [self setNeedsLayout:YES];
}

#pragma mark - Time Formatting

- (NSString *)formatTime:(double)seconds {
    if (seconds < 0 || !isfinite(seconds)) return @"0:00";
    int totalSeconds = (int)seconds;
    int minutes = totalSeconds / 60;
    int secs = totalSeconds % 60;
    return [NSString stringWithFormat:@"%d:%02d", minutes, secs];
}

#pragma mark - Rating

- (NSInteger)ratingFromString:(NSString *)value {
    NSInteger rating = value.integerValue;
    if (rating < 0) rating = 0;
    if (rating > 5) rating = 5;
    return rating;
}

- (void)updateRatingDisplayWithRating:(NSInteger)rating {
    NSInteger displayRating = (_hoveredRatingValue > 0) ? _hoveredRatingValue : rating;
    NSMutableAttributedString *stars = [[NSMutableAttributedString alloc] init];
    NSFont *font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
    // colorWithAlphaComponent: freezes a system colour to the appearance current when it runs,
    // and this runs outside drawing: resolve against our own appearance, rebuild when it changes.
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        for (NSInteger i = 1; i <= 5; i++) {
            BOOL filled = i <= displayRating;
            NSColor *color = filled ? [[NSColor controlAccentColor] colorWithAlphaComponent:(self->_hoveredRatingValue > 0 ? 0.75 : 1.0)]
                                    : [fb2k_ui::secondaryTextColor() colorWithAlphaComponent:0.55];
            [stars appendAttributedString:[[NSAttributedString alloc] initWithString:(filled ? @"★" : @"☆")
                                                                          attributes:@{NSFontAttributeName: font,
                                                                                       NSForegroundColorAttributeName: color}]];
        }
    }];
    _ratingLabel.attributedStringValue = stars;
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    if (_hintsShown) [self rebuildShortcutHints];
    [self updatePlayPauseColors];
    [self updateRatingDisplayWithRating:[self ratingFromString:self.trackInfo.rating]];
}

- (NSInteger)ratingValueAtPoint:(NSPoint)point {
    NSRect rect = [self ratingRect];
    if (NSIsEmptyRect(rect) || !NSPointInRect(point, rect)) return 0;
    CGFloat localX = point.x - rect.origin.x;
    NSInteger rating = (NSInteger)floor((localX / MAX(rect.size.width, 1.0)) * 5.0) + 1;
    return MAX(1, MIN(5, rating));
}

#pragma mark - Context Menu

/// Right-click on the bar's empty space: Show Spectrum toggle.
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    NSView *hit = [self hitTest:[self convertPoint:local toView:self.superview]];
    if (hit != self) return nil;
    if (NSPointInRect(local, [self trackInfoRect]) || NSPointInRect(local, [self ratingRect])) return nil;
    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *item = [menu addItemWithTitle:@"Show Spectrum" action:@selector(toggleSpectrum:) keyEquivalent:@""];
    item.target = self;
    item.state = [PVSpectrumFeed spectrumEnabled] ? NSControlStateValueOn : NSControlStateValueOff;
    return menu;
}

- (void)toggleSpectrum:(id)sender {
    [PVSpectrumFeed setSpectrumEnabled:![PVSpectrumFeed spectrumEnabled]];
}

#pragma mark - Track Info Hover & Click

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    if (!_ratingLabel.isHidden && NSPointInRect(local, [self ratingRect])) {
        return self;
    }
    if (!_titleLabel.isHidden && NSPointInRect(local, [self trackInfoRect])) {
        return self;
    }
    return [super hitTest:point];
}

- (void)mouseEntered:(NSEvent *)event {
    if ([event.trackingArea.userInfo[@"trackInfo"] boolValue]) {
        _isTrackInfoHovering = YES;
        [self updateTrackInfoHoverAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
        [[NSCursor pointingHandCursor] push];
    } else if ([event.trackingArea.userInfo[@"rating"] boolValue]) {
        [[NSCursor pointingHandCursor] push];
    }
}

- (void)mouseExited:(NSEvent *)event {
    if ([event.trackingArea.userInfo[@"trackInfo"] boolValue]) {
        _isTrackInfoHovering = NO;
        _titleLabel.textColor = fb2k_ui::textColor();
        _artistLabel.textColor = fb2k_ui::secondaryTextColor();
        [NSCursor pop];
    } else if ([event.trackingArea.userInfo[@"rating"] boolValue]) {
        _hoveredRatingValue = 0;
        [self updateRatingDisplayWithRating:[self ratingFromString:self.trackInfo.rating]];
        [NSCursor pop];
    }
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    if (_isTrackInfoHovering) [self updateTrackInfoHoverAtPoint:location];
    NSInteger hoverRating = [self ratingValueAtPoint:location];
    if (hoverRating != _hoveredRatingValue) {
        _hoveredRatingValue = hoverRating;
        [self updateRatingDisplayWithRating:[self ratingFromString:self.trackInfo.rating]];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger clickedRating = [self ratingValueAtPoint:location];
    if (clickedRating > 0) {
        NSInteger currentRating = [self ratingFromString:self.trackInfo.rating];
        NSInteger newRating = (currentRating == clickedRating) ? 0 : clickedRating;
        [self.delegate nowPlayingViewDidRequestSetRating:newRating];
        self.trackInfo.rating = [NSString stringWithFormat:@"%ld", (long)newRating];
        [self updateRatingDisplayWithRating:newRating];
        return;
    }
    if (NSPointInRect(location, [self trackInfoRect]) && !_titleLabel.isHidden) {
        _isTrackInfoHovering = YES;
        _pressedArtist = [self isArtistAtPoint:location];
        (_pressedArtist ? _artistLabel : _titleLabel).alphaValue = 0.7;
        return;
    }
    [super mouseDown:event];
}

- (void)mouseUp:(NSEvent *)event {
    if (_titleLabel.alphaValue < 1.0 || _artistLabel.alphaValue < 1.0) {
        _titleLabel.alphaValue = 1.0;
        _artistLabel.alphaValue = 1.0;

        NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
        // Only a release on the line that was pressed (title or artist) counts as a click.
        if (NSPointInRect(location, [self trackInfoRect]) && [self isArtistAtPoint:location] == _pressedArtist) {
            [self.delegate nowPlayingViewDidTapTrackInfoOnArtist:_pressedArtist];
        }
        _isTrackInfoHovering = NO;
        _titleLabel.textColor = fb2k_ui::textColor();
        _artistLabel.textColor = fb2k_ui::secondaryTextColor();
        return;
    }
    [super mouseUp:event];
}

#pragma mark - Shortcut hints (⌘ held)

// Which buttons get a label, left to right, and what it says. Each key is listed only
// when pressing it would do something right now (see PlayVancedShortcuts.mm; the
// visualizer's ⌥⌘V is handled by ShellVanced). Space is left out on purpose: next to
// the play button while ⌘ is down it would read as ⌘Space, which opens Spotlight.
- (NSArray<NSDictionary *> *)shortcutHintEntries {
    NSResponder *fr = self.window.firstResponder;
    // The arrow shortcuts and ⌥⌘V stay out of text fields, as in the key handlers.
    const BOOL typing = [fr isKindOfClass:[NSText class]];
    NSMutableArray *entries = [NSMutableArray array];
    void (^add)(NSButton *, NSString *) = ^(NSButton *button, NSString *text) {
        if (button.isHidden || NSIsEmptyRect(button.frame)) return;
        [entries addObject:@{@"button": button, @"text": text}];
    };
    add(_shuffleButton, @"⌘S");
    if (!typing && _isPlaying) add(_prevButton, @"⌘←");
    if (!typing && _isPlaying) add(_nextButton, @"⌘→");
    add(_repeatButton, @"⌘R");
    add(_upNextButton, @"⌥⌘U");
    if (!typing && _visualizerAvailable) add(_visualizerButton, @"⌥⌘V");
    return entries;
}

- (NSTextField *)makeHintPill:(NSString *)text {
    NSTextField *pill = [self makeLabel];
    pill.translatesAutoresizingMaskIntoConstraints = YES;
    pill.font = [NSFont systemFontOfSize:9.0 weight:NSFontWeightMedium];
    pill.alignment = NSTextAlignmentCenter;
    pill.lineBreakMode = NSLineBreakByClipping;
    pill.stringValue = text;
    pill.wantsLayer = YES;
    pill.layer.cornerRadius = 4.0;
    [pill setAccessibilityElement:NO];
    // System colours resolve against the bar's own light / dark appearance.
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        pill.textColor = [NSColor labelColor];
        pill.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:0.12].CGColor;
    }];
    NSSize size = [pill.attributedStringValue size];
    pill.frame = NSMakeRect(0, 0, ceil(size.width) + 8.0, 12.0);
    return pill;
}

- (void)rebuildShortcutHints {
    for (NSView *v in [_hintOverlay.subviews copy]) [v removeFromSuperview];

    // Pills sit under their buttons, in the gap above the progress row (the bar is too
    // short to put them above the transport row). Left to right.
    NSMutableArray<NSTextField *> *pills = [NSMutableArray array];
    for (NSDictionary *e in [self shortcutHintEntries]) {
        NSButton *button = e[@"button"];
        NSTextField *pill = [self makeHintPill:e[@"text"]];
        NSRect f = pill.frame;
        CGFloat x = NSMidX(button.frame) - f.size.width / 2.0;
        x = MAX(2.0, MIN(x, self.bounds.size.width - 2.0 - f.size.width));
        pill.frame = NSMakeRect(round(x), NSMaxY(button.frame) - 3.0, f.size.width, f.size.height);
        [pills addObject:pill];
    }
    // Neighbours that would touch: keep the one further right.
    NSTextField *kept = nil;
    for (NSTextField *pill in pills.reverseObjectEnumerator) {
        if (kept && NSMaxX(pill.frame) + 2.0 > NSMinX(kept.frame)) continue;
        [_hintOverlay addSubview:pill];
        kept = pill;
    }
}

- (void)shortcutHintsVisibilityChanged:(BOOL)visible {
    if (visible == _hintsShown) return;
    _hintsShown = visible;
    const BOOL still = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (visible) {
        [self rebuildShortcutHints];
        if (_hintOverlay.subviews.count == 0) { _hintsShown = NO; return; }
        _hintOverlay.hidden = NO;
        if (still) { _hintOverlay.alphaValue = 1.0; return; }
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.12;
            self->_hintOverlay.animator.alphaValue = 1.0;
        } completionHandler:nil];
    } else {
        if (still) {
            _hintOverlay.alphaValue = 0.0;
            _hintOverlay.hidden = YES;
            return;
        }
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.12;
            self->_hintOverlay.animator.alphaValue = 0.0;
        } completionHandler:^{
            if (!self->_hintsShown) self->_hintOverlay.hidden = YES;
        }];
    }
}

- (void)removeShortcutHintWatch {
    if (_hintToken) jl_remove_shortcut_hints(_hintToken);
    _hintToken = nil;
    // No watcher, no hints: drop them without a fade.
    _hintsShown = NO;
    [_hintOverlay.layer removeAllAnimations];
    _hintOverlay.alphaValue = 0.0;
    _hintOverlay.hidden = YES;
}

- (void)interruptShortcutHints {
    if (_hintToken) jl_interrupt_shortcut_hints(_hintToken);
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self removeShortcutHintWatch];
    if (!self.window) return;
    __weak typeof(self) weakSelf = self;
    _hintToken = jl_install_shortcut_hints(self, ^(BOOL visible) {
        [weakSelf shortcutHintsVisibilityChanged:visible];
    });
}

- (void)viewDidHide {
    [super viewDidHide];
    if (_hintToken) jl_refresh_shortcut_hints(_hintToken);
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if (_hintToken) jl_refresh_shortcut_hints(_hintToken);
}

- (void)dealloc {
    if (_hintToken) jl_remove_shortcut_hints(_hintToken);
}

#pragma mark - Keyboard

- (BOOL)acceptsFirstResponder { return YES; }

- (void)keyDown:(NSEvent *)event {
    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length > 0 && [chars characterAtIndex:0] == ' ') {
        // Same path as the Play button (stopped → starts Now Playing).
        [self.delegate nowPlayingViewDidPressPlayPause];
        return;
    }
    [super keyDown:event];
}

@end
