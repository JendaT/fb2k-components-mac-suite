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
#include "playback_controls/ControlsState.h"
#include "playback_controls/StackedLayout.h"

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

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setupViews];
    }
    return self;
}

- (instancetype)init {
    return [self initWithFrame:NSMakeRect(0, 0, 320, 60)];
}

#pragma mark - Layout

- (NSButton *)buttonWithSymbol:(NSString *)symbol
                     pointSize:(CGFloat)pointSize
                         label:(NSString *)label
                        action:(SEL)action {
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:pointSize weight:NSFontWeightMedium];
    NSImage *image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
                      imageWithSymbolConfiguration:config];
    NSButton *button = [NSButton buttonWithImage:image target:self action:action];
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.contentTintColor = [NSColor labelColor];
    button.accessibilityLabel = label;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    return button;
}

- (void)setupViews {
    // Row 1: the track name
    _trackInfoView = [[TrackInfoView alloc] initSingleRow];
    _trackInfoView.delegate = self;
    _trackInfoView.topRowColor = [NSColor secondaryLabelColor];  // "Not Playing" until a track plays
    _trackInfoView.translatesAutoresizingMaskIntoConstraints = NO;

    // Row 2: buttons, time, volume
    _previousButton = [self buttonWithSymbol:@"backward.fill" pointSize:14 label:@"Previous"
                                      action:@selector(previousTapped:)];
    _stopButton = [self buttonWithSymbol:@"stop.fill" pointSize:12 label:@"Stop"
                                  action:@selector(stopTapped:)];
    _playPauseButton = [[PlaybackPlayButton alloc] initWithDiameter:stacked::kPlayButtonSize
                                                             target:self
                                                             action:@selector(playPauseTapped:)];
    _nextButton = [self buttonWithSymbol:@"forward.fill" pointSize:14 label:@"Next"
                                  action:@selector(nextTapped:)];

    _timeLabel = [NSTextField labelWithString:@""];
    _timeLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    _timeLabel.textColor = [NSColor secondaryLabelColor];
    _timeLabel.alignment = NSTextAlignmentLeft;
    _timeLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _timeLabel.usesSingleLineMode = YES;
    _timeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_timeLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    _volumeSlider = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal];
    _volumeSlider.delegate = self;
    _volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;

    for (NSView *view in @[ _trackInfoView, _previousButton, _stopButton, _playPauseButton, _nextButton,
                            _timeLabel, _volumeSlider ]) {
        [self addSubview:view];
    }

    // The group (both rows) sits centred in whatever height the host gives.
    // Its ties to this view are 999, so it never forces the host's slot.
    NSLayoutGuide *group = [[NSLayoutGuide alloc] init];
    NSLayoutGuide *row2 = [[NSLayoutGuide alloc] init];
    [self addLayoutGuide:group];
    [self addLayoutGuide:row2];

    NSArray<NSLayoutConstraint *> *outer = @[
        [group.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [group.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [group.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [group.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor],
        [group.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor],
    ];
    for (NSLayoutConstraint *constraint in outer) {
        constraint.priority = 999;
    }
    [NSLayoutConstraint activateConstraints:outer];

    [NSLayoutConstraint activateConstraints:@[
        // Row 1 across the full width
        [_trackInfoView.topAnchor constraintEqualToAnchor:group.topAnchor],
        [_trackInfoView.leadingAnchor constraintEqualToAnchor:group.leadingAnchor],
        [_trackInfoView.trailingAnchor constraintEqualToAnchor:group.trailingAnchor],
        [_trackInfoView.heightAnchor constraintEqualToConstant:stacked::kTitleHeight],

        // Row 2 below it
        [row2.topAnchor constraintEqualToAnchor:_trackInfoView.bottomAnchor constant:stacked::kRowGap],
        [row2.heightAnchor constraintEqualToConstant:stacked::kControlsRowHeight],
        [row2.bottomAnchor constraintEqualToAnchor:group.bottomAnchor],
        [row2.leadingAnchor constraintEqualToAnchor:group.leadingAnchor],
        [row2.trailingAnchor constraintEqualToAnchor:group.trailingAnchor],

        [_previousButton.leadingAnchor constraintEqualToAnchor:row2.leadingAnchor],
        [_stopButton.leadingAnchor constraintEqualToAnchor:_previousButton.trailingAnchor
                                                  constant:stacked::kButtonGap],
        [_playPauseButton.leadingAnchor constraintEqualToAnchor:_stopButton.trailingAnchor
                                                       constant:stacked::kButtonGap],
        [_nextButton.leadingAnchor constraintEqualToAnchor:_playPauseButton.trailingAnchor
                                                  constant:stacked::kButtonGap],
        [_timeLabel.leadingAnchor constraintEqualToAnchor:_nextButton.trailingAnchor
                                                 constant:stacked::kTimeGap],
        [_volumeSlider.leadingAnchor constraintGreaterThanOrEqualToAnchor:_timeLabel.trailingAnchor
                                                                 constant:stacked::kVolumeGap],
        [_volumeSlider.trailingAnchor constraintEqualToAnchor:row2.trailingAnchor],

        [_previousButton.widthAnchor constraintEqualToConstant:stacked::kButtonSize],
        [_previousButton.heightAnchor constraintEqualToConstant:stacked::kButtonSize],
        [_stopButton.widthAnchor constraintEqualToConstant:stacked::kButtonSize],
        [_stopButton.heightAnchor constraintEqualToConstant:stacked::kButtonSize],
        [_playPauseButton.widthAnchor constraintEqualToConstant:stacked::kPlayButtonSize],
        [_playPauseButton.heightAnchor constraintEqualToConstant:stacked::kPlayButtonSize],
        [_nextButton.widthAnchor constraintEqualToConstant:stacked::kButtonSize],
        [_nextButton.heightAnchor constraintEqualToConstant:stacked::kButtonSize],
        [_volumeSlider.widthAnchor constraintEqualToConstant:stacked::kVolumeWidth],
        [_volumeSlider.heightAnchor constraintEqualToConstant:stacked::kVolumeHeight],

        [_previousButton.centerYAnchor constraintEqualToAnchor:row2.centerYAnchor],
        [_stopButton.centerYAnchor constraintEqualToAnchor:row2.centerYAnchor],
        [_playPauseButton.centerYAnchor constraintEqualToAnchor:row2.centerYAnchor],
        [_nextButton.centerYAnchor constraintEqualToAnchor:row2.centerYAnchor],
        [_timeLabel.centerYAnchor constraintEqualToAnchor:row2.centerYAnchor],
        [_volumeSlider.centerYAnchor constraintEqualToAnchor:row2.centerYAnchor],
    ]];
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

- (void)updateStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp {
    [_volumeSlider setStepVolume:value canStepDown:canStepDown canStepUp:canStepUp];
}

- (void)updateTrackInfoWithTopRow:(NSString *)topRow bottomRow:(NSString *)bottomRow {
    _trackInfoView.topRowText = topRow;
    _timeLabel.stringValue = bottomRow ?: @"";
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

@end
