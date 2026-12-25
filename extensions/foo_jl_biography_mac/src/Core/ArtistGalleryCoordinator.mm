//
//  ArtistGalleryCoordinator.mm
//  foo_jl_biography_mac
//
//  Orchestrates fetching artist images from multiple sources
//

#import "ArtistGalleryCoordinator.h"
#import "ArtistImage.h"
#import "ArtistGalleryData.h"
#import "ArtistImageCache.h"
#import "BiographyRequest.h"
#import "../API/FanartTvClient.h"
#import "../API/AudioDbClient.h"
#import "../API/DeezerClient.h"
#import "Bridge.h"
#include "biography/ArtistGallery.h"

// Timeout for overall fetch (both APIs)
static const NSTimeInterval kOverallFetchTimeout = 15.0;

// Logging macro
#define GALLERY_LOG(fmt, ...) NSLog(@"[Gallery/Coordinator] " fmt, ##__VA_ARGS__)

using jl::biography::GalleryFetch;

static void Record(GalleryFetch &state, NSArray<ArtistImage *> *images, NSError *error) {
    std::vector<jl::biography::ArtistImage> found;
    for (ArtistImage *image in images) found.push_back(image.core);
    std::optional<jl::Error> why;
    if (error) why = jl::Error{jl::ErrorKind::Failed, static_cast<int>(error.code), jl::str(error.localizedDescription)};
    state.record(found, std::move(why));
}

@interface ArtistGalleryCoordinator ()

@property (nonatomic, copy, readwrite, nullable) NSString *currentArtistName;
@property (nonatomic, assign, readwrite) BOOL isLoading;
@property (nonatomic, strong, readwrite, nullable) ArtistGalleryData *galleryData;

// Current request tracking
@property (nonatomic, strong, nullable) BiographyRequest *currentRequest;
@property (nonatomic, copy, nullable) NSString *currentRequestId;
@property (nonatomic, copy, nullable) NSURL *fallbackImageURL;

@end

@implementation ArtistGalleryCoordinator

#pragma mark - Public API

- (void)fetchImagesForArtist:(NSString *)artistName
                        mbid:(nullable NSString *)mbid
            fallbackImageURL:(nullable NSURL *)fallbackImageURL {
    if (!artistName || artistName.length == 0) {
        return;
    }

    // Generate unique request ID
    NSString *requestId = [NSString stringWithFormat:@"%@_%f", artistName, [NSDate timeIntervalSinceReferenceDate]];

    // Check if same artist already loading
    if ([artistName isEqualToString:self.currentArtistName] && self.isLoading) {
        GALLERY_LOG(@"Already loading %@, skipping", artistName);
        return;
    }

    // Cancel previous request
    [self cancelCurrentFetch];

    self.currentArtistName = artistName;
    self.currentRequestId = requestId;
    self.currentRequest = [[BiographyRequest alloc] initWithArtistName:artistName];
    self.fallbackImageURL = fallbackImageURL;

    GALLERY_LOG(@"Fetching for %@ (mbid: %@, fallback: %@)", artistName, mbid ?: @"nil", fallbackImageURL ? @"yes" : @"no");

    // Check cache first
    ArtistGalleryData *cached = [[ArtistImageCache shared] cachedGalleryDataForArtist:artistName];
    if (cached && !cached.isEmpty) {
        GALLERY_LOG(@"Using cached gallery data (%lu images)", (unsigned long)cached.imageCount);
        self.galleryData = cached;
        [self notifyDelegateWithImages:cached.images];
        return;
    }

    // Start loading
    self.isLoading = YES;
    [self notifyDelegateLoadingStarted];

    // Thread-safe accumulator: dedups images, tracks per-source errors, and
    // guards against the timeout racing the all-sources-done notification
    const auto state = std::make_shared<GalleryFetch>(jl::str(artistName), jl::optStr(mbid));

    // Weak reference for async callbacks
    __weak typeof(self) weakSelf = self;
    BiographyRequest *request = self.currentRequest;
    NSString *reqId = requestId;

    // Dispatch group for parallel fetches
    dispatch_group_t group = dispatch_group_create();

    // Timeout handler - route through main queue to avoid data races
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kOverallFetchTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        // Check if this request is still current
        if (![strongSelf.currentRequestId isEqualToString:reqId]) return;

        if (strongSelf.isLoading && state->tryComplete()) {
            GALLERY_LOG(@"Overall timeout reached");
            [strongSelf finishFetchWithState:*state];
        }
    });

    // Fetch from FanartTV (if MBID available)
    if (mbid && mbid.length > 0) {
        dispatch_group_enter(group);
        [[FanartTvClient shared] fetchImagesForMBID:mbid
                                              token:request
                                         completion:^(NSArray<ArtistImage *> *images, NSError *error) {
            Record(*state, images, error);
            dispatch_group_leave(group);
        }];
    } else {
        GALLERY_LOG(@"Skipping FanartTV (no MBID)");
    }

    // Fetch from AudioDB
    dispatch_group_enter(group);
    [[AudioDbClient shared] fetchImagesForArtist:artistName
                                           token:request
                                      completion:^(NSArray<ArtistImage *> *images, NSError *error) {
        Record(*state, images, error);
        dispatch_group_leave(group);
    }];

    // Fetch from Deezer
    dispatch_group_enter(group);
    [[DeezerClient shared] fetchImagesForArtist:artistName
                                          token:request
                                     completion:^(NSArray<ArtistImage *> *images, NSError *error) {
        Record(*state, images, error);
        dispatch_group_leave(group);
    }];

    // Wait for all to complete
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        // Check if this request is still current
        if (![strongSelf.currentRequestId isEqualToString:reqId]) {
            GALLERY_LOG(@"Request stale, discarding results");
            return;
        }

        if (state->tryComplete()) {
            [strongSelf finishFetchWithState:*state];
        }
    });
}

