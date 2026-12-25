//
//  BiographyFetcher.mm
//  foo_jl_biography_mac
//
//  Request coordinator implementation
//

#import "BiographyFetcher.h"
#import "BiographyData.h"
#import "BiographyRequest.h"
#import "BiographyServices.h"
#import "../API/BiographySources.h"
#import "Bridge.h"

using jl::biography::Biography, jl::biography::artistSources;

NSString * const BiographyFetcherErrorDomain = @"com.foobar2000.biography.fetcher";

@interface BiographyFetcher ()

@property (nonatomic, strong, readwrite) dispatch_queue_t fetchQueue;
@property (atomic, strong, readwrite, nullable) BiographyRequest *currentRequest;

@end

@implementation BiographyFetcher {
    std::shared_ptr<jl::biography::BiographyStore> _store;
}

+ (instancetype)shared {
    static BiographyFetcher *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[BiographyFetcher alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // PERF-15: Explicit QoS to prevent priority inversion from audio callback threads
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        _fetchQueue = dispatch_queue_create("com.foobar2000.biography.fetcher", attr);
        _store = jl::biography::makeBiographyStore();
    }
    return self;
}

- (BOOL)isFetching {
    return self.currentRequest != nil && !self.currentRequest.isCancelled;
}

- (void)fetchBiographyForArtist:(NSString *)artistName
                          force:(BOOL)ignoreCache
                     completion:(BiographyCompletion)completion {

    if (!artistName || artistName.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [self errorWithCode:BiographyFetcherErrorCodeArtistNotFound
                                        message:@"Artist name is required"]);
        });
        return;
    }

    // Cancel any existing request
    [self cancelCurrentRequest];

    // Create new request token
    BiographyRequest *request = [[BiographyRequest alloc] initWithArtistName:artistName];
    self.currentRequest = request;

    dispatch_async(self.fetchQueue, ^{
        // Check cancellation
        if (request.isCancelled) {
            [self completeWithError:[self cancelledError] completion:completion];
            return;
        }

        // Check cache first (unless force refresh)
        if (!ignoreCache) {
            BiographyData *cached = [self keptBiographyForArtist:artistName];
            if (cached && !cached.isStale) {
                [self completeWithData:cached completion:completion];
                return;
            }

            // If we have stale data, we'll return it later if the fetch fails
            if (cached.isStale) {
                // Store for potential fallback
                NSLog(@"[Biography] Have stale cache for %@, will fetch fresh", artistName);
            }
        }

        // Fetch from Last.fm
        NSLog(@"[Biography] Fetching artist info for: %@", artistName);
        artistSources().lastFmBiography(jl::str(artistName), request.token, [=](const jl::Result<Biography> &found) {
            NSLog(@"[Biography] Got completion - error: %@", found ? @"none" : jl::ns(found.error().message));

            if (request.isCancelled) {
                [self completeWithError:[self cancelledError] completion:completion];
                return;
            }

            if (!found) {
                // Try to return stale cache if available
                BiographyData *stale = [self keptBiographyForArtist:artistName];
                if (stale) {
                    NSLog(@"[Biography] API error, returning stale cache for %@", artistName);
                    [self completeWithData:stale completion:completion];
                } else {
                    [self completeWithError:[self networkError:jl::ns(found.error().message)]
                                 completion:completion];
                }
                return;
            }

            BiographyData *data = [[BiographyData alloc] initWithCore:found.value()];

            // Enrich: resolve a missing MBID via MusicBrainz (Fanart.tv needs it)
            // and fall back to Wikipedia when Last.fm has no biography text
            [self enrichBiographyData:data request:request completion:^(BiographyData *enriched) {
                // Cache the result
                self->_store->keep(enriched.core, jl::str(artistName));

                // Clear current request before completing
                if (self.currentRequest == request) {
                    self.currentRequest = nil;
                }

                [self completeWithData:enriched completion:completion];
            }];
        });
    });
}

