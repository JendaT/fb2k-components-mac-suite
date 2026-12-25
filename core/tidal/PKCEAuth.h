//
//  PKCEAuth.h
//  foo_jl_tidal_mac
//
//  Pure pieces of the browser sign-in (OAuth Authorization Code + PKCE, the
//  Android app's client as python-tidal's login_pkce uses it): verifier,
//  challenge, client unique key, authorize URL, token-request form fields
//  and the parser for the address the user pastes back. Foundation-only,
//  no network, unit-tested standalone (Tests/PKCEAuthTests.mm).
//
//  Protocol verified against python-tidal main tidalapi/session.py,
//  2026-11-19.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../API/TidalConstants.h"

NS_ASSUME_NONNULL_BEGIN

/// How long a started browser sign-in stays usable. TIDAL's codes expire
/// much sooner; this only bounds how long the verifier is kept.
static const NSTimeInterval kTidalPKCEMaxPendingAge = 600.0;  // 10 minutes

/// The secrets of one browser sign-in attempt. Held in memory only, from
/// "Sign in with browser" until the exchange or a cancel; never logged.
@interface JLTidalPKCEState : NSObject
@property (nonatomic, copy, readonly) NSString *codeVerifier;
@property (nonatomic, copy, readonly) NSString *codeChallenge;
@property (nonatomic, copy, readonly) NSString *clientUniqueKey;
@property (nonatomic, strong, readonly) NSDate *createdAt;

- (instancetype)initWithCodeVerifier:(NSString *)codeVerifier
                     clientUniqueKey:(NSString *)clientUniqueKey
                           createdAt:(NSDate *)createdAt NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// A new random verifier and unique key, created now. Nil only when the
/// system random generator fails.
+ (nullable instancetype)freshState;
@end

/// Outcome of parsing the pasted address.
typedef NS_ENUM(NSInteger, JLTidalPastedCodeStatus) {
    JLTidalPastedCodeOK = 0,
    JLTidalPastedCodeEmpty,
    JLTidalPastedCodeNoPendingSignIn,
    JLTidalPastedCodeExpired,
    JLTidalPastedCodeWrongHost,
    JLTidalPastedCodeMissingCode,
};

@interface JLTidalPKCEAuth : NSObject

/// base64url without padding (RFC 7636 section 3).
+ (NSString *)base64URLEncode:(NSData *)data;

/// 32 random bytes, base64url, no padding (43 characters). Nil when the
/// system random generator fails.
+ (nullable NSString *)generateCodeVerifier;

/// S256: base64url(SHA256(ASCII(verifier))), no padding.
+ (NSString *)codeChallengeForVerifier:(NSString *)verifier;

/// 16 random lowercase hex characters. Nil when the random generator fails.
+ (nullable NSString *)generateClientUniqueKey;

/// login.tidal.com/authorize with the parameters python-tidal sends, in its
/// order, every value strictly percent-encoded.
+ (NSURL *)authorizeURLForState:(JLTidalPKCEState *)state;

/// Ordered key/value pairs (@[k1, v1, k2, v2, ...]) for the code exchange:
/// code, client_id, grant_type, redirect_uri, scope, code_verifier,
/// client_unique_key. No client_secret.
+ (NSArray<NSString *> *)exchangeFormFieldsForCode:(NSString *)code
                                             state:(JLTidalPKCEState *)state;

/// Ordered key/value pairs for a refresh grant with the client of `kind`.
/// DeviceCode keeps the fields the component always sent (with scope);
/// PKCE sends exactly python-tidal's set: grant_type, refresh_token,
/// client_id, client_secret, no scope.
+ (NSArray<NSString *> *)refreshFormFieldsForRefreshToken:(NSString *)refreshToken
                                               clientKind:(JLTidalClientKind)kind;

/// The other client, for the one-shot invalid_client fallback.
+ (JLTidalClientKind)otherClientKind:(JLTidalClientKind)kind;

/// Extract the authorization code from what the user pasted: a full
/// redirect address, one without the scheme, or just its query
/// ("code=...", "?code=..."). Surrounding whitespace, quotes and angle
/// brackets are ignored. Only `code` is taken; every other parameter is
/// ignored. A full address must be on tidal.com or a subdomain of it.
/// The pending state must exist and be at most kTidalPKCEMaxPendingAge old
/// at `now`. `outCode` is set only on JLTidalPastedCodeOK.
+ (JLTidalPastedCodeStatus)parsePastedText:(nullable NSString *)text
                              pendingState:(nullable JLTidalPKCEState *)state
                                       now:(NSDate *)now
                                      code:(NSString * _Nullable * _Nullable)outCode;

/// Plain-language message for a non-OK parse status.
+ (NSString *)messageForPastedCodeStatus:(JLTidalPastedCodeStatus)status;

@end

NS_ASSUME_NONNULL_END
