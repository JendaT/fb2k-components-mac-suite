//
//  BCRemoteAlbums.mm
//  Registers the shared service `jl_remote_albums` and the hooks that keep the match current.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/jl_remote_albums_api.h"
#import "../Services/BCResolver.h"
#import "../Services/BCCatalogue.h"
#import "../Services/BCWishlist.h"
#import "../Services/BCStreamStore.h"

// Posts JL_REMOTE_REFRESH_STATE_NOTIFICATION when either list starts or stops loading. Main thread.
@interface BCRefreshStateRelay : NSObject
@end

@implementation BCRefreshStateRelay {
    BOOL _purchases, _wishlist;
}
+ (instancetype)shared {
    static BCRefreshStateRelay *r;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [[BCRefreshStateRelay alloc] init]; });
    return r;
}
- (void)start {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(changed:) name:BCCatalogueDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(changed:) name:BCWishlistDidChangeNotification object:nil];
}
- (void)stop { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)changed:(NSNotification *)note {
    const BOOL purchases = BCCatalogue.shared.refreshing, wishlist = BCWishlist.shared.refreshing;
    if (purchases == _purchases && wishlist == _wishlist) return;
    _purchases = purchases;
    _wishlist = wishlist;
    [NSNotificationCenter.defaultCenter postNotificationName:JL_REMOTE_REFRESH_STATE_NOTIFICATION object:nil];
}
@end

namespace {

// Main thread only, as the interface says.
class bc_remote_albums_impl : public jl_remote_albums {
public:
    service_ptr albums() override {
        @autoreleasepool { return fb2k::wrapNSObject(BCResolver.shared.albums); }
    }
    fb2k::stringRef status_text() override {
        @autoreleasepool { return fb2k::makeString(BCResolver.shared.statusText.UTF8String); }
    }
    void refresh_if_stale() override {
        @autoreleasepool { [BCCatalogue.shared refreshIfOlderThan:600]; }
    }
    void preload(service_ptr paths) override {
        @autoreleasepool {
            id list = fb2k::unwrapNSObject(paths);
            if ([list isKindOfClass:NSArray.class]) [BCStreamStore.shared preloadPaths:list];
        }
    }
};
FB2K_SERVICE_FACTORY(bc_remote_albums_impl);

// Main thread only, as the interface says. Albums arrive matched with the library by BCResolver.
class bc_remote_wishlist_impl : public jl_remote_wishlist {
public:
    service_ptr albums() override {
        @autoreleasepool { return fb2k::wrapNSObject(BCResolver.shared.wishlistAlbums); }
    }
    fb2k::stringRef status_text() override {
        @autoreleasepool { return fb2k::makeString(BCResolver.shared.wishlistStatusText.UTF8String); }
    }
    void refresh_if_stale() override {
        @autoreleasepool { [BCWishlist.shared refreshIfOlderThan:600]; }
    }
};
FB2K_SERVICE_FACTORY(bc_remote_wishlist_impl);

class bc_remote_refresh_impl : public jl_remote_refresh {
public:
    void refresh(int which) override {
        @autoreleasepool {
            if (which == wishlist) [BCWishlist.shared refresh];
            else [BCCatalogue.shared refresh];
        }
    }
    bool refreshing(int which) override {
        @autoreleasepool { return which == wishlist ? BCWishlist.shared.refreshing : BCCatalogue.shared.refreshing; }
    }
};
FB2K_SERVICE_FACTORY(bc_remote_refresh_impl);

// Library callbacks can arrive for thousands of items at once: only restart the timer.
class bc_library_callback : public library_callback {
public:
    void on_items_added(metadb_handle_list_cref) override { changed(); }
    void on_items_removed(metadb_handle_list_cref) override { changed(); }
    void on_items_modified(metadb_handle_list_cref) override { changed(); }
private:
    static void changed() { @autoreleasepool { [BCResolver.shared libraryChanged]; } }
};
FB2K_SERVICE_FACTORY(bc_library_callback);

class bc_resolver_initquit : public initquit {
public:
    void on_init() override { @autoreleasepool { [BCResolver.shared start]; [BCRefreshStateRelay.shared start]; } }
    void on_quit() override { @autoreleasepool { [BCRefreshStateRelay.shared stop]; [BCResolver.shared shutdown]; } }
};
FB2K_SERVICE_FACTORY(bc_resolver_initquit);

}  // namespace
