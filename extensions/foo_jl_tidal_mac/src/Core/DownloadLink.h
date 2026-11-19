//
//  DownloadLink.h
//  foo_jl_tidal_mac
//
//  Pure logic that ties playlist entries to the files the saver downloads:
//  the save key a playlist path stands for. Foundation-only (plus the
//  Foundation-only URL parser), so it compiles standalone for unit tests
//  (Tests/DownloadLinkTests.mm). Playlist and metadb access stay in the
//  callers.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalDownloadLink : NSObject

/// The saver's key for a playlist path: "<trackID>" for an unpinned track,
/// "<trackID>|<QUALITY>" for one pinned with ?q=, so a pinned entry is saved
/// at the tier it plays at. nil for anything that is not a TIDAL track
/// (albums, playlists, local files). Web track links count as tracks.
+ (nullable NSString *)saveKeyForPath:(nullable NSString *)path;

@end

NS_ASSUME_NONNULL_END
