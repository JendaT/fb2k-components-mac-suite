//
//  BiographyFetcher.mm
//  foo_jl_biography_mac
//
//  core's BiographyLookup for the controller
//

#import "BiographyFetcher.h"
#import "BiographyData.h"
#import "BiographyServices.h"
#import "../API/BiographySources.h"
#import "Bridge.h"
#include "biography/BiographyLookup.h"

using jl::ErrorKind, jl::biography::Biography, jl::biography::BiographyLookup;

NSString * const BiographyFetcherErrorDomain = @"com.foobar2000.biography.fetcher";

namespace {
NSError *errorFrom(const jl::Error &e) {
    const BiographyFetcherErrorCode code = e.kind == ErrorKind::Cancelled ? BiographyFetcherErrorCodeCancelled
                                         : e.kind == ErrorKind::NotFound  ? BiographyFetcherErrorCodeArtistNotFound
                                                                          : BiographyFetcherErrorCodeNetworkError;
    return [NSError errorWithDomain:BiographyFetcherErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: jl::ns(e.message)}];
}
}

@implementation BiographyFetcher {
    std::unique_ptr<BiographyLookup> _core;
}

+ (instancetype)shared {
    static BiographyFetcher *instance = [[BiographyFetcher alloc] init];
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        const jl::Services &s = jl::biography::services();
        _core = std::make_unique<BiographyLookup>(jl::biography::artistSources(), jl::biography::makeBiographyStore(), s.executor, s.log);
    }
    return self;
}

- (void)fetchBiographyForArtist:(NSString *)artistName
                          force:(BOOL)ignoreCache
                     completion:(BiographyCompletion)completion {
    BiographyCompletion done = [completion copy];
    _core->start(jl::str(artistName), ignoreCache, [done](const jl::Result<Biography> &found) {
        if (found) done([[BiographyData alloc] initWithCore:found.value()], nil);
        else done(nil, errorFrom(found.error()));
    });
}

- (void)cancelCurrentRequest {
    _core->cancel();
}

@end
