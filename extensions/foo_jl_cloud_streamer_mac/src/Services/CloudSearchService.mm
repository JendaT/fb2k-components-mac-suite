//
//  CloudSearchService.mm
//  foo_jl_cloud_streamer_mac
//
//  Async search service for SoundCloud, Mixcloud and YouTube track search
//

#import "CloudSearchService.h"
#import "../Core/CloudTrack.h"
#include "YtDlpWrapper.h"
#include "MixcloudAPI.h"

static NSString* toNSString(const std::string& s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"";
}

static CloudSearchBackendResult searchWithYtDlp(cloud_streamer::CloudService service, NSString* query,
                                                int maxResults, int timeoutSeconds, std::atomic<bool>* abort) {
    cloud_streamer::YtDlpSearchResult result = cloud_streamer::YtDlpWrapper::shared().search(
        service, std::string(query.UTF8String), maxResults, abort, timeoutSeconds);

    CloudSearchBackendResult out;
    if (!result.success) {
        out.error = result.error;
        out.message = result.errorMessage.empty() ? @"Search failed" : toNSString(result.errorMessage);
        return out;
    }

    NSMutableArray<CloudTrack*>* tracks = [NSMutableArray arrayWithCapacity:result.entries.size()];
    for (const auto& entry : result.entries) {
        NSString* thumbnailURL = entry.thumbnailUrl.empty() ? nil : toNSString(entry.thumbnailUrl);
        CloudTrack* track = [[CloudTrack alloc] initWithTitle:toNSString(entry.title)
                                                       artist:toNSString(entry.uploader)
                                                       webURL:toNSString(entry.webpageUrl)
                                                     duration:entry.duration
                                                      trackId:toNSString(entry.trackId)
                                                 thumbnailURL:thumbnailURL];
        [tracks addObject:track];
    }
    out.tracks = tracks;
    return out;
}

static CloudSearchBackendResult searchMixcloud(NSString* query, int maxResults,
                                               int timeoutSeconds, std::atomic<bool>* abort) {
    cloud_streamer::MixcloudSearchResult result = cloud_streamer::MixcloudAPI::shared().search(
        std::string(query.UTF8String), maxResults, abort, timeoutSeconds);

    CloudSearchBackendResult out;
    if (!result.success) {
        out.error = result.error;
        out.networkDown = result.networkDown;
        out.message = result.errorMessage.empty() ? @"Mixcloud search failed" : toNSString(result.errorMessage);
        return out;
    }

    NSMutableArray<CloudTrack*>* tracks = [NSMutableArray arrayWithCapacity:result.tracks.size()];
    for (const auto& info : result.tracks) {
        NSString* thumbnailURL = info.thumbnailURL.empty() ? nil : toNSString(info.thumbnailURL);
        // A slug is unique only per user, so the id carries both.
        CloudTrack* track = [[CloudTrack alloc] initWithTitle:toNSString(info.name)
                                                       artist:toNSString(info.displayName)
                                                       webURL:toNSString(info.webURL())
                                                     duration:info.duration
                                                      trackId:toNSString(info.username + "/" + info.slug)
                                                 thumbnailURL:thumbnailURL];
        track.internalURL = toNSString(info.internalURL());
        [tracks addObject:track];
    }
    out.tracks = tracks;
    return out;
}

@implementation CloudSearchService {
    CloudSearchDispatcher* _dispatcher;
}

+ (instancetype)shared {
    static CloudSearchService* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CloudSearchService alloc] initPrivate];
    });
    return instance;
}

- (instancetype)initPrivate {
    self = [super init];
    if (self) {
        _dispatcher = [[CloudSearchDispatcher alloc]
            initWithSoundCloudBackend:^CloudSearchBackendResult(NSString* query, int maxResults,
                                                                int timeoutSeconds, std::atomic<bool>* abort) {
                return searchWithYtDlp(cloud_streamer::CloudService::SoundCloud, query, maxResults, timeoutSeconds,
                                       abort);
            }
                      mixcloudBackend:^CloudSearchBackendResult(NSString* query, int maxResults,
                                                                int timeoutSeconds, std::atomic<bool>* abort) {
                return searchMixcloud(query, maxResults, timeoutSeconds, abort);
            }
                       youTubeBackend:^CloudSearchBackendResult(NSString* query, int maxResults,
                                                                int timeoutSeconds, std::atomic<bool>* abort) {
                return searchWithYtDlp(cloud_streamer::CloudService::YouTube, query, maxResults, timeoutSeconds,
                                       abort);
            }];
    }
    return self;
}

- (nullable CloudSearchJob*)startSearch:(NSString*)query
                                service:(CloudServiceType)service
                                 client:(CloudSearchClient)client
                             maxResults:(int)maxResults
                         timeoutSeconds:(int)timeoutSeconds
                             completion:(CloudSearchCompletion)completion {
    return [_dispatcher startSearch:query
                            service:service
                             client:client
                         maxResults:maxResults
                     timeoutSeconds:timeoutSeconds
                         completion:completion];
}

- (void)shutdown {
    [_dispatcher shutdown];
}

@end
