//
//  SVRemoteAlbums.mm
//  foo_jl_shellvanced_mac
//

#import "SVRemoteAlbums.h"
#include "../../../../shared/jl_remote_albums_api.h"   // after the SDK include
#include "../Core/ShellCore.h"

#include "../Core/WishlistCore.h"
#include "../Artists/LabelCore.h"

NSNotificationName const SVRemoteAlbumsDidChangeNotification = JL_REMOTE_ALBUMS_CHANGED_NOTIFICATION;
NSNotificationName const SVWishlistDidChangeNotification = JL_REMOTE_WISHLIST_CHANGED_NOTIFICATION;

static NSString *SVStr(id v) { return [v isKindOfClass:[NSString class]] ? v : @""; }

BOOL SVRemoteAlbumsAvailable(void) {
    try { return jl_remote_albums_get().is_valid(); } catch (...) { return NO; }
}

NSArray<NSDictionary *> *SVRemoteAlbumList(void) {
    try { return jl_remote_albums_list(); } catch (...) { return @[]; }
}

BOOL SVWishlistAvailable(void) {
    try { return jl_remote_wishlist_get().is_valid(); } catch (...) { return NO; }
}

BOOL SVWishlistPageAvailable(void) {
    if (!SVWishlistAvailable()) return NO;
    // Asked of the class, so no second grid is made just to find out.
    Class grid = NSClassFromString(@"AlbumViewVancedController");
    return grid && [grid instancesRespondToSelector:NSSelectorFromString(@"setWishlistSource:")];
}

NSArray<NSDictionary *> *SVWishlistList(void) {
    try { return jl_remote_wishlist_list(); } catch (...) { return @[]; }
}

void SVWishlistRefreshIfStale(void) {
    try {
        jl_remote_wishlist::ptr service = jl_remote_wishlist_get();
        if (service.is_valid()) service->refresh_if_stale();
    } catch (...) {}
}

// Names of the wishlist albums (one per list element), for the pure rules in WishlistCore.h. Main thread; kept until the list changes.
static const std::vector<wishlistcore::Entry> &SVWishlistEntries(void) {
    static NSArray *source;
    static std::vector<wishlistcore::Entry> out;
    NSArray<NSDictionary *> *list = SVWishlistList();
    if (source && source == list) return out;
    source = list;
    out.clear();
    for (NSDictionary *album in list) {
        if (![album isKindOfClass:[NSDictionary class]]) { out.emplace_back(); continue; }
        wishlistcore::Entry e;
        e.artist = SVStr(album[@"artist"]).UTF8String ?: "";
        e.seller = SVStr(album[@"seller"]).UTF8String ?: "";
        e.matched = [album[@"matched"] respondsToSelector:@selector(boolValue)] && [album[@"matched"] boolValue];
        if ([album[@"tracks"] isKindOfClass:[NSArray class]])
            for (NSDictionary *track in album[@"tracks"])
                if ([track isKindOfClass:[NSDictionary class]]) e.trackArtists.push_back(SVStr(track[@"artist"]).UTF8String ?: "");
        out.push_back(std::move(e));
    }
    return out;
}

NSString *SVWishlistNameForArtist(NSString *name) {
    if (name.length == 0) return nil;
    const std::string known = wishlistcore::knownNameFor(name.UTF8String ?: "", SVWishlistEntries());
    return known.empty() ? nil : [NSString stringWithUTF8String:known.c_str()];
}

NSUInteger SVWishlistCountForArtist(NSString *name) {
    if (name.length == 0) return 0;
    return wishlistcore::countFor(name.UTF8String ?: "", SVWishlistEntries());
}

NSArray<NSString *> *SVWishlistOnlyArtists(NSArray<NSString *> *libraryNames) {
    std::set<std::string> keys;
    for (NSString *n in libraryNames) keys.insert(artistnames::artistKey(n.UTF8String ?: ""));
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (const std::string &n : wishlistcore::artistsOnlyInWishlist(SVWishlistEntries(), keys)) {
        NSString *s = [NSString stringWithUTF8String:n.c_str()];
        if (s) [out addObject:s];
    }
    return out;
}

