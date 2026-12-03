//
//  BCStreamStoreShared.mm
//  The component's store: BCClient as the source, foobar2000's console as the log.
//  Kept apart so BCStreamStore itself builds in the standalone tests.
//

#import "BCStreamStore.h"
#import "../API/BCClient.h"
#include "../fb2k_sdk.h"

@interface BCClientSource : NSObject <BCStreamSource>
@end

@implementation BCClientSource

- (BCResult)resolveLinkForSong:(NSString *)songId url:(NSString **)url isCancelled:(BOOL (^)(void))cancelled {
    return [BCClient.shared resolveRedirect:@"stream" songOrCoverId:songId url:url isCancelled:cancelled];
}

- (BCResult)fetchURL:(NSString *)url first:(uint64_t)first last:(uint64_t)last data:(NSData **)data
           totalSize:(uint64_t *)size httpStatus:(NSInteger *)status isCancelled:(BOOL (^)(void))cancelled {
    return [BCClient.shared fetchURL:url first:first last:last data:data totalSize:size httpStatus:status
                         isCancelled:cancelled];
}

@end

@implementation BCStreamStore (Shared)

+ (instancetype)shared {
    static BCStreamStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[BCStreamStore alloc] initWithSource:[BCClientSource new]];
        store.logger = ^(NSString *message) {
            console::print(message.UTF8String);
        };
    });
    return store;
}

@end

namespace {
// Stops the store's background work while foobar2000's services are still alive.
class bc_stream_initquit : public initquit {
public:
    void on_quit() override { @autoreleasepool { [[BCStreamStore shared] shutdown]; } }
};
FB2K_SERVICE_FACTORY(bc_stream_initquit);
}
