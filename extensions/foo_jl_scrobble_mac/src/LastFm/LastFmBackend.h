//
//  LastFmBackend.h
//  foo_jl_scrobble_mac
//
//  Submits to Last.fm and GNU FM servers
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Services/ScrobbleBackend.h"

NS_ASSUME_NONNULL_BEGIN

@class LastFmAuth;

@interface LastFmBackend : NSObject <ScrobbleBackend>
- (instancetype)initWithAuth:(LastFmAuth *)auth;
@property (nonatomic, strong) LastFmAuth *auth;
@end

NS_ASSUME_NONNULL_END
