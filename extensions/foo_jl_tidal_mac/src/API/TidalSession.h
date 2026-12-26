//
//  TidalSession.h
//  foo_jl_tidal_mac
//
//  OAuth token container for Tidal authentication: tidal/Session.h for
//  Objective-C
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalConstants.h"
#include "tidal/Session.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalSession : NSObject

@property (nonatomic, readonly) const jl::tidal::Session &core;

/// Access token for API requests
@property (nonatomic, copy, readonly) NSString *accessToken;

/// Refresh token for obtaining new access tokens
@property (nonatomic, copy, readonly) NSString *refreshToken;

/// Token expiry date
@property (nonatomic, strong, readonly) NSDate *expiryDate;

/// User ID (if available)
@property (nonatomic, copy, readonly, nullable) NSString *userId;

/// Username (if available). For accounts created with an email address Tidal
/// commonly reports the email here, so this may equal `email`.
@property (nonatomic, copy, readonly, nullable) NSString *username;

/// Email address (if the token response provided one)
@property (nonatomic, copy, readonly, nullable) NSString *email;

/// Country code for content availability
@property (nonatomic, copy, readonly, nullable) NSString *countryCode;

/// OAuth client that issued the tokens. Refresh must use the same client.
/// Every initializer without a `clientKind:` argument means DeviceCode.
@property (nonatomic, readonly) JLTidalClientKind clientKind;

/// Initialize with tokens from OAuth response
- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn;

/// Initialize with all fields (email defaults to nil)
- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn
                             userId:(nullable NSString *)userId
                           username:(nullable NSString *)username
                        countryCode:(nullable NSString *)countryCode;

/// Initialize with all fields including the email address (client kind
/// DeviceCode)
- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn
                             userId:(nullable NSString *)userId
                           username:(nullable NSString *)username
                              email:(nullable NSString *)email
                        countryCode:(nullable NSString *)countryCode;

/// Initialize with all fields and the client kind
- (instancetype)initWithAccessToken:(NSString *)accessToken
                       refreshToken:(NSString *)refreshToken
                          expiresIn:(NSTimeInterval)expiresIn
                             userId:(nullable NSString *)userId
                           username:(nullable NSString *)username
                              email:(nullable NSString *)email
                        countryCode:(nullable NSString *)countryCode
                         clientKind:(JLTidalClientKind)clientKind;

- (instancetype)initWithCore:(jl::tidal::Session)core NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

/// Check if access token has expired or will expire soon
@property (nonatomic, readonly, getter=isExpired) BOOL expired;

/// Check if access token needs refresh (includes buffer time)
@property (nonatomic, readonly) BOOL needsRefresh;

/// Check if session is valid (has tokens and not expired)
@property (nonatomic, readonly, getter=isValid) BOOL valid;

/// Create updated session with new access token (keeps the client kind)
- (JLTidalSession *)sessionByUpdatingAccessToken:(NSString *)newAccessToken
                                       expiresIn:(NSTimeInterval)expiresIn;

/// Copy with userId and countryCode filled in where this session has none
/// (the PKCE exchange falls back to GET /v1/sessions for them).
- (JLTidalSession *)sessionByFillingUserId:(nullable NSString *)userId
                               countryCode:(nullable NSString *)countryCode;

@end

NS_ASSUME_NONNULL_END