#pragma mark - Enrichment (MusicBrainz + Wikipedia)

- (void)enrichBiographyData:(BiographyData *)data
                    request:(BiographyRequest *)request
                 completion:(void (^)(BiographyData *))whenDone {

    void (^completion)(BiographyData *) = [whenDone copy];
    BOOL needsMbid = data.musicBrainzId.length == 0;
    BOOL needsBio = !data.hasBiography;

    if ((!needsMbid && !needsBio) || request.isCancelled) {
        completion(data);
        return;
    }

    if (needsMbid) {
        artistSources().lookUpArtistId(jl::str(data.artistName), request.token, [=](const jl::Result<std::optional<std::string>> &mbid) {
            BiographyData *current = data;
            if (mbid && mbid.value()) {
                NSLog(@"[Biography] MusicBrainz resolved MBID for %@", data.artistName);
                Biography found = data.core;
                found.mbid = mbid.value();
                current = [[BiographyData alloc] initWithCore:std::move(found)];
            }

            if (needsBio && current.musicBrainzId.length > 0 && !request.isCancelled) {
                [self fetchWikipediaBioForData:current request:request completion:completion];
            } else {
                completion(current);
            }
        });
        return;
    }

    // Has MBID already, only the biography is missing
    [self fetchWikipediaBioForData:data request:request completion:completion];
}

- (void)fetchWikipediaBioForData:(BiographyData *)data
                         request:(BiographyRequest *)request
                      completion:(void (^)(BiographyData *))whenDone {

    void (^completion)(BiographyData *) = [whenDone copy];
    artistSources().lookUpWikidataId(jl::str(data.musicBrainzId), request.token, [=](const jl::Result<std::optional<std::string>> &wikidataId) {
        if (!wikidataId || !wikidataId.value() || request.isCancelled) {
            completion(data);
            return;
        }

        artistSources().wikipediaText(*wikidataId.value(), request.token, [=](const jl::Result<std::string> &text) {
            if (!text) {
                completion(data);
                return;
            }

            NSLog(@"[Biography] Using Wikipedia biography for %@", data.artistName);
            Biography found = data.core;
            found.biography = text.value();
            found.source = jl::biography::BiographySource::Wikipedia;
            found.language = "en";
            completion([[BiographyData alloc] initWithCore:std::move(found)]);
        });
    });
}

- (void)cancelCurrentRequest {
    BiographyRequest *current = self.currentRequest;
    if (current) {
        [current cancel];
        self.currentRequest = nil;
    }
}

- (void)prefetchBiographyForArtist:(NSString *)artistName {
    // ARCH-12: Skip prefetch if a user-initiated fetch is in progress
    if (self.isFetching) return;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BiographyData *cached = [self keptBiographyForArtist:artistName];
        if (cached && !cached.isStale) {
            return;
        }

        [self fetchBiographyForArtist:artistName force:NO completion:^(BiographyData *data, NSError *error) {
            // Silent - just populates cache
        }];
    });
}

- (BiographyData *)keptBiographyForArtist:(NSString *)artistName {
    auto kept = _store->find(jl::str(artistName));
    return kept ? [[BiographyData alloc] initWithCore:std::move(*kept)] : nil;
}

#pragma mark - Completion Helpers

- (void)completeWithData:(BiographyData *)data completion:(BiographyCompletion)completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(data, nil);
    });
}

- (void)completeWithError:(NSError *)error completion:(BiographyCompletion)completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(nil, error);
    });
}

#pragma mark - Error Helpers

- (NSError *)cancelledError {
    return [self errorWithCode:BiographyFetcherErrorCodeCancelled message:@"Request cancelled"];
}

- (NSError *)networkError:(NSString *)message {
    return [self errorWithCode:BiographyFetcherErrorCodeNetworkError message:message];
}

- (NSError *)errorWithCode:(BiographyFetcherErrorCode)code message:(NSString *)message {
    return [NSError errorWithDomain:BiographyFetcherErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Unknown error"}];
}

@end
