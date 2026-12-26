//
//  PlorgNameCellView.h
//  foo_plorg_mac
//
//  A name in the tree. A playlist that is linked, or that is SimPlaylist's
//  Browser or Now Playing, has a badge at the right end. A link's badge wins.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "plorg/TreeRow.h"

#include <optional>

NS_ASSUME_NONNULL_BEGIN

@interface PlorgNameCellView : NSTableCellView

// Holds the text's right end to the cell's. The badge moves it.
@property (nonatomic, strong, nullable) NSLayoutConstraint *textTrailing;

// The badge's view is only made once there is one to show.
- (void)showBadge:(const std::optional<jl::plorg::NameBadge> &)badge;

@end

NS_ASSUME_NONNULL_END
