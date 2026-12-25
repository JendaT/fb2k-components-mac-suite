//
//  CloudSearchDispatcher.h
//  foo_jl_cloud_streamer_mac
//
//  Runs search jobs on one serial queue per (client, service). Each job has
//  its own abort flag. Foundation only (no SDK), so the unit tests compile it
//  standalone with fake backends.
//

#pragma once

#import <Foundation/Foundation.h>
#include "cloud_streamer/CloudErrors.h"
#include "../Core/CoreNamespace.h"
#include <atomic>
#include <cstdint>

@class CloudTrack;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CloudServiceType) {
    CloudServiceTypeSoundCloud = 0,
    CloudServiceTypeMixcloud = 1,
    CloudServiceTypeYouTube = 2  // the Cloud Browser saves the number
};

// Who asked. Each client gets its own queues, so a browser search never
// waits behind a provider search and the reverse.
typedef NS_ENUM(NSInteger, CloudSearchClient) {
    CloudSearchClientBrowser = 0,
    CloudSearchClientProvider = 1
};

extern NSString* const CloudSearchErrorDomain;

// userInfo keys on CloudSearchErrorDomain errors.
extern NSString* const CloudSearchRawErrorKey;     // NSNumber, the backend's JLCloudError
extern NSString* const CloudSearchNetworkDownKey;  // NSNumber BOOL, the network is known to be down

// NSError codes (JLCloudError values).
typedef NS_ENUM(NSInteger, CloudSearchErrorCode) {
    CloudSearchErrorNoResults = 100,
    CloudSearchErrorCancelled = 101,
    CloudSearchErrorTimeout = 102,
    CloudSearchErrorNetworkError = 20,
    CloudSearchErrorRateLimited = 24,
    CloudSearchErrorYtDlpNotFound = 10,
    CloudSearchErrorYtDlpFailed = 13
};

// Called on the main thread, at most once, never inside the start call.
// Exactly one of tracks / error is non-nil.
typedef void(^CloudSearchCompletion)(NSArray<CloudTrack*>* _Nullable tracks, NSError* _Nullable error);

// What a backend returns: tracks when error is None (may be empty), else the
// raw error, whether the network is known to be down, and a message.
struct CloudSearchBackendResult {
    NSArray<CloudTrack*>* _Nullable tracks = nil;
    cloud_streamer::JLCloudError error = cloud_streamer::JLCloudError::None;
    bool networkDown = false;
    NSString* _Nullable message = nil;
};

// Runs on the job's queue and blocks until done. Polls *abort.
typedef CloudSearchBackendResult (^CloudSearchBackend)(NSString* query, int maxResults,
                                                       int timeoutSeconds, std::atomic<bool>* abort);

@interface CloudSearchJob : NSObject
@property (nonatomic, readonly) uint64_t jobId;
@property (nonatomic, readonly) CloudServiceType service;
@property (nonatomic, readonly) CloudSearchClient client;
@property (nonatomic, readonly, copy) NSString* query;

// Main thread, idempotent, returns at once. The completion then reports
// CloudSearchErrorCancelled, never results.
- (void)cancel;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

@interface CloudSearchDispatcher : NSObject

- (instancetype)initWithSoundCloudBackend:(CloudSearchBackend)soundCloud
                          mixcloudBackend:(CloudSearchBackend)mixcloud
                           youTubeBackend:(CloudSearchBackend)youTube NS_DESIGNATED_INITIALIZER;

// Main thread. Returns nil after shutdown: nothing runs and nothing is delivered.
- (nullable CloudSearchJob*)startSearch:(NSString*)query
                                service:(CloudServiceType)service
                                 client:(CloudSearchClient)client
                             maxResults:(int)maxResults
                         timeoutSeconds:(int)timeoutSeconds
                             completion:(CloudSearchCompletion)completion;

// Main thread. Aborts every running job; no completion is delivered afterwards.
- (void)shutdown;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
