//
//  PlaybackControlsView.mm
//  foo_jl_playback_controls_ext
//
//  Main container view implementation
//

#import "PlaybackControlsView.h"
#import <QuartzCore/QuartzCore.h>
#import "TrackInfoView.h"
#import "ViewGeometry.h"
#import "VolumeSliderView.h"
#include "playback_controls/ButtonOrder.h"
#include "playback_controls/ClassicLayout.h"
#include "playback_controls/ControlsState.h"

using jl::playback_controls::Button;
using jl::playback_controls::ButtonOrder;
namespace classic = jl::playback_controls::classic;

static NSPasteboardType const PlaybackButtonPasteboardType = @"com.foobar2000.playbackcontrols.button";

@interface PlaybackControlsView () <TrackInfoViewDelegate, VolumeSliderViewDelegate>

@property (nonatomic, strong) NSStackView *stackView;
@property (nonatomic, strong) NSMutableArray<NSView *> *buttonViews;  // by the numbers of Button
@property (nonatomic, copy) NSArray<NSNumber *> *currentOrder;        // as read, or as the last drop left it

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

@implementation PlaybackControlsView {
    std::optional<ButtonOrder> _order;
}

- (instancetype)initWithCompactMode:(BOOL)compact {
    const jl::Size size = classic::initialSize(compact);
    self = [super initWithFrame:NSMakeRect(0, 0, size.w, size.h)];
    if (self) {
        _isCompactMode = compact;
        _isEditingMode = NO;
        _dropTargetIndex = -1;
        _buttonViews = [NSMutableArray array];
        _order.emplace(compact);
        _currentOrder = [self savedOrder];

        [self setupViews];
        [self setupGestureRecognizers];
        [self registerForDraggedTypes:@[PlaybackButtonPasteboardType]];
    }
    return self;
}

- (void)setupViews {
    // Create stack view
    self.stackView = [[NSStackView alloc] init];
    self.stackView.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.stackView.spacing = classic::kSpacing;
    self.stackView.alignment = NSLayoutAttributeCenterY;
    self.stackView.distribution = NSStackViewDistributionFill;
    self.stackView.translatesAutoresizingMaskIntoConstraints = NO;

    [self addSubview:self.stackView];
    [NSLayoutConstraint activateConstraints:@[
        [self.stackView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:classic::kMarginX],
        [self.stackView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-classic::kMarginX],
        [self.stackView.topAnchor constraintEqualToAnchor:self.topAnchor constant:classic::kMarginY],
        [self.stackView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-classic::kMarginY]
    ]];

    // Create buttons
    [self createTransportButtons];

    // Create volume slider
    [self createVolumeSlider];

    // Create track info view
    [self createTrackInfoView];

    // Add views in default order
    [self arrangeViewsInOrder];
}

- (void)createTransportButtons {
    // Previous button
    self.previousButton = [self createButtonWithSymbol:@"backward.fill"
                                                action:@selector(previousTapped:)
                                                   tag:(NSInteger)Button::Previous];

    // Stop button (hidden in compact mode)
    self.stopButton = [self createButtonWithSymbol:@"stop.fill"
                                            action:@selector(stopTapped:)
                                               tag:(NSInteger)Button::Stop];
    self.stopButton.hidden = self.isCompactMode;

    // Play/Pause button
    self.playPauseButton = [self createButtonWithSymbol:@"play.fill"
                                                 action:@selector(playPauseTapped:)
                                                    tag:(NSInteger)Button::PlayPause];

    // Next button
    self.nextButton = [self createButtonWithSymbol:@"forward.fill"
                                            action:@selector(nextTapped:)
                                               tag:(NSInteger)Button::Next];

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
        [button.widthAnchor constraintEqualToConstant:classic::kButtonSize],
        [button.heightAnchor constraintEqualToConstant:classic::kButtonSize]
    ]];

    return button;
}

