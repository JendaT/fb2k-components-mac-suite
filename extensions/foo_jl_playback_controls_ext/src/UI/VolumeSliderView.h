//
//  VolumeSliderView.h
//  foo_jl_playback_controls_ext
//
//  Volume control: a dB slider with a mute button or, for an output with
//  foobar2000's custom volume (a UPnP renderer, for one), "-", the device's
//  value and "+" in the same width, with a mute button before them if there
//  is room. See core/playback_controls/StepVolume.h.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/VolumeMemory.h"

NS_ASSUME_NONNULL_BEGIN

@class VolumeSliderView;

typedef NS_ENUM(NSInteger, VolumeSliderOrientation) {
    VolumeSliderOrientationHorizontal = 0,
    VolumeSliderOrientationVertical = 1
};

@protocol VolumeSliderViewDelegate <NSObject>
@optional
- (void)volumeSliderView:(VolumeSliderView *)view didChangeVolume:(float)volumeDB;
// direction is +1 for "+", -1 for "-": one unit of the device's volume.
- (void)volumeSliderView:(VolumeSliderView *)view didStepVolume:(int)direction;
// The mouse wheel or two fingers over the control: +1 louder, -1 quieter.
- (void)volumeSliderView:(VolumeSliderView *)view didTurnWheel:(int)direction;
// Without it, YES
- (BOOL)volumeSliderViewTakesWheel:(VolumeSliderView *)view;
// The mute button beside the steps
- (void)volumeSliderViewDidToggleDeviceMute:(VolumeSliderView *)view;
@end

@interface VolumeSliderView : NSView

@property (nonatomic, weak, nullable) id<VolumeSliderViewDelegate> delegate;
@property (nonatomic, assign) VolumeSliderOrientation orientation;
// Left of the knob; nil for the system's accent
@property (nonatomic, strong, nullable) NSColor *fillColor;

// Volume in dB (0 = max, -100 = mute)
@property (nonatomic, assign, readonly) float volumeDB;

// YES while it shows "-" value "+" in place of the slider
@property (nonatomic, assign, readonly) BOOL stepped;

// Set volume (updates slider position) and shows the slider
- (void)setVolumeDB:(float)volumeDB;

// For a view that stands in for this one. NO: the event is for the host.
- (BOOL)takeWheel:(NSEvent *)event;

// Shows "-" value "+" in place of the slider. deviceMuted is a BOOL, or nil if the device can't tell.
- (void)setStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp
          deviceMuted:(nullable NSNumber *)deviceMuted;

// The memory has to outlive the view
- (instancetype)initWithOrientation:(VolumeSliderOrientation)orientation
                             memory:(jl::playback_controls::VolumeMemory &)memory NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
