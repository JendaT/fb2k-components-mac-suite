//
//  ArtistGalleryCoordinator.mm
//  foo_jl_biography_mac
//
//  core's GalleryLookup for the controller
//

#import "ArtistGalleryCoordinator.h"
#import "ArtistGalleryData.h"
#import "ArtistImage.h"
#import "BiographyServices.h"
#import "../API/BiographySources.h"
#import "Bridge.h"
#include "biography/GalleryLookup.h"

using jl::biography::GalleryLookup;

namespace {
struct Listener final : jl::biography::GalleryListener {
    __weak ArtistGalleryCoordinator *owner = nil;

    void galleryStarted() override {
        ArtistGalleryCoordinator *coordinator = owner;
        [coordinator.delegate coordinatorDidStartLoading:coordinator];
    }
    void galleryFinished() override {
        ArtistGalleryCoordinator *coordinator = owner;
        [coordinator.delegate coordinatorDidFinishLoading:coordinator];
    }
    void galleryChanged(const std::vector<jl::biography::ArtistImage> &images) override {
        ArtistGalleryCoordinator *coordinator = owner;
        NSMutableArray<ArtistImage *> *all = [NSMutableArray array];
        for (const auto &image : images) [all addObject:[[ArtistImage alloc] initWithCore:image]];
        [coordinator.delegate coordinator:coordinator didUpdateImages:all];
    }
    void galleryFailed(const jl::Error &why) override {
        ArtistGalleryCoordinator *coordinator = owner;
        id<ArtistGalleryCoordinatorDelegate> delegate = coordinator.delegate;
        if ([delegate respondsToSelector:@selector(coordinator:didFailWithError:)])
            [delegate coordinator:coordinator didFailWithError:jl::ns(why, @"com.foobar2000.biography.gallery")];
    }
};
}

@implementation ArtistGalleryCoordinator {
    Listener _listener;
    std::unique_ptr<GalleryLookup> _core;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        const jl::Services &s = jl::biography::services();
        _listener.owner = self;
        _core = std::make_unique<GalleryLookup>(_listener, jl::biography::artistSources(), jl::biography::galleryCache(), s.executor, s.clock, s.log);
    }
    return self;
}

- (NSString *)currentArtistName {
    return _core->artist().empty() ? nil : jl::ns(_core->artist());
}

- (BOOL)isLoading {
    return _core->loading();
}

- (ArtistGalleryData *)galleryData {
    return _core->gallery() ? [[ArtistGalleryData alloc] initWithCore:*_core->gallery()] : nil;
}

- (void)fetchImagesForArtist:(NSString *)artistName
                        mbid:(nullable NSString *)mbid
            fallbackImageURL:(nullable NSURL *)fallbackImageURL {
    _core->start(jl::str(artistName), jl::optStr(mbid), jl::optStr(fallbackImageURL.absoluteString));
}

- (void)cancelCurrentFetch {
    _core->cancel();
}

@end
