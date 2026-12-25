//
//  SpectrumController.h
//  foo_jl_spectrum_mac
//
//  NSViewController hosting the spectrum view; drives the display timer.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SpectrumView.h"

NS_ASSUME_NONNULL_BEGIN

@interface SpectrumController : NSViewController <SpectrumViewDelegate>

// The layout parameters foobar2000 passes at instantiate (core/spectrum/HostPresentation.h):
// JL Shell's jl_host and jl_slot. nil, or no jl_host=shell, is a classic panel,
// as is -init (the full-screen window's controller).
- (instancetype)initWithParameters:(nullable NSDictionary *)parameters;
- (instancetype)init;

@property (nonatomic, readonly) SpectrumView *spectrumView;

@end

NS_ASSUME_NONNULL_END
