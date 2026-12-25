//
//  ListenBrainzProtocol.h
//  foo_jl_scrobble_mac
//
//  Pure ListenBrainz requests and replies. Also spoken by Rocksky, Maloja,
//  Koito and others, which differ in the details noted here.
//

#pragma once

#import <Foundation/Foundation.h>
#import "ScrobbleBackend.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ListenBrainzTokenCheck) {
    ListenBrainzTokenValid,
    ListenBrainzTokenInvalid,
    ListenBrainzTokenUnknown,  // The reply didn't say (listenbrainz.org may answer with a web page)
};

@interface ListenBrainzProtocol : NSObject

/// "single" for one track, "import" for more
+ (NSDictionary *)submissionForTracks:(NSArray<ScrobbleTrack *> *)tracks
                        clientVersion:(NSString *)version;
+ (NSDictionary *)nowPlayingForTrack:(ScrobbleTrack *)track
                       clientVersion:(NSString *)version;

/// What a rejected token (401) means once validate-token has been asked: some
/// servers answer 401 for their own outages or a paused account.
+ (ScrobbleSubmitResult *)resultForRejection:(ScrobbleSubmitResult *)rejection
                                  tokenCheck:(ListenBrainzTokenCheck)check;

/// A token counts as invalid only when rejected for five minutes: Koito also
/// answers 401 while its database is away, and rejected tokens are deleted
+ (ListenBrainzTokenCheck)tokenCheck:(ListenBrainzTokenCheck)check rejectedFor:(NSTimeInterval)seconds;

/// What a reply to submit-listens means. A 2xx status alone is not success:
/// a proxy or bot check can answer 200 with a web page.
+ (ScrobbleSubmitResult *)resultForStatus:(NSInteger)status
                                     body:(nullable NSData *)body
                                  headers:(nullable NSDictionary *)headers
                               trackCount:(NSUInteger)count;

+ (ListenBrainzTokenCheck)tokenCheckForStatus:(NSInteger)status
                                         body:(nullable NSData *)body
                                     username:(NSString *_Nullable *_Nullable)username;

@end

/// Whether a reply is a web page, so it comes from a proxy and not the service
BOOL ScrobbleIsWebPage(NSData *_Nullable body);

/// Tidy a server address typed by the user: scheme required, http or https,
/// no trailing slash. `suffix` ("/apis/listenbrainz") is appended unless
/// already there; a trailing "/1" is removed. Nil when it isn't an address.
NSString *_Nullable ScrobbleNormalizedServer(NSString *input, NSString *_Nullable suffix);

/// Whether sending a token to this address would cross the internet unencrypted.
/// Matches what macOS allows an app without network exceptions, like foobar2000:
/// plain http only to this computer, private addresses, .local and bare names.
BOOL ScrobbleServerIsInsecure(NSString *server);

NS_ASSUME_NONNULL_END
