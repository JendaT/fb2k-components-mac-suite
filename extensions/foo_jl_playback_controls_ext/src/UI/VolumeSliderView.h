//
//  VolumeSliderView.h
//  foo_jl_playback_controls_ext
//
//  Volume control: a dB slider with a mute button or, for an output with
//  foobar2000's custom volume (a UPnP renderer, for one), "-", the device's
//  value and "+" in the same width. See Core/StepVolume.h.
//

#pragma once

#import <Cocoa/Cocoa.h>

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
@end

@interface VolumeSliderView : NSView

@property (nonatomic, weak, nullable) id<VolumeSliderViewDelegate> delegate;
@property (nonatomic, assign) VolumeSliderOrientation orientation;

// Volume in dB (0 = max, -100 = mute)
@property (nonatomic, assign, readonly) float volumeDB;

// Fill of the slider's played part; nil uses the system accent colour
@property (nonatomic, strong, nullable) NSColor *fillColor;

// YES while it shows "-" value "+" in place of the slider
@property (nonatomic, assign, readonly) BOOL stepped;

// Set volume (updates slider position) and shows the slider
- (void)setVolumeDB:(float)volumeDB;

// Shows "-" value "+" in place of the slider and the mute button
- (void)setStepVolume:(int)value canStepDown:(BOOL)canStepDown canStepUp:(BOOL)canStepUp;

// Initialize with orientation
- (instancetype)initWithOrientation:(VolumeSliderOrientation)orientation;

@end

NS_ASSUME_NONNULL_END
