//
//  DownloadLink.h
//  foo_jl_tidal_mac
//
//  Pure logic that ties playlist entries to the files the saver downloads:
//  the save key a playlist path stands for, the TIDAL track a downloaded
//  file stands for (its TIDAL_TRACK_ID tag), and which imported Pull items
//  a downloaded file replaces. Foundation-only (plus the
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

/// The TIDAL track a playlist entry stands for. A tidal:// (or web) track
/// path gives its id and the tag is ignored. Any other path gives
/// `tagValue`, the entry's TIDAL_TRACK_ID tag, when that is a plain numeric
/// id (surrounding whitespace allowed). nil otherwise, including for album
/// and playlist links and for an entry whose info is not loaded (the caller
/// passes nil then).
+ (nullable NSString *)trackIDForPath:(nullable NSString *)path tagValue:(nullable NSString *)tagValue;

/// Pull's Update and Move re-add every track of a synced playlist from
/// TIDAL. A downloaded file that stood in for one of them takes its place
/// again: for each imported item ID, in order, the index into `localIDs` of
/// the local file that replaces it, or NSNotFound to keep the import. The
/// first local file with an ID wins; an ID imported twice gets that file
/// twice. `localIDs` are the TIDAL ids of the playlist's tagged local rows,
/// in playlist order.
+ (NSArray<NSNumber *> *)substitutionIndicesForImportedIDs:(NSArray<NSString *> *)importedIDs
                                                   localIDs:(NSArray<NSString *> *)localIDs;

@end

NS_ASSUME_NONNULL_END