NSArray<NSDictionary *> *SVWishlistAlbumsByArtist(NSString *name) {
    if (name.length == 0) return @[];
    NSArray<NSDictionary *> *list = SVWishlistList();
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (size_t i : wishlistcore::albumsBy(name.UTF8String ?: "", SVWishlistEntries()))
        if (i < list.count) [out addObject:list[i]];
    return out;
}

static NSDictionary *SVAlbumForKeyIn(NSArray<NSDictionary *> *list, const std::string &k) {
    for (NSDictionary *album in list) {
        if (![album isKindOfClass:[NSDictionary class]]) continue;
        if (shellcore::remoteAlbumMatchesKey(k, SVStr(album[@"artist"]).UTF8String,
                                             SVStr(album[@"title"]).UTF8String,
                                             SVStr(album[@"year"]).UTF8String))
            return album;
    }
    return nil;
}

BOOL SVBandcampHasAlbums(void) {
    return SVRemoteAlbumList().count > 0 || SVWishlistList().count > 0;
}

// Labels and wishlist song artists, worked out once per change of the two lists. Main thread.
static void SVEnsureLabelData(NSArray<NSString *> *__autoreleasing *names, NSSet<NSString *> *__autoreleasing *credited) {
    static NSArray *purchases, *wishlist;
    static NSArray<NSString *> *labelNames = @[];
    static NSSet<NSString *> *creditedKeys = [NSSet set];
    NSArray<NSDictionary *> *p = SVRemoteAlbumList(), *w = SVWishlistList();
    if (!(purchases && wishlist && purchases == p && wishlist == w)) {
        purchases = p;
        wishlist = w;
        std::vector<labelcore::SellerAlbum> albums;
        albums.reserve(p.count + w.count);
        NSMutableSet<NSString *> *keys = [NSMutableSet set];
        for (NSArray<NSDictionary *> *list in @[p, w]) {
            for (NSDictionary *album in list) {
                if (![album isKindOfClass:[NSDictionary class]]) continue;
                labelcore::SellerAlbum a;
                a.seller = SVStr(album[@"seller"]).UTF8String ?: "";
                a.artist = SVStr(album[@"artist"]).UTF8String ?: "";
                a.sellerIsLabel = [album[@"sellerIsLabel"] respondsToSelector:@selector(boolValue)] && [album[@"sellerIsLabel"] boolValue];
                if ([album[@"tracks"] isKindOfClass:[NSArray class]]) {
                    for (NSDictionary *track in album[@"tracks"]) {
                        if (![track isKindOfClass:[NSDictionary class]]) continue;
                        const std::string artist = SVStr(track[@"artist"]).UTF8String ?: "";
                        a.trackArtists.push_back(artist);
                        if (list != w) continue;
                        for (const std::string &part : artistnames::splitArtists(artist)) {
                            const std::string k = artistnames::artistKey(part);
                            NSString *ks = k.empty() || artistnames::isVariousArtists(part) ? nil : [NSString stringWithUTF8String:k.c_str()];
                            if (ks) [keys addObject:ks];
                        }
                    }
                }
                albums.push_back(std::move(a));
            }
        }
        NSMutableArray<NSString *> *out = [NSMutableArray array];
        for (const std::string &n : labelcore::labelSellers(albums).names) {
            NSString *s = [NSString stringWithUTF8String:n.c_str()];
            if (s) [out addObject:s];
        }
        labelNames = out;
        creditedKeys = keys;
    }
    if (names) *names = labelNames;
    if (credited) *credited = creditedKeys;
}

NSArray<NSString *> *SVBandcampLabelNames(void) {
    NSArray<NSString *> *names;
    SVEnsureLabelData(&names, nil);
    return names;
}

NSSet<NSString *> *SVWishlistSongArtistKeys(void) {
    NSSet<NSString *> *keys;
    SVEnsureLabelData(nil, &keys);
    return keys;
}

NSDictionary *SVRemoteAlbumForKey(NSString *key) {
    if (key.length == 0) return nil;
    const std::string k = key.UTF8String;
    return SVAlbumForKeyIn(SVRemoteAlbumList(), k) ?: SVAlbumForKeyIn(SVWishlistList(), k);
}

