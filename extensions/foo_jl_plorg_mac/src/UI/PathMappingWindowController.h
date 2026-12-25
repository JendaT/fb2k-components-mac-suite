//
//  PathMappingWindowController.h
//  foo_plorg_mac
//
//  Path mapping window for importing playlists with drive letter conversion
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "plorg/OldOrganizer.h"

NS_ASSUME_NONNULL_BEGIN

@class PathMappingWindowController;

@protocol PathMappingWindowDelegate <NSObject>
- (void)pathMappingDidComplete:(PathMappingWindowController *)controller
                       mapping:(const jl::plorg::FolderMapping &)mapping;
- (void)pathMappingDidCancel:(PathMappingWindowController *)controller;
@end

@interface PathMappingWindowController : NSWindowController

@property (nonatomic, weak, nullable) id<PathMappingWindowDelegate> delegate;

// Start scanning and show window
- (void)beginScanningWithPlaylistsDir:(NSString *)playlistsDir;

@end

NS_ASSUME_NONNULL_END