- (void)cancelCurrentFetch {
    if (self.currentRequest) {
        [self.currentRequest cancel];
        self.currentRequest = nil;
    }

    if (self.isLoading) {
        self.isLoading = NO;
        [self notifyDelegateLoadingFinished];
    }

    self.currentRequestId = nil;
}

- (void)clearCache {
    // ARCH-9: Actually clear the cached gallery data
    self.galleryData = nil;
    if (self.currentArtistName) {
        GALLERY_LOG(@"Cache cleared for %@", self.currentArtistName);
    }
}

- (void)clearAllCaches {
    [[ArtistImageCache shared] clearAllCaches];
    self.galleryData = nil;
}

#pragma mark - Private

- (void)finishFetchWithState:(const GalleryFetch &)state {

    self.isLoading = NO;

    // Sort, dedup, and append the Last.fm fallback when the APIs came up empty
    const jl::WallTime now = jl::fromUnixSeconds([NSDate date].timeIntervalSince1970);
    ArtistGalleryData *data = [[ArtistGalleryData alloc]
        initWithCore:state.gallery(jl::optStr(self.fallbackImageURL.absoluteString), now)];

    const std::optional<jl::Error> firstError = state.firstError();
    GALLERY_LOG(@"Fetch complete: %lu images%@",
                (unsigned long)data.imageCount,
                firstError ? [NSString stringWithFormat:@" (first error: %@)", jl::ns(firstError->message)] : @"");

    self.galleryData = data;

    // Cache if we got any images
    if (!data.isEmpty) {
        [[ArtistImageCache shared] cacheGalleryData:data];
    }

    // Notify delegate
    [self notifyDelegateLoadingFinished];

    if (data.isEmpty && state.allFailed()) {
        // All failed and no fallback
        [self notifyDelegateWithError:jl::ns(*firstError, @"com.foobar2000.biography.gallery")];
    } else {
        [self notifyDelegateWithImages:data.images];
    }
}

#pragma mark - Delegate Notifications

- (void)notifyDelegateLoadingStarted {
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self.delegate respondsToSelector:@selector(coordinatorDidStartLoading:)]) {
            [self.delegate coordinatorDidStartLoading:self];
        }
    });
}

- (void)notifyDelegateLoadingFinished {
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self.delegate respondsToSelector:@selector(coordinatorDidFinishLoading:)]) {
            [self.delegate coordinatorDidFinishLoading:self];
        }
    });
}

- (void)notifyDelegateWithImages:(NSArray<ArtistImage *> *)images {
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self.delegate respondsToSelector:@selector(coordinator:didUpdateImages:)]) {
            [self.delegate coordinator:self didUpdateImages:images];
        }
    });
}

- (void)notifyDelegateWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self.delegate respondsToSelector:@selector(coordinator:didFailWithError:)]) {
            [self.delegate coordinator:self didFailWithError:error];
        }
    });
}

@end
