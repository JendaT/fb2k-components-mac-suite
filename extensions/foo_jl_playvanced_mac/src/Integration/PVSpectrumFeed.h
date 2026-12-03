//
//  PVSpectrumFeed.h
//  foo_jl_playvanced_mac
//
//  Shared tap on foobar2000's visualisation_stream for the bar's spectrum.
//  Main thread only. Shut down from initquit::on_quit; never touches the SDK after.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const PVSpectrumPlayingDidChangeNotification;
extern NSNotificationName const PVSpectrumEnabledDidChangeNotification;
extern NSNotificationName const PVSpectrumOpacityDidChangeNotification;

@interface PVSpectrumFeed : NSObject

+ (PVSpectrumFeed *)shared;
// Release the SDK stream and play callback; idempotent. Call from on_quit.
+ (void)shutdownShared;
+ (BOOL)isShutDown;

// Persisted "Show Spectrum" preference (default NO).
+ (BOOL)spectrumEnabled;
+ (void)setSpectrumEnabled:(BOOL)enabled;

// Persisted spectrum opacity, percent 10-100 (default 65).
+ (NSInteger)spectrumOpacity;
+ (void)setSpectrumOpacity:(NSInteger)percent;

// Playing and not paused.
@property (readonly) BOOL playing;

// Writes the newest 512 mono samples (what 512 samples at 44.1 kHz cover), resampled
// if the output rate differs. NO when no data is available (out is untouched).
- (BOOL)copyWindow:(float *)out512;

// Drops the SDK stream (re-created on the next copyWindow). Used when the spectrum is off.
- (void)releaseStream;

@end

NS_ASSUME_NONNULL_END
