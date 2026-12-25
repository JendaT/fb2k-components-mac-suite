//
//  LastFmEndpoint.h
//  foo_jl_scrobble_mac
//
//  A server that speaks the Last.fm 2.0 protocol: Last.fm itself, or one
//  running GNU FM (Libre.fm)
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LastFmEndpoint : NSObject
@property (nonatomic, copy, readonly) NSString *apiURL;
@property (nonatomic, copy, readonly) NSString *authURL;
@property (nonatomic, copy, readonly) NSString *apiKey;
@property (nonatomic, copy, readonly) NSString *apiSecret;
/// Keychain accounts are "<prefix>_session" and "<prefix>_username"
@property (nonatomic, copy, readonly) NSString *keychainPrefix;
@property (nonatomic, readonly) BOOL isLastFm;

+ (instancetype)lastFm;

/// GNU FM accepts any 32-character key, so it never gets our Last.fm key
+ (instancetype)gnuFmAtServer:(NSString *)server keychainPrefix:(NSString *)prefix;
@end

NS_ASSUME_NONNULL_END
