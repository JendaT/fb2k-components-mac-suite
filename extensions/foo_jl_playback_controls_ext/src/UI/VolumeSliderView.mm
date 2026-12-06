//
//  VolumeSliderView.mm
//  foo_jl_playback_controls_ext
//
//  Volume slider implementation
//

#import "VolumeSliderView.h"
#include "../Core/StepVolume.h"

namespace stepper = playback_controls_volume::stepper;

@interface VolumeSliderView ()

@property (nonatomic, strong) NSSlider *slider;
@property (nonatomic, strong) NSButton *muteButton;
@property (nonatomic, strong) NSButton *stepDownButton;
@property (nonatomic, strong) NSButton *stepUpButton;
@property (nonatomic, strong) NSTextField *stepValueLabel;
@property (nonatomic, assign, readwrite) BOOL stepped;
@property (nonatomic, assign, readwrite) float volumeDB;
@property (nonatomic, assign) float previousVolumeDB;
@property (nonatomic, assign) BOOL isMuted;

@end

@implementation VolumeSliderView

- (instancetype)initWithOrientation:(VolumeSliderOrientation)orientation {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _orientation = orientation;
        _volumeDB = 0.0f;
        _previousVolumeDB = 0.0f;
        _isMuted = NO;

        [self setupViews];
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    return [self initWithOrientation:VolumeSliderOrientationHorizontal];
}

- (void)setupViews {
    // Create mute button
    self.muteButton = [NSButton buttonWithImage:[self volumeIconForDB:self.volumeDB]
                                         target:self
                                         action:@selector(muteButtonClicked:)];
    self.muteButton.bezelStyle = NSBezelStyleTexturedRounded;
    self.muteButton.bordered = NO;
    self.muteButton.translatesAutoresizingMaskIntoConstraints = NO;

    // Create slider
    self.slider = [[NSSlider alloc] init];
    self.slider.minValue = 0;
    self.slider.maxValue = 100;
    self.slider.doubleValue = [self sliderValueFromDB:self.volumeDB];
    self.slider.target = self;
    self.slider.action = @selector(sliderChanged:);
    self.slider.continuous = YES;
    // Small knob sits better next to the 11pt track info and the icon buttons
    self.slider.controlSize = NSControlSizeSmall;
    self.slider.translatesAutoresizingMaskIntoConstraints = NO;

    if (self.orientation == VolumeSliderOrientationVertical) {
        self.slider.sliderType = NSSliderTypeLinear;
        self.slider.vertical = YES;
    }

    // The stepper, hidden until the output uses custom volume. Each click is
    // one unit; the buttons don't repeat while held.
    self.stepDownButton = [self stepButtonWithSymbol:@"minus" label:@"Volume Down" direction:-1];
    self.stepUpButton = [self stepButtonWithSymbol:@"plus" label:@"Volume Up" direction:1];

    self.stepValueLabel = [NSTextField labelWithString:@""];
    self.stepValueLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    self.stepValueLabel.alignment = NSTextAlignmentCenter;
    self.stepValueLabel.lineBreakMode = NSLineBreakByClipping;
    self.stepValueLabel.usesSingleLineMode = YES;
    self.stepValueLabel.toolTip = @"Output device volume";
    self.stepValueLabel.accessibilityLabel = @"Output device volume";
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
    [self showStepper:NO];
}

- (NSButton *)stepButtonWithSymbol:(NSString *)symbol label:(NSString *)label direction:(NSInteger)direction {
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightSemibold];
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

- (void)showStepper:(BOOL)stepped {
    self.stepped = stepped;
    self.slider.hidden = stepped;
    self.muteButton.hidden = stepped;
    self.stepDownButton.hidden = !stepped;
    self.stepValueLabel.hidden = !stepped;
    self.stepUpButton.hidden = !stepped;
}

