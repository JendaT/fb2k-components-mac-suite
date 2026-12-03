//
//  SVRemoteAlbums.mm
//  foo_jl_shellvanced_mac
//

#import "SVRemoteAlbums.h"
#include "../../../../shared/jl_remote_albums_api.h"   // after the SDK include
#include "../Core/ShellCore.h"

NSNotificationName const SVRemoteAlbumsDidChangeNotification = JL_REMOTE_ALBUMS_CHANGED_NOTIFICATION;

static NSString *SVStr(id v) { return [v isKindOfClass:[NSString class]] ? v : @""; }

BOOL SVRemoteAlbumsAvailable(void) {
    try { return jl_remote_albums_get().is_valid(); } catch (...) { return NO; }
}

NSArray<NSDictionary *> *SVRemoteAlbumList(void) {
    try { return jl_remote_albums_list(); } catch (...) { return @[]; }
}

NSDictionary *SVRemoteAlbumForKey(NSString *key) {
    if (key.length == 0) return nil;
    const std::string k = key.UTF8String;
    for (NSDictionary *album in SVRemoteAlbumList()) {
        if (![album isKindOfClass:[NSDictionary class]]) continue;
        if (shellcore::remoteAlbumMatchesKey(k, SVStr(album[@"artist"]).UTF8String,
                                             SVStr(album[@"title"]).UTF8String,
                                             SVStr(album[@"year"]).UTF8String))
            return album;
    }
    return nil;
}

NSDictionary *SVRemoteAlbumContainingPath(NSString *path) {
    if (path.length == 0) return nil;
    for (NSDictionary *album in SVRemoteAlbumList()) {
        if (![album isKindOfClass:[NSDictionary class]] || ![album[@"tracks"] isKindOfClass:[NSArray class]]) continue;
        for (NSDictionary *track in album[@"tracks"]) {
            if ([track isKindOfClass:[NSDictionary class]] && [SVStr(track[@"path"]) isEqualToString:path]) return album;
        }
    }
    return nil;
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
    for (NSDictionary *album in SVRemoteAlbumList()) {
        if (![album isKindOfClass:[NSDictionary class]] || ![album[@"tracks"] isKindOfClass:[NSArray class]]) continue;
        for (NSDictionary *track in album[@"tracks"]) {
            if (![track isKindOfClass:[NSDictionary class]]) continue;
            NSString *p = SVStr(track[@"path"]);
            if ([want containsObject:p] && !out[p]) out[p] = track;
        }
        if (out.count == want.count) break;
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
