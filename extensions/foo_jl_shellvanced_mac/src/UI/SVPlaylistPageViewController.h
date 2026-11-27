//
//  SVPlaylistPageViewController.h
//  foo_jl_shellvanced_mac
//
//  Spotify-style playlist page: cover mosaic, name, "N songs · duration",
//  Play / Shuffle / more / filter, and a two-line track list that follows
//  the playlist live. Objective-C header (Cocoa only); the implementation is
//  Objective-C++. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SVPlaylistPageViewController : NSViewController

/// Name of the playlist being shown (nil when nothing is shown or it was deleted).
@property (nonatomic, copy, readonly, nullable) NSString *playlistName;

/// Open the album page. Keys as AlbumViewVanced's open-album dictionary: key, title, artist, year, paths.
@property (nonatomic, copy, nullable) void (^onOpenAlbum)(NSDictionary<NSString *, id> *info);

/// Open the artist page.
@property (nonatomic, copy, nullable) void (^onOpenArtist)(NSString *artist);

/// The shell owns the rename / delete UI; these report the request.
@property (nonatomic, copy, nullable) void (^onRenameRequested)(NSString *name);
@property (nonatomic, copy, nullable) void (^onDeleteRequested)(NSString *name);

/// The track list, for focus handling.
@property (nonatomic, readonly) NSTableView *tableView;

/// Same name as shown: nothing reloads. Another name: rows reload, scroll resets.
/// The hidden "Now Playing" playlist is never shown.
- (void)showPlaylistNamed:(NSString *)name;

/// Opens the in-page filter.
- (void)focusFilter;

@end

NS_ASSUME_NONNULL_END
