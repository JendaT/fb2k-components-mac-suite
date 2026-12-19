//
//  PlorgNameCellView.h
//  foo_plorg_mac
//
//  A name in the tree. A playlist that is linked, or that is SimPlaylist's
//  Browser or Now Playing, has a badge at the right end. A link's badge wins.
//

#pragma once

#import <Cocoa/Cocoa.h>

#import "../Integration/PlorgPlaylistRoles.h"

NS_ASSUME_NONNULL_BEGIN

@class PlorgLinkInfo;

@interface PlorgNameCellView : NSTableCellView

// Holds the text's right end to the cell's. The badge moves it.
@property (nonatomic, strong, nullable) NSLayoutConstraint *textTrailing;

// nil = no badge. The badge is only made once there is one to show.
@property (nonatomic, strong, nullable) PlorgLinkInfo *link;

// PlorgPlaylistRoleNone = no role badge.
@property (nonatomic) PlorgPlaylistRole role;

@end

NS_ASSUME_NONNULL_END
