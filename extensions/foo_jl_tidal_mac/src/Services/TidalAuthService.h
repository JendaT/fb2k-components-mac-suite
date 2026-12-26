//
//  TidalAuthService.h
//  foo_jl_tidal_mac
//
//  Sign-in for Objective-C: tidal/AuthFlow.h with the Keychain and the user
//  defaults behind it
//

#pragma once

#import <Foundation/Foundation.h>
#import "../API/TidalSession.h"
#include "tidal/AuthFlow.h"

NS_ASSUME_NONNULL_BEGIN

/// Authentication state
typedef NS_ENUM(NSInteger, JLTidalAuthState) {
    JLTidalAuthStateIdle = (NSInteger)jl::tidal::AuthState::Idle,                                  // Not authenticated, not in progress
    JLTidalAuthStateRequestingDeviceCode = (NSInteger)jl::tidal::AuthState::RequestingDeviceCode,  // Requesting device code from API
    JLTidalAuthStateWaitingForApproval = (NSInteger)jl::tidal::AuthState::WaitingForApproval,      // Showing code to user, polling for approval
    JLTidalAuthStateExchangingToken = (NSInteger)jl::tidal::AuthState::ExchangingToken,            // User approved, exchanging for token
    JLTidalAuthStateAuthenticated = (NSInteger)jl::tidal::AuthState::Authenticated,                // Successfully authenticated
    JLTidalAuthStateCancelled = (NSInteger)jl::tidal::AuthState::Cancelled,                        // Authentication cancelled
    JLTidalAuthStateError = (NSInteger)jl::tidal::AuthState::Error                                 // Authentication failed
};

/// Notification posted when auth state changes
extern NSNotificationName const JLTidalAuthStateDidChangeNotification;

/// Completion handler for authentication
typedef void (^JLTidalAuthCompletion)(BOOL success, NSError * _Nullable error);

/// Completion of -finishBrowserSignInWithPastedText:completion:, on main.
/// `message` is a plain-language reason when `success` is NO.
typedef void (^JLTidalBrowserSignInCompletion)(BOOL success, NSString * _Nullable message);

@interface JLTidalAuthService : NSObject

/// Shared authentication service
+ (instancetype)shared;

/// What this wraps.
@property (nonatomic, readonly) std::shared_ptr<jl::tidal::AuthFlow> flow;

/// Current authentication state
@property (nonatomic, readonly) JLTidalAuthState state;

/// Current session (nil if not authenticated), a new object each time. Any
/// thread.
@property (nonatomic, readonly, nullable) JLTidalSession *session;

/// User code to display during authentication
@property (nonatomic, copy, readonly, nullable) NSString *userCode;

/// Verification URL to display during authentication
@property (nonatomic, copy, readonly, nullable) NSURL *verificationURL;

/// Last error message if state is Error
@property (nonatomic, copy, readonly, nullable) NSString *errorMessage;

/// Whether user is currently authenticated (state Authenticated AND the access
/// token is still valid). Use -hasSession for UI gating instead: an expiring
/// token refreshes on demand, so this can read NO while everything works.
@property (nonatomic, readonly, getter=isAuthenticated) BOOL authenticated;

/// Whether a usable session exists at all, regardless of access-token freshness.
/// This is the right question for showing or hiding UI.
@property (nonatomic, readonly) BOOL hasSession;

/// YES when the last refresh failed because the grant itself was rejected, as
/// opposed to a transient network or server failure. Only a terminal failure
/// justifies discarding the stored session. Any thread.
@property (nonatomic, readonly) BOOL lastRefreshWasTerminal;

/// Last token refresh attempt timestamp (nil if never attempted this session)
@property (nonatomic, copy, readonly, nullable) NSDate *lastRefreshAttempt;

/// Last token refresh error (nil if last attempt succeeded or never attempted)
@property (nonatomic, copy, readonly, nullable) NSString *lastRefreshError;

#pragma mark - Browser sign-in state (main thread)

/// YES from -beginBrowserSignIn until the exchange succeeds, the code is
/// rejected, the attempt expires, or it is cancelled. Independent of
/// `state`: a signed-in session stays Authenticated meanwhile.
@property (nonatomic, readonly) BOOL browserSignInPending;

/// YES while a pasted code is being exchanged for tokens.
@property (nonatomic, readonly) BOOL browserExchangeInFlight;

/// Why the last browser sign-in step failed; nil after success or a new start.
@property (nonatomic, copy, readonly, nullable) NSString *browserSignInMessage;

#pragma mark - Authentication Flow

/// Start OAuth Device Code authentication flow
/// Opens browser for user to authorize and polls for approval
- (void)startAuthenticationWithCompletion:(nullable JLTidalAuthCompletion)completion;

/// Cancel ongoing authentication attempt
- (void)cancelAuthentication;

/// Start the browser sign-in: a new PKCE verifier (memory only) and TIDAL's
/// login page in the default browser. Abandons a device-code flow in
/// progress. Returns NO when the browser could not be opened.
- (BOOL)beginBrowserSignIn;

/// Finish the browser sign-in with the address the user copied from the
/// page TIDAL landed on. On success the new session replaces the current
/// one (stored first; the old one stays if storing fails). A transient
/// failure keeps the attempt so the same address can be tried again; a
/// rejected code ends it. Results for a cancelled or restarted attempt are
/// dropped without calling `completion`.
- (void)finishBrowserSignInWithPastedText:(NSString *)text
                               completion:(nullable JLTidalBrowserSignInCompletion)completion;

/// Abandon a pending browser sign-in. Leaves `state` and the session alone.
- (void)cancelBrowserSignIn;

/// Sign out and clear tokens
- (void)signOut;

/// Load session from Keychain (call on startup)
- (void)loadStoredSession;

/// Refresh token if needed
- (void)refreshTokenIfNeededWithCompletion:(nullable void(^)(BOOL success))completion;

/// As above, but `force` posts a refresh grant even when the stored token has
/// not locally expired. The 401 path needs this: the server has already
/// rejected the token, so a local clock check would wave it through and the
/// retry would re-send it.
- (void)refreshTokenForced:(BOOL)force completion:(nullable void(^)(BOOL success))completion;

/// Ensure we have a valid token, refreshing if necessary
- (void)ensureValidTokenWithCompletion:(void(^)(NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
