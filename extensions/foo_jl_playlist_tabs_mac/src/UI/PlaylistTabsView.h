//
//  PlaylistTabsView.h
//  foo_jl_playlist_tabs
//
//  Draws the tabs and the "+" button, and passes clicks, drags and menus to
//  the TabsModel, which decides what they do.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playlist_tabs/TabsModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaylistTabsView : NSView

- (instancetype)initWithModel:(jl::playlist_tabs::TabsModel &)model NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// Call it before the model is destroyed: foobar2000 may keep the view longer.
- (void)clearModel;

- (void)showList:(const jl::playlist_tabs::TabList &)list;

@end

NS_ASSUME_NONNULL_END