- (void)setupConstraints {
    if (self.orientation == VolumeSliderOrientationHorizontal) {
        [NSLayoutConstraint activateConstraints:@[
            // Mute button on the left
            [self.muteButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [self.muteButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.muteButton.widthAnchor constraintEqualToConstant:20],
            [self.muteButton.heightAnchor constraintEqualToConstant:20],

            // Slider fills the rest
            [self.slider.leadingAnchor constraintEqualToAnchor:self.muteButton.trailingAnchor constant:6],
            [self.slider.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [self.slider.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],

            // Stepper: "-" at the leading edge, "+" at the trailing, the value between
            [self.stepDownButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [self.stepDownButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.stepUpButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [self.stepUpButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            // Centred and bounded, never stretched: the classic view lets the
            // volume fill its row, and a stretched label's hugging (hidden or
            // not) would hold the whole panel at its narrowest.
            [self.stepValueLabel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [self.stepValueLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.stepDownButton.trailingAnchor
                                                                           constant:stepper::kGap],
            [self.stepValueLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.stepUpButton.leadingAnchor
                                                                         constant:-stepper::kGap],
            [self.stepValueLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
    } else {
        [NSLayoutConstraint activateConstraints:@[
            // Mute button at the bottom
            [self.muteButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [self.muteButton.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [self.muteButton.widthAnchor constraintEqualToConstant:20],
            [self.muteButton.heightAnchor constraintEqualToConstant:20],

            // Slider fills the rest above
            [self.slider.topAnchor constraintEqualToAnchor:self.topAnchor],
            [self.slider.bottomAnchor constraintEqualToAnchor:self.muteButton.topAnchor constant:-4],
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

- (void)setFillColor:(NSColor *)fillColor {
    _fillColor = fillColor;
    self.slider.trackFillColor = fillColor;  // nil = system accent
}

#pragma mark - Volume Conversion

// foobar2000 volume: 0 dB = max, -100 dB = mute.
// The slider follows a cubic amplitude curve (gain = position^3, so
// dB = 60 * log10(position)), which matches how loud things sound:
// 75% = -7.5 dB, 50% = -18 dB, 25% = -36 dB, 10% = -60 dB.
// A linear dB scale put everything below about 40% out of earshot.
static const double kCurveDB = 60.0;

- (double)sliderValueFromDB:(float)db {
    if (db <= -100) return 0;
    if (db >= 0) return 100;
    return 100.0 * pow(10.0, db / kCurveDB);
}

- (float)dbFromSliderValue:(double)value {
    if (value <= 0) return -100.0f;
    if (value >= 100) return 0.0f;
    return (float)fmax(-100.0, kCurveDB * log10(value / 100.0));
}

#pragma mark - Icon Selection

- (NSImage *)volumeIconForDB:(float)db {
    NSString *symbolName;

    if (db <= -100 || self.isMuted) {
        symbolName = @"speaker.slash.fill";
    } else if (db < -50) {
        symbolName = @"speaker.fill";
    } else if (db < -20) {
        symbolName = @"speaker.wave.1.fill";
    } else if (db < -5) {
        symbolName = @"speaker.wave.2.fill";
    } else {
        symbolName = @"speaker.wave.3.fill";
    }

    return [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil];
}

#pragma mark - Actions

- (void)sliderChanged:(id)sender {
    float newDB = [self dbFromSliderValue:self.slider.doubleValue];
    self.volumeDB = newDB;
    self.isMuted = (newDB <= -100);

    [self updateMuteButtonIcon];
    [self.delegate volumeSliderView:self didChangeVolume:newDB];
}

- (void)muteButtonClicked:(id)sender {
    if (self.isMuted) {
        // Unmute - restore previous volume
        self.isMuted = NO;
        self.volumeDB = self.previousVolumeDB;
        self.slider.doubleValue = [self sliderValueFromDB:self.volumeDB];
        [self.delegate volumeSliderView:self didChangeVolume:self.volumeDB];
    } else {
        // Mute - save current volume and set to -100
        self.previousVolumeDB = self.volumeDB;
        self.isMuted = YES;
        self.volumeDB = -100.0f;
        self.slider.doubleValue = 0;
        [self.delegate volumeSliderView:self didChangeVolume:-100.0f];
    }

    [self updateMuteButtonIcon];
}

- (void)stepButtonClicked:(NSButton *)sender {
    if ([self.delegate respondsToSelector:@selector(volumeSliderView:didStepVolume:)]) {
        [self.delegate volumeSliderView:self didStepVolume:(int)sender.tag];
    }
}

- (void)updateMuteButtonIcon {
    self.muteButton.image = [self volumeIconForDB:self.isMuted ? -100 : self.volumeDB];
    self.slider.toolTip = self.isMuted ? @"Muted" : [NSString stringWithFormat:@"%.1f dB", self.volumeDB];
}

#pragma mark - External Update

- (void)setVolumeDB:(float)volumeDB {
    _volumeDB = volumeDB;
    _isMuted = (volumeDB <= -100);

    self.slider.doubleValue = [self sliderValueFromDB:volumeDB];
    [self updateMuteButtonIcon];
    if (self.stepped) [self showStepper:NO];
}

- (void)setStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp {
    self.stepValueLabel.stringValue = [NSString stringWithFormat:@"%d", value];
    self.stepDownButton.enabled = canStepDown;
    self.stepUpButton.enabled = canStepUp;
    if (!self.stepped) [self showStepper:YES];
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
        [self setNeedsLayout:YES];
    }
}

#pragma mark - Tooltip

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag
             point:(NSPoint)point userData:(void *)userData {
    if (self.isMuted) {
        return @"Muted";
    }
    return [NSString stringWithFormat:@"%.1f dB", self.volumeDB];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];

    if (self.window) {
        [self updateMuteButtonIcon];
    }
}

@end
