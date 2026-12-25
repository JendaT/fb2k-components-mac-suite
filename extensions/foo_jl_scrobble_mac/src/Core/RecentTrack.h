//
//  RecentTrack.h
//  foo_jl_scrobble_mac
//
//  A recent play of the core for the widget, with Foundation types
//

#pragma once

#import <Foundation/Foundation.h>

#include "scrobble/RecentPlay.h"

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleTrack;

@interface RecentTrack : NSObject

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy, nullable) NSString *albumName;
@property (nonatomic, copy, nullable) NSURL *imageURL;
@property (nonatomic, copy, nullable) NSURL *lastfmURL;
@property (nonatomic, strong, nullable) NSDate *scrobbleDate;
@property (nonatomic, assign) BOOL isNowPlaying;

+ (instancetype)trackWithPlay:(const jl::scrobble::RecentPlay &)play;

/// Create a synthetic now-playing entry from local playback data
+ (instancetype)trackFromScrobbleTrack:(ScrobbleTrack *)scrobbleTrack;

/// Human-readable relative time string (e.g., "now", "2m ago", "1h ago", "3d ago")
- (NSString *)relativeTimeString;

@end

NS_ASSUME_NONNULL_END
