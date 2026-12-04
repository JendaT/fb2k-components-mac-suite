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
    void on_init() override { @autoreleasepool { [BCResolver.shared start]; } }
    void on_quit() override { @autoreleasepool { [BCResolver.shared shutdown]; } }
};
FB2K_SERVICE_FACTORY(bc_resolver_initquit);

}  // namespace
