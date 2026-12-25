//
//  PlaybackControlsStackedView.mm
//  foo_jl_playback_controls_ext
//
//  The stacked layout for JL Shell's bar and top band
//

#import "PlaybackControlsStackedView.h"
#import "PlaybackControlsView.h"
#import "PlaybackPlayButton.h"
#import "TrackInfoView.h"
#import "VolumeSliderView.h"
#include "Bridge.h"
#include "playback_controls/ControlsState.h"
#include "playback_controls/StackedLayout.h"

using jl::playback_controls::VolumeMemory;
namespace stacked = jl::playback_controls::stacked;

@interface PlaybackControlsStackedView () <TrackInfoViewDelegate, VolumeSliderViewDelegate>
@end

@implementation PlaybackControlsStackedView {
    TrackInfoView *_trackInfoView;
    NSButton *_previousButton;
    NSButton *_stopButton;
    PlaybackPlayButton *_playPauseButton;
    NSButton *_nextButton;
    NSTextField *_timeLabel;
    VolumeSliderView *_volumeSlider;
}

- (instancetype)initWithMemory:(VolumeMemory &)memory {
    self = [super initWithFrame:NSMakeRect(0, 0, 320, 60)];
    if (self) {
        [self setupViewsWithMemory:memory];
    }
    return self;
}

#pragma mark - Layout

- (NSButton *)buttonWithSymbol:(NSString *)symbol look:(const stacked::ButtonLook &)look action:(SEL)action {
    NSString *label = @(look.label);
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:look.iconSize weight:NSFontWeightMedium];
    NSImage *image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
                      imageWithSymbolConfiguration:config];
    NSButton *button = [NSButton buttonWithImage:image target:self action:action];
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.contentTintColor = [NSColor labelColor];
    button.accessibilityLabel = label;
    return button;
}

- (void)setupViewsWithMemory:(VolumeMemory &)memory {
    // Row 1: the track name
    _trackInfoView = [[TrackInfoView alloc] initSingleRow];
    _trackInfoView.delegate = self;
    _trackInfoView.topRowColor = [NSColor secondaryLabelColor];  // "Not Playing" until a track plays

    // Row 2: buttons, time, volume
    _previousButton = [self buttonWithSymbol:@"backward.fill" look:stacked::kPrevious action:@selector(previousTapped:)];
    _stopButton = [self buttonWithSymbol:@"stop.fill" look:stacked::kStop action:@selector(stopTapped:)];
    _playPauseButton = [[PlaybackPlayButton alloc] initWithDiameter:stacked::kPlayButtonSize
                                                             target:self
                                                             action:@selector(playPauseTapped:)];
    _nextButton = [self buttonWithSymbol:@"forward.fill" look:stacked::kNext action:@selector(nextTapped:)];

    _timeLabel = [NSTextField labelWithString:@""];
    _timeLabel.font = jl::font(stacked::timeFont());
    _timeLabel.textColor = [NSColor secondaryLabelColor];
    _timeLabel.alignment = NSTextAlignmentLeft;
    _timeLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _timeLabel.usesSingleLineMode = YES;

    _volumeSlider = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:memory];
    _volumeSlider.delegate = self;

    for (NSView *view in @[ _trackInfoView, _previousButton, _stopButton, _playPauseButton, _nextButton,
                            _timeLabel, _volumeSlider ]) {
        view.translatesAutoresizingMaskIntoConstraints = YES;  // -layout sets the frames
        [self addSubview:view];
    }

    // What the rows need, for a host that asks. At 999 it never forces the host's slot.
    NSArray<NSLayoutConstraint *> *needs = @[
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:stacked::kFixedWidth],
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:stacked::kGroupHeight],
    ];
    for (NSLayoutConstraint *constraint in needs) {
        constraint.priority = 999;
    }
    [NSLayoutConstraint activateConstraints:needs];
}

