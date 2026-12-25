//
//  WaveformSeekbarController.h
//  foo_wave_seekbar_mac
//
//  View controller for the waveform seekbar UI element: the panel around
//  core's SeekbarHost, which has the track and decides what happens
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "WaveformSeekbarView.h"

NS_ASSUME_NONNULL_BEGIN

@interface WaveformSeekbarController : NSViewController <WaveformSeekbarViewDelegate>

@property (nonatomic, readonly) WaveformSeekbarView *waveformView;

// The layout parameters foobar2000 passes (JL Shell's jl_host and jl_slot,
// core's Host.h), parsed once; nil or anything else is classic.
// -init is classic.
- (instancetype)initWithParameters:(nullable NSDictionary *)parameters;

@end

NS_ASSUME_NONNULL_END
