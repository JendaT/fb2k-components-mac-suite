//
//  PlaylistTabsView.h
//  foo_jl_playlist_tabs
//
//  Draws the tabs and the "+" button. What a click or a menu does is decided
//  in core/playlist_tabs.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playlist_tabs/TabsModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaylistTabsView : NSView

@property (nonatomic, copy, nullable) void (^onClick)(const std::string &playlist, int clicks);
@property (nonatomic, copy, nullable) void (^onMiddleClick)(const std::string &playlist);
@property (nonatomic, copy, nullable) void (^onNew)(void);
// In front of the tab of this index; the number of tabs: to the end
@property (nonatomic, copy, nullable) void (^onMove)(const std::string &playlist, size_t before);
// Tracks or files over a tab, and dropped on it
@property (nonatomic, copy, nullable) BOOL (^canDrop)(const std::string &playlist);
@property (nonatomic, copy, nullable) BOOL (^onDrop)(const std::string &playlist, const jl::playlist_tabs::Drop &what);
// An empty id: beside the tabs
@property (nonatomic, copy, nullable) NSMenu * (^menuFor)(const std::string &playlist);

- (void)showList:(const jl::playlist_tabs::TabList &)list;

@end

NS_ASSUME_NONNULL_END