- (void)createVolumeSlider {
    self.volumeSlider = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal];
    self.volumeSlider.delegate = self;
    self.volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;

    [NSLayoutConstraint activateConstraints:@[
        [self.volumeSlider.widthAnchor constraintEqualToConstant:classic::volumeWidth(self.isCompactMode)],
        [self.volumeSlider.heightAnchor constraintEqualToConstant:classic::kVolumeHeight]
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

- (void)arrangeViewsInOrder {
    // Remove all arranged subviews
    for (NSView *view in self.stackView.arrangedSubviews.copy) {
        [self.stackView removeArrangedSubview:view];
        [view removeFromSuperview];
    }

    // Add views in current order
    for (const Button button : _order->shown()) {
        [self.stackView addArrangedSubview:self.buttonViews[(NSUInteger)button]];
    }
}

#pragma mark - Gesture Recognizers

- (void)setupGestureRecognizers {
    self.longPressRecognizer = [[NSPressGestureRecognizer alloc]
                                initWithTarget:self
                                action:@selector(handleLongPress:)];
    self.longPressRecognizer.minimumPressDuration = classic::kLongPressSeconds;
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
    jl::playback_controls::ControlsState state;
    state.playing = isPlaying;
    state.paused = isPaused;
    NSString *symbolName = state.showsPause() ? @"pause.fill" : @"play.fill";

    self.playPauseButton.image = [NSImage imageWithSystemSymbolName:symbolName
                                           accessibilityDescription:nil];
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
}

#pragma mark - Button Order

- (NSArray<NSNumber *> *)buttonOrder {
    return self.currentOrder;
}

- (NSArray<NSNumber *> *)savedOrder {
    NSMutableArray<NSNumber *> *order = [NSMutableArray array];
    for (const std::int64_t number : _order->saved()) {
        [order addObject:@((NSInteger)number)];
    }
    return order;
}

- (void)setButtonOrder:(NSArray<NSNumber *> *)order {
    std::vector<std::int64_t> numbers;
    for (NSNumber *number in order) {
        numbers.push_back(number.integerValue);
    }
    _order->set(std::move(numbers));
    self.currentOrder = order;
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
        rotation.fromValue = @(-classic::kJiggleRadians);
        rotation.toValue = @(classic::kJiggleRadians);
        rotation.duration = classic::kJiggleSeconds;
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

// In the stack view's coordinates; see ClassicLayout.h
- (std::vector<jl::Rect>)itemFrames {
    std::vector<jl::Rect> frames;
    for (NSView *view in self.stackView.arrangedSubviews) {
        frames.push_back(coreRect(view.frame));
    }
    return frames;
}

- (void)mouseDown:(NSEvent *)event {
    if (!self.isEditingMode) {
        [super mouseDown:event];
        return;
    }

    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    // Find which view was clicked
    if (const auto index = classic::itemAt(corePoint(location), [self itemFrames])) {
        self.draggedView = self.stackView.arrangedSubviews[*index];
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.isEditingMode || !self.draggedView) {
        [super mouseDragged:event];
        return;
    }

    // Calculate drag distance
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    // Start drag if moved enough
    if (classic::startsDrag(corePoint(location), coreRect(self.draggedView.frame))) {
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
        draggingItem.draggingFrame = self.draggedView.frame;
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

    self.dropTargetIndex = (NSInteger)classic::dropIndex(location.x, [self itemFrames]);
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

    const std::int64_t from = sourceIndex.integerValue;
    const auto place = _order->move(from, self.dropTargetIndex);
    if (!place) return NO;
    self.currentOrder = [self savedOrder];

    // Reorder in stack view
    NSView *view = self.stackView.arrangedSubviews[(NSUInteger)from];
    [self.stackView removeArrangedSubview:view];
    [self.stackView insertArrangedSubview:view atIndex:(NSInteger)*place];

    self.dropTargetIndex = -1;
    [self setNeedsDisplay:YES];

    [self.delegate controlsViewDidChangeButtonOrder:self];

    return YES;
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    // Draw drop indicator in editing mode
    if (self.isEditingMode && self.dropTargetIndex >= 0) {
        [[NSColor controlAccentColor] setFill];

        NSRect indicator = viewRect(classic::dropLine((std::size_t)self.dropTargetIndex, [self itemFrames],
                                                      self.bounds.size.height));
        [[NSBezierPath bezierPathWithRoundedRect:indicator
                                         xRadius:classic::kDropLineRadius
                                         yRadius:classic::kDropLineRadius] fill];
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
