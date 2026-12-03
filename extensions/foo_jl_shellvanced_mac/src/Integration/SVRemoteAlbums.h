//
//  SVRemoteAlbums.h
//  foo_jl_shellvanced_mac
//
//  Read-only view of the albums the Bandcamp component publishes
//  (shared/jl_remote_albums_api.h). Objective-C++ header: import from .mm only.
//  Every function is MAIN THREAD ONLY and returns nil / empty / NO when the component is absent.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread when the service's albums or status change ("fb2k.remoteAlbumsDidChange").
extern NSNotificationName const SVRemoteAlbumsDidChangeNotification;

/// The Bandcamp component is installed.
BOOL SVRemoteAlbumsAvailable(void);

/// Album dictionaries of the service (immutable snapshot), @[] when absent.
NSArray<NSDictionary *> *SVRemoteAlbumList(void);

/// First album matching an album page key (artist, title, year; see shellcore::remoteAlbumMatchesKey).
NSDictionary *_Nullable SVRemoteAlbumForKey(NSString *key);

/// The album whose tracks contain `path` (a bandcamp:// path or a matched local file).
NSDictionary *_Nullable SVRemoteAlbumContainingPath(NSString *path);

/// The page info dictionary {key, title, artist, year, paths} AlbumViewVanced's cards hand over.
NSDictionary<NSString *, id> *SVRemoteAlbumInfo(NSDictionary *album);

/// path -> track dictionary for the streamed (bandcamp://) paths among `paths`.
NSDictionary<NSString *, NSDictionary *> *SVRemoteTracksForPaths(NSArray<NSString *> *paths);

/// Asks the service to refresh when its albums are old. Call when a page opens, never from the change notification.
void SVRemoteRefreshIfStale(void);

/// Asks the service to warm up the streamed songs among `paths`; others are ignored.
void SVRemotePreload(NSArray<NSString *> *paths);

/// Every handle is a streamed song (nothing on disk to show in Finder).
BOOL SVAllHandlesRemote(metadb_handle_list_cref handles);

NS_ASSUME_NONNULL_END
