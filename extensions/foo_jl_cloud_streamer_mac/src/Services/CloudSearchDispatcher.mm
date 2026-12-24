//
//  CloudSearchDispatcher.mm
//  foo_jl_cloud_streamer_mac
//
//  Runs search jobs on one serial queue per (client, service)
//

#import "CloudSearchDispatcher.h"
#include "cloud_streamer/SearchJobCore.h"
#include "../Core/CoreNamespace.h"

using cloud_streamer::JLCloudError;
using cloud_streamer::SearchJobPtr;

NSString* const CloudSearchErrorDomain = @"com.jendalen.cloudsearch";
NSString* const CloudSearchRawErrorKey = @"CloudSearchRawError";
NSString* const CloudSearchNetworkDownKey = @"CloudSearchNetworkDown";

static const NSInteger kClientCount = 2;
static const NSInteger kServiceCount = 3;

static CloudSearchErrorCode errorCodeForRaw(JLCloudError raw) {
    switch (raw) {
        case JLCloudError::SearchNoResults: return CloudSearchErrorNoResults;
        case JLCloudError::SearchCancelled:
        case JLCloudError::Cancelled:       return CloudSearchErrorCancelled;
        case JLCloudError::SearchTimeout:
        case JLCloudError::Timeout:         return CloudSearchErrorTimeout;
        case JLCloudError::NetworkError:    return CloudSearchErrorNetworkError;
        case JLCloudError::RateLimited:     return CloudSearchErrorRateLimited;
        case JLCloudError::YtDlpNotFound:   return CloudSearchErrorYtDlpNotFound;
        default:                            return CloudSearchErrorYtDlpFailed;
    }
}

static NSError* makeError(JLCloudError raw, bool networkDown, NSString* message) {
    return [NSError errorWithDomain:CloudSearchErrorDomain
                               code:errorCodeForRaw(raw)
                           userInfo:@{
                               NSLocalizedDescriptionKey: message ?: @"Search failed",
                               CloudSearchRawErrorKey: @((uint32_t)raw),
                               CloudSearchNetworkDownKey: @(networkDown)
                           }];
}

static NSError* cancelledError(void) {
    return makeError(JLCloudError::SearchCancelled, false, @"Search cancelled");
}

#pragma mark - CloudSearchJob

@interface CloudSearchJob ()
- (instancetype)initWithState:(SearchJobPtr)state
                      service:(CloudServiceType)service
                       client:(CloudSearchClient)client
                        query:(NSString*)query;
@end

@implementation CloudSearchJob {
    SearchJobPtr _state;
}

- (instancetype)initWithState:(SearchJobPtr)state
                      service:(CloudServiceType)service
                       client:(CloudSearchClient)client
                        query:(NSString*)query {
    self = [super init];
    if (self) {
        _state = std::move(state);
        _jobId = _state->id;
        _service = service;
        _client = client;
        _query = [query copy];
    }
    return self;
}

- (void)cancel {
    _state->abort.store(true);
}

@end

#pragma mark - CloudSearchDispatcher

@implementation CloudSearchDispatcher {
    CloudSearchBackend _backends[kServiceCount];  // by CloudServiceType
    dispatch_queue_t _queues[kClientCount][kServiceCount];
    cloud_streamer::JobRegistry _registry;
}

- (instancetype)initWithSoundCloudBackend:(CloudSearchBackend)soundCloud
                          mixcloudBackend:(CloudSearchBackend)mixcloud
                           youTubeBackend:(CloudSearchBackend)youTube {
    self = [super init];
    if (self) {
        _backends[CloudServiceTypeSoundCloud] = [soundCloud copy];
        _backends[CloudServiceTypeMixcloud] = [mixcloud copy];
        _backends[CloudServiceTypeYouTube] = [youTube copy];
    }
    return self;
}

- (dispatch_queue_t)queueForClient:(NSInteger)client service:(NSInteger)service {
    if (!_queues[client][service]) {
        NSString* names[kServiceCount] = {@"soundcloud", @"mixcloud", @"youtube"};
        NSString* label = [NSString stringWithFormat:@"com.jendalen.cloudsearch.%@.%@",
                           client == CloudSearchClientProvider ? @"provider" : @"browser", names[service]];
        _queues[client][service] = dispatch_queue_create(label.UTF8String, DISPATCH_QUEUE_SERIAL);
    }
    return _queues[client][service];
}

- (nullable CloudSearchJob*)startSearch:(NSString*)query
                                service:(CloudServiceType)service
                                 client:(CloudSearchClient)client
                             maxResults:(int)maxResults
                         timeoutSeconds:(int)timeoutSeconds
                             completion:(CloudSearchCompletion)completion {
    SearchJobPtr state = _registry.start();
    if (!state) return nil;

    if (service < 0 || service >= kServiceCount) service = CloudServiceTypeSoundCloud;
    if (client != CloudSearchClientProvider) client = CloudSearchClientBrowser;

    NSString* searchQuery = [query copy] ?: @"";
    CloudSearchJob* job = [[CloudSearchJob alloc] initWithState:state
                                                        service:service
                                                         client:client
                                                          query:searchQuery];
    CloudSearchCompletion done = [completion copy];

    if (searchQuery.length == 0) {
        CloudSearchBackendResult empty;
        empty.error = JLCloudError::SearchNoResults;
        empty.message = @"Empty search query";
        dispatch_async(dispatch_get_main_queue(), ^{
            [self deliverJob:state result:empty completion:done];
        });
        return job;
    }

    CloudSearchBackend backend = _backends[service];
    dispatch_async([self queueForClient:client service:service], ^{
        @autoreleasepool {
            CloudSearchBackendResult result;
            if (state->abort.load()) {
                result.error = JLCloudError::SearchCancelled;
            } else {
                result = backend(searchQuery, maxResults, timeoutSeconds, &state->abort);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self deliverJob:state result:result completion:done];
            });
        }
    });
    return job;
}

- (void)deliverJob:(const SearchJobPtr&)state
            result:(const CloudSearchBackendResult&)result
        completion:(CloudSearchCompletion)completion {
    _registry.finish(state->id);

    switch (cloud_streamer::deliveryOutcome(state, _registry.quitting())) {
        case cloud_streamer::DeliveryOutcome::Drop:
            return;
        case cloud_streamer::DeliveryOutcome::Cancelled:
            if (completion) completion(nil, cancelledError());
            return;
        case cloud_streamer::DeliveryOutcome::Results:
            break;
    }

    if (!completion) return;
    if (result.error == JLCloudError::None) {
        completion(result.tracks ?: @[], nil);
    } else {
        completion(nil, makeError(result.error, result.networkDown, result.message));
    }
}

- (void)shutdown {
    _registry.cancelAll();
}

@end
