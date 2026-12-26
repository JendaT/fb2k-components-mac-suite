//
//  VolumeSliderView.mm
//  foo_jl_playback_controls_ext
//
//  Volume slider implementation
//

#import "VolumeSliderView.h"
#import "PlaybackControlsSlider.h"
#include "playback_controls/VolumeModel.h"

using jl::playback_controls::VolumeMemory;
using jl::playback_controls::VolumeModel;
using jl::playback_controls::WheelSteps;
namespace stepper = jl::playback_controls::stepper;
namespace slider = jl::playback_controls::slider;

@interface VolumeSliderView ()

@property (nonatomic, strong) PlaybackControlsSlider *slider;
@property (nonatomic, strong) NSButton *muteButton;
@property (nonatomic, strong) NSButton *stepDownButton;
@property (nonatomic, strong) NSButton *stepUpButton;
@property (nonatomic, strong) NSTextField *stepValueLabel;

@end

@implementation VolumeSliderView {
    VolumeModel _model;
    VolumeMemory *_memory;
    WheelSteps _wheel;
    NSLayoutConstraint *_stepsLeading;  // horizontal only
}

- (instancetype)initWithOrientation:(VolumeSliderOrientation)orientation memory:(VolumeMemory &)memory {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _memory = &memory;
        _orientation = orientation;
        [self setupViews];
    }
    return self;
}

- (void)setupViews {
    // Create mute button
    self.muteButton = [NSButton buttonWithImage:[self speakerIcon]
                                         target:self
                                         action:@selector(muteButtonClicked:)];
    self.muteButton.bezelStyle = NSBezelStyleTexturedRounded;
    self.muteButton.bordered = NO;
    self.muteButton.translatesAutoresizingMaskIntoConstraints = NO;

    // Create slider
    self.slider = [[PlaybackControlsSlider alloc] init];
    self.slider.accessibilityLabel = @(slider::kLabel);
    VolumeMemory *memory = _memory;
    __weak VolumeSliderView *weakSelf = self;
    self.slider.dragBegan = ^{ memory->dragBegan(); };
    self.slider.dragEnded = ^{
        // The view may have gone during the drag. The memory has to hear again all the same.
        if (VolumeSliderView *view = weakSelf) {
            view->_model.endDrag(*memory);
        } else {
            memory->dragEnded(jl::playback_controls::kSilentDb);
        }
    };
    self.slider.minValue = 0;
    self.slider.maxValue = 100;
    self.slider.doubleValue = _model.slider();
    self.slider.target = self;
    self.slider.action = @selector(sliderChanged:);
    self.slider.continuous = YES;
    self.slider.translatesAutoresizingMaskIntoConstraints = NO;

    if (self.orientation == VolumeSliderOrientationVertical) {
        self.slider.sliderType = NSSliderTypeLinear;
        self.slider.vertical = YES;
    }

    // The stepper, hidden until the output uses custom volume. Each click is
    // one unit; the buttons don't repeat while held.
    self.stepDownButton = [self stepButtonWithSymbol:@"minus" label:@(stepper::kDownLabel) direction:-1];
    self.stepUpButton = [self stepButtonWithSymbol:@"plus" label:@(stepper::kUpLabel) direction:1];

    self.stepValueLabel = [NSTextField labelWithString:@""];
    self.stepValueLabel.font = [NSFont monospacedDigitSystemFontOfSize:stepper::kTextSize weight:NSFontWeightRegular];
    self.stepValueLabel.alignment = NSTextAlignmentCenter;
    self.stepValueLabel.lineBreakMode = NSLineBreakByClipping;
    self.stepValueLabel.usesSingleLineMode = YES;
    self.stepValueLabel.toolTip = @(stepper::kValueLabel);
    self.stepValueLabel.accessibilityLabel = @(stepper::kValueLabel);
    self.stepValueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.stepValueLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                                  forOrientation:NSLayoutConstraintOrientationHorizontal];

    [self addSubview:self.muteButton];
    [self addSubview:self.slider];
    [self addSubview:self.stepDownButton];
    [self addSubview:self.stepValueLabel];
    [self addSubview:self.stepUpButton];

    for (NSButton *button in @[ self.stepDownButton, self.stepUpButton ]) {
        [NSLayoutConstraint activateConstraints:@[
            [button.widthAnchor constraintEqualToConstant:stepper::kButtonWidth],
            [button.heightAnchor constraintEqualToConstant:stepper::kButtonHeight],
        ]];
    }

    [self setupConstraints];
    [self updateSlider];
}