- (void)layout {
    // First, so that the items lay out their own contents in these frames.
    const stacked::Frames frames = stacked::frames(jl::size(self.bounds.size), jl::size(_timeLabel.intrinsicContentSize),
                                                   self.window.backingScaleFactor);
    const std::pair<NSView *, jl::Rect> places[] = {
        {_trackInfoView, frames.title}, {_previousButton, frames.previous}, {_stopButton, frames.stop},
        {_playPauseButton, frames.play}, {_nextButton, frames.next}, {_timeLabel, frames.time},
        {_volumeSlider, frames.volume}};
    for (const auto &[view, place] : places) {
        view.frame = [view frameForAlignmentRect:jl::cg(place)];
    }
    [super layout];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    self.needsLayout = YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout = YES;
}

#pragma mark - PlaybackControlsDisplay

- (void)updatePlayPauseState:(BOOL)isPlaying isPaused:(BOOL)isPaused {
    // Paused shows play, as in the classic layout
    jl::playback_controls::ControlsState state;
    state.playing = isPlaying;
    state.paused = isPaused;
    _playPauseButton.showsPause = state.showsPause();
    _trackInfoView.topRowColor = state.dimsTrack() ? [NSColor secondaryLabelColor] : [NSColor labelColor];
}

- (void)updateVolume:(float)volumeDB {
    [_volumeSlider setVolumeDB:volumeDB];
}

- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp
             deviceMuted:(nullable NSNumber *)deviceMuted {
    [_volumeSlider setStepVolume:value canStepDown:canStepDown canStepUp:canStepUp deviceMuted:deviceMuted];
}

- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow {
    _trackInfoView.topRowText = topRow;
    _timeLabel.stringValue = bottomRow ?: @"";
    self.needsLayout = YES;  // the time takes the width of its text
}

#pragma mark - Actions

- (void)previousTapped:(id)sender {
    if ([self.delegate respondsToSelector:@selector(controlsViewDidTapPrevious:)]) {
        [self.delegate controlsViewDidTapPrevious:self];
    }
}

- (void)stopTapped:(id)sender {
    if ([self.delegate respondsToSelector:@selector(controlsViewDidTapStop:)]) {
        [self.delegate controlsViewDidTapStop:self];
    }
}

- (void)playPauseTapped:(id)sender {
    if ([self.delegate respondsToSelector:@selector(controlsViewDidTapPlayPause:)]) {
        [self.delegate controlsViewDidTapPlayPause:self];
    }
}

- (void)nextTapped:(id)sender {
    if ([self.delegate respondsToSelector:@selector(controlsViewDidTapNext:)]) {
        [self.delegate controlsViewDidTapNext:self];
    }
}

#pragma mark - TrackInfoViewDelegate

- (void)trackInfoViewDidClick:(TrackInfoView *)view {
    if ([self.delegate respondsToSelector:@selector(controlsViewDidTapTrackInfo:)]) {
        [self.delegate controlsViewDidTapTrackInfo:self];
    }
}

#pragma mark - VolumeSliderViewDelegate

- (void)volumeSliderView:(VolumeSliderView *)view didChangeVolume:(float)volumeDB {
    if ([self.delegate respondsToSelector:@selector(controlsView:didChangeVolume:)]) {
        [self.delegate controlsView:self didChangeVolume:volumeDB];
    }
}

- (void)volumeSliderView:(VolumeSliderView *)view didStepVolume:(int)direction {
    if ([self.delegate respondsToSelector:@selector(controlsView:didStepVolume:)]) {
        [self.delegate controlsView:self didStepVolume:direction];
    }
}

- (void)volumeSliderViewDidToggleDeviceMute:(VolumeSliderView *)view {
    if ([self.delegate respondsToSelector:@selector(controlsViewDidToggleDeviceMute:)]) {
        [self.delegate controlsViewDidToggleDeviceMute:self];
    }
}

@end
