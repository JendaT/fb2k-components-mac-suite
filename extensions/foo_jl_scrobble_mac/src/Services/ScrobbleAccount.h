//
//  ScrobbleAccount.h
//  foo_jl_scrobble_mac
//
//  One scrobbling service as the user sees it: connection, credentials,
//  on/off, and the queue behind it. Main thread only, except where noted.
//

#pragma once

#import <Foundation/Foundation.h>
#import "ScrobbleSubmitter.h"

NS_ASSUME_NONNULL_BEGIN

@class LastFmAuth;

/// How a service is connected; decides what the connect sheet asks for
typedef NS_ENUM(NSInteger, ScrobbleSignInKind) {
    ScrobbleSignInBrowser,         // Last.fm protocol: approve in the browser
    ScrobbleSignInToken,           // Paste a token
    ScrobbleSignInHandlePassword,  // Handle and app password
};

@interface ScrobbleAccount : NSObject

/// Every supported service, Last.fm first
+ (NSArray<ScrobbleAccount *> *)createAll;

@property (nonatomic, copy, readonly) NSString *serviceId;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, readonly) ScrobbleSignInKind signInKind;
/// The user has to enter the server's address
@property (nonatomic, readonly) BOOL needsServer;
/// Field label and hint for the connect sheet
@property (nonatomic, copy, readonly, nullable) NSString *secretLabel;
@property (nonatomic, copy, readonly, nullable) NSString *hint;
/// Page where the user finds the token
@property (nonatomic, copy, readonly, nullable) NSString *helpURL;

@property (nonatomic, strong, readonly) ScrobbleSubmitter *submitter;
/// Browser sign-in state; nil for the other kinds and before a server is known
@property (nonatomic, strong, readonly, nullable) LastFmAuth *auth;
@property (nonatomic, copy, readonly, nullable) NSString *username;
@property (nonatomic, copy, readonly, nullable) NSString *server;

/// Connected, or was until the service rejected the credentials
@property (nonatomic, readonly) BOOL isConnected;
@property (nonatomic, readonly) BOOL needsSignIn;
@property (nonatomic, readonly) BOOL isSigningIn;
/// Off: plays are neither queued nor sent; the connection stays
@property (nonatomic) BOOL enabled;
/// Scrobbles waiting or being sent
@property (nonatomic, readonly) NSUInteger queuedCount;
/// One line for the preferences list
@property (nonatomic, copy, readonly) NSString *statusText;

/// Load the saved connection and queue, and start submitting
- (void)start;

/// Browser services: opens the browser; follow `isSigningIn` and `statusText`.
/// `server` as typed. `completion` gets an error message, or nil.
- (void)connectWithServer:(nullable NSString *)server
                 username:(nullable NSString *)username
                   secret:(nullable NSString *)secret
               completion:(void (^)(NSString *_Nullable errorMessage))completion;
- (void)cancelSignIn;

/// Forget the credentials. The queue stays for the next connection unless discarded.
- (void)disconnectDiscardingQueue:(BOOL)discard;

@end

/// Status, connection or queue of an account changed. Object: the account.
extern NSNotificationName const ScrobbleAccountDidChangeNotification;

NS_ASSUME_NONNULL_END