- (NSButton *)stepButtonWithSymbol:(NSString *)symbol label:(NSString *)label direction:(NSInteger)direction {
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:stepper::kTextSize weight:NSFontWeightSemibold];
    NSImage *image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
                      imageWithSymbolConfiguration:config];
    NSButton *button = [NSButton buttonWithImage:image target:self action:@selector(stepButtonClicked:)];
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.tag = direction;
    button.toolTip = label;
    button.accessibilityLabel = label;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    return button;
}

- (void)updateVisibility {
    const BOOL stepped = self.stepped;
    self.slider.hidden = stepped;
    const BOOL mutes = !stepped || (self.orientation == VolumeSliderOrientationHorizontal &&
                                    stepper::showsMute(_model.display(), NSWidth(self.bounds)));
    self.muteButton.hidden = !mutes;
    _stepsLeading.constant = mutes ? stepper::kMuteWidth : 0;
    self.stepDownButton.hidden = !stepped;
    self.stepValueLabel.hidden = !stepped;
    self.stepUpButton.hidden = !stepped;
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self updateVisibility];
}

- (void)setupConstraints {
    _stepsLeading = nil;
    if (self.orientation == VolumeSliderOrientationHorizontal) {
        _stepsLeading = [self.stepDownButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor];
        [NSLayoutConstraint activateConstraints:@[
            // Mute button on the left
            [self.muteButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [self.muteButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.muteButton.widthAnchor constraintEqualToConstant:slider::kMuteSize],
            [self.muteButton.heightAnchor constraintEqualToConstant:slider::kMuteSize],

            // Slider fills the rest
            [self.slider.leadingAnchor constraintEqualToAnchor:self.muteButton.trailingAnchor constant:slider::kGap],
            [self.slider.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [self.slider.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],

            // Stepper: "-" at the leading edge or after the mute button, "+" at the trailing, the value between
            _stepsLeading,
            [self.stepDownButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.stepUpButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [self.stepUpButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.stepValueLabel.leadingAnchor constraintEqualToAnchor:self.stepDownButton.trailingAnchor
                                                              constant:stepper::kGap],
            [self.stepValueLabel.trailingAnchor constraintEqualToAnchor:self.stepUpButton.leadingAnchor
                                                               constant:-stepper::kGap],
            [self.stepValueLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            // Mute button at the bottom
            [self.muteButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [self.muteButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [self.muteButton.widthAnchor constraintEqualToConstant:slider::kMuteSize],
            [self.muteButton.heightAnchor constraintEqualToConstant:slider::kMuteSize],

            // Slider fills the rest above
            [self.slider.topAnchor constraintEqualToAnchor:self.topAnchor],
            [self.slider.bottomAnchor constraintEqualToAnchor:self.muteButton.topAnchor constant:-slider::kGap],
            [self.slider.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],

            // Stepper: "+" at the top, "-" at the bottom, the value between
            [self.stepUpButton.topAnchor constraintEqualToAnchor:self.topAnchor],
            [self.stepUpButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [self.stepDownButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [self.stepDownButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [self.stepValueLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [self.stepValueLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [self.stepValueLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
    }
}

#pragma mark - Model

- (float)volumeDB {
    return _model.display().db;
}

- (BOOL)stepped {
    return _model.display().stepped;
}

- (NSImage *)speakerIcon {
    return [NSImage imageWithSystemSymbolName:@(speakerSymbol(_model.speaker())) accessibilityDescription:nil];
}

- (void)updateMuteButton {
    self.muteButton.image = [self speakerIcon];
    self.muteButton.toolTip = @(_model.muteLabel());
    self.muteButton.accessibilityLabel = @(_model.muteLabel());
    [self updateVisibility];
}

- (NSColor *)fillColor {
    return self.slider.trackFillColor;
}

- (void)setFillColor:(NSColor *)fillColor {
    self.slider.trackFillColor = fillColor;
}

- (void)updateSlider {
    self.slider.doubleValue = _model.slider();
    NSString *volume = @(_model.tooltip().c_str());
    self.slider.toolTip = volume;
    self.slider.accessibilityValueDescription = volume;
    [self updateMuteButton];
}

#pragma mark - Actions

// The view is up to date before the delegate hears of a change: it may set the volume or the steps at once.
- (void)sliderChanged:(id)sender {
    const float db = _model.drag(self.slider.doubleValue);
    [self updateSlider];
    [self.delegate volumeSliderView:self didChangeVolume:db];
}

- (void)muteButtonClicked:(id)sender {
    if (self.stepped) {
        if ([self.delegate respondsToSelector:@selector(volumeSliderViewDidToggleDeviceMute:)]) {
            [self.delegate volumeSliderViewDidToggleDeviceMute:self];
        }
        return;
    }
    const float db = _model.toggleMute(*_memory);
    [self updateSlider];
    [self.delegate volumeSliderView:self didChangeVolume:db];
}

- (void)stepButtonClicked:(NSButton *)sender {
    if ([self.delegate respondsToSelector:@selector(volumeSliderView:didStepVolume:)]) {
        [self.delegate volumeSliderView:self didStepVolume:(int)sender.tag];
    }
}

- (void)scrollWheel:(NSEvent *)event {
    if (![self takeWheel:event]) [super scrollWheel:event];
}

- (BOOL)takeWheel:(NSEvent *)event {
    if (![self.delegate respondsToSelector:@selector(volumeSliderView:didTurnWheel:)]) return NO;
    if ([self.delegate respondsToSelector:@selector(volumeSliderViewTakesWheel:)] && ![self.delegate volumeSliderViewTakesWheel:self]) return NO;
    const CGFloat dy = event.scrollingDeltaY;
    const int direction = _wheel.take({.dx = event.scrollingDeltaX,
                                       .dy = event.isDirectionInvertedFromDevice ? -dy : dy,
                                       .precise = static_cast<bool>(event.hasPreciseScrollingDeltas),
                                       .momentum = event.momentumPhase != NSEventPhaseNone},
                                      event.timestamp);
    if (direction != 0) [self.delegate volumeSliderView:self didTurnWheel:direction];
    return YES;
}

#pragma mark - External Update

- (void)setVolumeDB:(float)volumeDB {
    _model.setDb(volumeDB);
    [self updateSlider];
}

- (void)setStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp
          deviceMuted:(nullable NSNumber *)deviceMuted {
    _model.setSteps(value, canStepDown, canStepUp, deviceMuted ? std::optional<bool>(deviceMuted.boolValue) : std::nullopt);
    self.stepValueLabel.stringValue = [NSString stringWithFormat:@"%d", value];
    self.stepDownButton.enabled = canStepDown;
    self.stepUpButton.enabled = canStepUp;
    [self updateMuteButton];
}

- (void)setOrientation:(VolumeSliderOrientation)orientation {
    if (_orientation != orientation) {
        _orientation = orientation;

        // Remove old constraints and re-setup
        for (NSLayoutConstraint *constraint in self.constraints.copy) {
            [self removeConstraint:constraint];
        }

        self.slider.vertical = (orientation == VolumeSliderOrientationVertical);
        [self setupConstraints];
        [self updateVisibility];
        [self setNeedsLayout:YES];
    }
}

@end
