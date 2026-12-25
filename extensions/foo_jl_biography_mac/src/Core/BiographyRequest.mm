//
//  BiographyRequest.mm
//  foo_jl_biography_mac
//
//  Cancellation token for in-flight requests
//

#import "BiographyRequest.h"
#include "common/Executor.h"

@implementation BiographyRequest {
    jl::CancelToken _token;
}

- (instancetype)initWithArtistName:(NSString *)artistName {
    self = [super init];
    if (self) {
        _artistName = [artistName copy];
    }
    return self;
}

- (BOOL)isCancelled {
    return _token.cancelled();
}

- (void)cancel {
    _token.cancel();
}

@end
