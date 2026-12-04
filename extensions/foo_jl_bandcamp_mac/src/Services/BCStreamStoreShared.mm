//
//  BCStreamStoreShared.mm
//  The component's store: BCClient as the source, foobar2000's console as the log.
//  Kept apart so BCStreamStore itself builds in the standalone tests.
//

#import "BCStreamStore.h"
#import "../API/BCClient.h"
#import "BCCatalogue.h"
#import "BCWishlist.h"
#include "../Core/LinkCore.h"
#include "../fb2k_sdk.h"

@interface BCClientSource : NSObject <BCStreamSource>
@end

@implementation BCClientSource

// Asked once when a song is opened or preloaded. A song in the purchases streams through the login ("t:");
// any other (a wishlist song) through its public link ("w:").
- (NSString *)streamKeyForSong:(NSString *)songId {
    const std::string path = bclink::trackPath(songId.UTF8String ?: "");
    if (path.empty()) return @"";
    if ([BCCatalogue.shared songForPath:[NSString stringWithUTF8String:path.c_str()]] != nil) return songId;
    return [NSString stringWithUTF8String:bclink::publicKey(songId.UTF8String).c_str()];
}

// The key alone decides; the login is never used for a "w:" key.
- (BCResult)resolveLinkForSong:(NSString *)key playback:(BOOL)playback url:(NSString **)url
                  isCancelled:(BOOL (^)(void))cancelled {
    const std::string k = key.UTF8String ?: "";
    if (bclink::isLoginKey(k))
        return [BCClient.shared resolveRedirect:@"stream" songOrCoverId:key url:url isCancelled:cancelled];
    const std::string id = bclink::songIdFromPublicKey(k);
    if (id.empty()) return BCResultUnsupported;
    NSString *songId = [NSString stringWithUTF8String:id.c_str()];
    // The songs of one wishlist album share one details call.
    return [BCClient.shared publicSongLink:songId album:[BCWishlist.shared albumIdForSongId:songId] playback:playback
                                       url:url isCancelled:cancelled];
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
