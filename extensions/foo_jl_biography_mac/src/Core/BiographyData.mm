//
//  BiographyData.mm
//  foo_jl_biography_mac
//
//  core's biography as an object
//

#import "BiographyData.h"
#import "Bridge.h"

using jl::biography::Biography;

@implementation BiographyData {
    Biography _core;
}

- (instancetype)initWithCore:(Biography)biography {
    self = [super init];
    if (self) {
        _core = std::move(biography);
    }
    return self;
}

- (const Biography &)core {
    return _core;
}

- (NSString *)artistName {
    return jl::ns(_core.artistName);
}

- (NSString *)musicBrainzId {
    return _core.mbid ? jl::ns(*_core.mbid) : nil;
}

- (NSURL *)artistImageURL {
    return _core.imageUrl ? [NSURL URLWithString:jl::ns(*_core.imageUrl)] : nil;
}

- (BOOL)hasBiography {
    return _core.hasBiography();
}

- (BOOL)isStale {
    return _core.stale;
}

@end
