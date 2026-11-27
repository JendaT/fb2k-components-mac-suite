//
//  SVPlaylistPageMenu.h
//  foo_jl_shellvanced_mac
//
//  Context-menu helpers for the playlist page: foobar2000's own context menu
//  as an NSMenu ("More"), the "Add to Playlist" targets and the unique
//  "New Playlist" name. Objective-C++ header. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include <string>
#include <utility>
#include <vector>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

/// foobar2000's full context menu for a set of tracks. Keep the object alive
/// while the menu is open: commands run through the manager it holds.
@interface SVPlaylistFoobarMenu : NSObject
/// Fills `menu` with the context menu for `handles`. NO when nothing was added.
- (BOOL)fillMenu:(NSMenu *)menu forHandles:(metadb_handle_list_cref)handles;
@end

/// The playlist page's row context menu: Play, Play Next, Add to Queue, Remove from Playlist,
/// Add to Playlist ▸, Go to Album, Go to Artist, More ▸ (foobar2000's menu). Holds the target
/// tracks while the menu is open; page actions go back through the blocks.
@interface SVPlaylistRowMenu : NSObject
@property (nonatomic, copy, nullable) void (^onPlay)(NSIndexSet *rows);
@property (nonatomic, copy, nullable) void (^onRemove)(NSIndexSet *rows);
@property (nonatomic, copy, nullable) void (^onOpenAlbum)(NSDictionary<NSString *, id> *info);
@property (nonatomic, copy, nullable) void (^onOpenArtist)(NSString *artist);
/// All items of the shown playlist (Go to Album collects that album's tracks from it).
@property (nonatomic, copy, nullable) metadb_handle_list (^playlistItems)(void);
/// Rebuilds `menu` for the target `rows` / `handles` of the playlist `playlistName`.
- (void)fillMenu:(NSMenu *)menu rows:(NSIndexSet *)rows handles:(metadb_handle_list_cref)handles
    playlistName:(NSString *)playlistName canOpenAlbum:(BOOL)canOpenAlbum canOpenArtist:(BOOL)canOpenArtist;
@end

NS_ASSUME_NONNULL_END

/// {index, name} of every playlist except "Now Playing" and the one named `exclude`.
std::vector<std::pair<t_size, std::string>> SVPlaylistAddTargets(const std::string& exclude);

/// "New Playlist", "New Playlist (2)", ...: the first name no playlist uses.
std::string SVPlaylistUniqueNewName();
