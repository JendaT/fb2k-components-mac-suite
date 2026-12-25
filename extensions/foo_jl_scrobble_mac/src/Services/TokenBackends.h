//
//  TokenBackends.h
//  foo_jl_scrobble_mac
//
//  Services that sign in with a pasted token or password
//

#pragma once

#import <Foundation/Foundation.h>
#import "ScrobbleBackend.h"

NS_ASSUME_NONNULL_BEGIN

/// username: account name when the server gave one.
/// errorMessage: nil when connected. unverified: saved, but the server didn't
/// confirm the token; the first scrobble will.
@interface ScrobbleSignInResult : NSObject
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, copy, nullable) NSString *errorMessage;
@property (nonatomic) BOOL unverified;
/// The service's permanent name for the account; the username may change
@property (nonatomic, copy, nullable) NSString *accountId;
/// Replaces the server the user typed, when the service looks it up
@property (nonatomic, copy, nullable) NSString *server;
@end

typedef void (^ScrobbleSignInCompletion)(ScrobbleSignInResult *result);

@protocol ScrobbleTokenBackend <ScrobbleBackend>
/// Address and credentials of the connected account
@property (nonatomic, copy, nullable) NSString *server;
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, copy, nullable) NSString *secret;
@property (nonatomic, copy, nullable) NSString *accountId;
/// Check credentials without changing the properties above
- (void)checkServer:(nullable NSString *)server
           username:(nullable NSString *)username
             secret:(NSString *)secret
         completion:(ScrobbleSignInCompletion)completion;
@end

@interface ListenBrainzBackend : NSObject <ScrobbleTokenBackend>
/// maxBatch above 1 only for servers known to read the whole batch: Rocksky
/// skips batches and Maloja stops at the first duplicate
- (instancetype)initWithMaxBatch:(NSUInteger)maxBatch clientVersion:(NSString *)version;
@end

/// teal.fm. `secret` is an app password; `username` is the handle.
@interface AtProtoBackend : NSObject <ScrobbleTokenBackend>
- (instancetype)initWithClientVersion:(NSString *)version;
@end

@interface PleromaBackend : NSObject <ScrobbleTokenBackend>
@end

NS_ASSUME_NONNULL_END
