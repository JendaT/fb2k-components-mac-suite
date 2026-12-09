//
//  SpectrogramController.h
//  foo_jl_spectrogram_mac
//
//  NSViewController hosting the spectrogram view; drives the display timer
//  and turns elapsed stream time into new columns.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SpectrogramView.h"

NS_ASSUME_NONNULL_BEGIN

@interface SpectrogramController : NSViewController <SpectrogramViewDelegate>

// The layout parameters foobar2000 passes at instantiate (Core/ShellHostParams.h):
// JL Shell's jl_host and jl_slot. nil, or no jl_host=shell, is a classic panel,
// as is -init (the full-screen window's controller).
- (instancetype)initWithParameters:(nullable NSDictionary *)parameters;
- (instancetype)init;

@property (nonatomic, readonly) SpectrogramView *spectrogramView;

@end

NS_ASSUME_NONNULL_END