static NSDictionary *SVAlbumContainingPathIn(NSArray<NSDictionary *> *list, NSString *path) {
    for (NSDictionary *album in list) {
        if (![album isKindOfClass:[NSDictionary class]] || ![album[@"tracks"] isKindOfClass:[NSArray class]]) continue;
        for (NSDictionary *track in album[@"tracks"]) {
            if ([track isKindOfClass:[NSDictionary class]] && [SVStr(track[@"path"]) isEqualToString:path]) return album;
        }
    }
    return nil;
}

NSDictionary *SVRemoteAlbumContainingPath(NSString *path) {
    if (path.length == 0) return nil;
    return SVAlbumContainingPathIn(SVRemoteAlbumList(), path) ?: SVAlbumContainingPathIn(SVWishlistList(), path);
}

NSDictionary *SVWishlistAlbumContainingPath(NSString *path) {
    return path.length == 0 ? nil : SVAlbumContainingPathIn(SVWishlistList(), path);
}

NSDictionary<NSString *, id> *SVRemoteAlbumInfo(NSDictionary *album) {
    NSString *artist = SVStr(album[@"artist"]), *title = SVStr(album[@"title"]);
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    BOOL anyLocal = NO;
    if ([album[@"tracks"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *track in album[@"tracks"]) {
            NSString *p = [track isKindOfClass:[NSDictionary class]] ? SVStr(track[@"path"]) : @"";
            if (p.length) [paths addObject:p];
            if (p.length && !shellcore::isRemotePath(p.UTF8String)) anyLocal = YES;
        }
    }
    NSMutableDictionary<NSString *, id> *info = [@{
        @"key": [NSString stringWithFormat:@"%@%s%@", artist, shellcore::kAlbumKeySeparator, title],
        @"title": title,
        @"artist": artist,
        @"year": SVStr(album[@"year"]),
    } mutableCopy];
    // Some songs are local files: no paths, so the page finds the whole local album by its key and adds the streamed ones.
    if (!anyLocal) info[@"paths"] = paths;
    return info;
}

NSDictionary<NSString *, NSDictionary *> *SVRemoteTracksForPaths(NSArray<NSString *> *paths) {
    NSMutableSet<NSString *> *want = [NSMutableSet set];
    for (NSString *p in paths)
        if ([p isKindOfClass:[NSString class]] && shellcore::isRemotePath(p.UTF8String)) [want addObject:p];
    NSMutableDictionary<NSString *, NSDictionary *> *out = [NSMutableDictionary dictionary];
    if (want.count == 0) return out;
    for (NSArray<NSDictionary *> *list in @[SVRemoteAlbumList(), SVWishlistList()]) {   // purchases win
        for (NSDictionary *album in list) {
            if (![album isKindOfClass:[NSDictionary class]] || ![album[@"tracks"] isKindOfClass:[NSArray class]]) continue;
            for (NSDictionary *track in album[@"tracks"]) {
                if (![track isKindOfClass:[NSDictionary class]]) continue;
                NSString *p = SVStr(track[@"path"]);
                if ([want containsObject:p] && !out[p]) out[p] = track;
            }
            if (out.count == want.count) return out;
        }
    }
    return out;
}

void SVRemoteRefreshIfStale(void) {
    try {
        jl_remote_albums::ptr service = jl_remote_albums_get();
        if (service.is_valid()) service->refresh_if_stale();
    } catch (...) {}
}

void SVRemotePreload(NSArray<NSString *> *paths) {
    NSMutableArray<NSString *> *remote = [NSMutableArray array];
    for (NSString *p in paths)
        if ([p isKindOfClass:[NSString class]] && shellcore::isRemotePath(p.UTF8String)) [remote addObject:p];
    if (remote.count == 0) return;
    try {
        jl_remote_albums::ptr service = jl_remote_albums_get();
        if (service.is_valid()) service->preload(fb2k::wrapNSObject([remote copy]));
    } catch (...) {}
}

BOOL SVAllHandlesRemote(metadb_handle_list_cref handles) {
    if (handles.get_count() == 0) return NO;
    for (t_size i = 0; i < handles.get_count(); i++)
        if (!shellcore::isRemotePath(handles[i]->get_path())) return NO;
    return YES;
}
