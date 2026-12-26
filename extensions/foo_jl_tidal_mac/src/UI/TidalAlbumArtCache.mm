//
//  TidalAlbumArtCache.mm
//  foo_jl_tidal_mac
//

#import "TidalAlbumArtCache.h"
#import "../API/TidalHttpClient.h"
#include "tidal/ArtLoader.h"
#include "../../../../shared/mac/Bridge.h"
#include "../../../../shared/mac/Services.h"

using namespace jl::tidal;
using Loader = ArtLoader<NSImage *>;

static std::pair<NSImage *, std::size_t> decoded(jl::ByteView file) {
    @autoreleasepool {
        NSImage *const image = [[NSImage alloc] initWithData:[NSData dataWithBytes:file.data() length:file.size()]];
        // As drawn, not as it came.
        const auto cost = static_cast<std::size_t>(image.size.width * image.size.height * 4);
        return {image, cost ? cost : file.size()};
    }
}

static std::shared_ptr<jl::HttpClient> artHttp() {
    // Without a cache of its own: the pictures are kept here.
    NSURLSessionConfiguration *const configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = std::chrono::duration<double>(kArtIdleTimeout).count();
    configuration.timeoutIntervalForResource = std::chrono::duration<double>(kArtTotalTimeout).count();
    configuration.HTTPMaximumConnectionsPerHost = kArtConnections;
    return std::make_shared<SessionHttpClient>(configuration);
}

@implementation JLTidalAlbumArtCache {
    std::unique_ptr<const Loader> _loader;
}

+ (instancetype)shared {
    static JLTidalAlbumArtCache *const cache = [[JLTidalAlbumArtCache alloc] init];
    return cache;
}

- (instancetype)init {
    if ((self = [super init])) _loader = std::make_unique<const Loader>(artHttp(), jl::makeExecutor(), decoded);
    return self;
}

- (void)loadImageForCoverID:(NSString *)coverID size:(NSInteger)size kind:(ArtKind)kind completion:(void (^)(NSImage *))completion {
    _loader->load(jl::str(coverID), static_cast<int>(size), kind, completion);
}

- (NSImage *)cachedImageForCoverID:(NSString *)coverID size:(NSInteger)size kind:(ArtKind)kind {
    return _loader->kept(jl::str(coverID), static_cast<int>(size), kind);
}

@end
