//
//  TidalSharedServices.mm
//  foo_jl_tidal_mac
//
//  The component's search and resolve services and album artist store, wired
//  to the shared API client, the auth service's session and the stream
//  resolver's metadata cache. Kept apart from the services themselves so the unit tests can
//  build those without the fb2k-bound auth service and resolver.
//
//  SimPlaylist's search source gets services on the shared client's
//  -sourceClient: its requests take a request gate of their own, never one of
//  the slots the browser, lookups, sync and playback share.
//

#import "TidalSearchService.h"
#import "TidalResolveService.h"
#import "TidalAlbumArtistStore.h"
#import "TidalAuthService.h"
#import "TidalStreamResolver.h"
#import "../API/TidalAPI.h"

static JLTidalSessionCheck sharedSessionCheck(void) {
    return ^BOOL { return [[JLTidalAuthService shared] hasSession]; };
}

static JLTidalTrackSeeder sharedTrackSeeder(void) {
    return ^(NSArray<JLTidalTrack *> *tracks) {
        [[JLTidalStreamResolver shared] seedMetadataForTracks:tracks];
    };
}

@implementation JLTidalSearchService (Shared)

+ (instancetype)shared {
    static JLTidalSearchService *service;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        service = [[JLTidalSearchService alloc] initWithAPI:[JLTidalAPI shared]
                                               sessionCheck:sharedSessionCheck()
                                                trackSeeder:sharedTrackSeeder()];
    });
    return service;
}

+ (instancetype)sharedForSource {
    static JLTidalSearchService *service;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        service = [[JLTidalSearchService alloc] initWithAPI:[[JLTidalAPI shared] sourceClient]
                                               sessionCheck:sharedSessionCheck()
                                                trackSeeder:sharedTrackSeeder()];
    });
    return service;
}

@end

@implementation JLTidalAlbumArtistStore (Shared)

+ (instancetype)shared {
    static JLTidalAlbumArtistStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[JLTidalAlbumArtistStore alloc] initWithAPI:[JLTidalAPI shared]];
    });
    return store;
}

@end

@implementation JLTidalResolveService (Shared)

+ (instancetype)shared {
    static JLTidalResolveService *service;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        service = [[JLTidalResolveService alloc] initWithAPI:[[JLTidalAPI shared] sourceClient]
                                                sessionCheck:sharedSessionCheck()
                                                 trackSeeder:sharedTrackSeeder()
                                                albumArtists:[JLTidalAlbumArtistStore shared]];
    });
    return service;
}

@end
