//
//  KeychainHelper.h
//  foo_jl_tidal_mac
//
//  Secure storage for Tidal OAuth tokens using macOS Keychain.
//
//  Two-tier storage by design: only the actual secrets (access and refresh
//  tokens) live in the Keychain; non-secret metadata (token expiry, userId,
//  username, countryCode) is stored in NSUserDefaults. This keeps frequent
//  reads of non-sensitive values from touching the Keychain while the
//  tokens stay protected (kSecAttrAccessibleWhenUnlocked).
//

#pragma once

#import <Foundation/Foundation.h>
#import "../API/TidalConstants.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalKeychainHelper : NSObject

#pragma mark - Token Storage

/// Store access token securely in Keychain
+ (BOOL)storeAccessToken:(NSString *)token;

/// Retrieve access token from Keychain
+ (nullable NSString *)loadAccessToken;

/// Store the refresh token together with the client that issued it, as one
/// Keychain value (see +encodedRefreshValueForToken:clientKind:). Writes
/// update the existing item in place and add one only when none exists, so
/// a failed write leaves the previous value intact.
+ (BOOL)storeRefreshToken:(NSString *)token clientKind:(JLTidalClientKind)clientKind;

/// Retrieve the refresh token from Keychain (either storage format).
+ (nullable NSString *)loadRefreshToken;

/// Retrieve the refresh token and the client that issued it. A value
/// stored before the browser sign-in existed loads as DeviceCode.
+ (nullable NSString *)loadRefreshTokenWithClientKind:(JLTidalClientKind *)outClientKind;

/// Delete all stored tokens (for logout). The client kind lives in the
/// refresh-token item, so it goes with it.
+ (BOOL)deleteAllTokens;

#pragma mark - Refresh value format (pure, no Keychain access)

/// JSON {"rt": token, "kind": "pkce"|"device"}.
+ (NSString *)encodedRefreshValueForToken:(NSString *)token
                               clientKind:(JLTidalClientKind)clientKind;

/// Inverse of the above. A value that is not that JSON object is a legacy
/// plain refresh token: returned as is, with kind DeviceCode. Nil or empty
/// input, or JSON without a usable "rt", returns nil.
+ (nullable NSString *)decodeRefreshValue:(nullable NSString *)value
                               clientKind:(JLTidalClientKind *)outClientKind;

#pragma mark - Token Expiry

/// Store token expiry timestamp
+ (void)storeTokenExpiry:(NSDate *)expiryDate;

/// Retrieve token expiry timestamp
+ (nullable NSDate *)loadTokenExpiry;

/// Check if access token is expired (with buffer for refresh)
+ (BOOL)isAccessTokenExpired;

/// Check if any tokens are stored
+ (BOOL)hasStoredCredentials;

#pragma mark - User Profile

/// Store user profile info (userId, username, email, countryCode)
+ (void)storeUserId:(nullable NSString *)userId;
+ (void)storeUsername:(nullable NSString *)username;
+ (void)storeEmail:(nullable NSString *)email;
+ (void)storeCountryCode:(nullable NSString *)countryCode;

/// Retrieve user profile info
+ (nullable NSString *)loadUserId;
+ (nullable NSString *)loadUsername;
+ (nullable NSString *)loadEmail;
+ (nullable NSString *)loadCountryCode;

@end

NS_ASSUME_NONNULL_END
