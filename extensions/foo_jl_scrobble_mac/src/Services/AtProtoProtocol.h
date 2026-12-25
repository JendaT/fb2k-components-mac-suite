//
//  AtProtoProtocol.h
//  foo_jl_scrobble_mac
//
//  Pure teal.fm requests and replies. teal.fm has no server of its own to
//  submit to: a play is a record written to the user's AT Protocol account.
//

#pragma once

#import <Foundation/Foundation.h>
#import "ScrobbleBackend.h"

NS_ASSUME_NONNULL_BEGIN

@interface AtProtoProtocol : NSObject

/// fm.teal.feed.play record, or nil when teal.fm can't store the names
+ (nullable NSDictionary *)playRecordForTrack:(ScrobbleTrack *)track clientVersion:(NSString *)version;

/// Record key made from start time, artist and title: sending the same play
/// again addresses the same record instead of adding a second one
+ (NSString *)recordKeyForTrack:(ScrobbleTrack *)track;

/// The account's server from its identity document, if the document belongs
/// to `did` and lists `handle`
+ (nullable NSString *)serverFromIdentity:(NSDictionary *)document did:(NSString *)did handle:(NSString *)handle;

/// Where the identity document of a DID is published
+ (nullable NSURL *)identityURLForDID:(NSString *)did;

+ (ScrobbleSubmitResult *)resultForStatus:(NSInteger)status
                                    reply:(nullable NSDictionary *)reply
                                  headers:(nullable NSDictionary *)headers;

/// The access token is no longer good; the app password may still be
+ (BOOL)needsNewSessionForStatus:(NSInteger)status reply:(nullable NSDictionary *)reply;

@end

NS_ASSUME_NONNULL_END
