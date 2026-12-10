//
//  PlorgNameCellView.h
//  foo_plorg_mac
//
//  A name in the tree. A playlist that is linked has a badge at the right end.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class PlorgLinkInfo;

@interface PlorgNameCellView : NSTableCellView

// Holds the text's right end to the cell's. The badge moves it.
@property (nonatomic, strong, nullable) NSLayoutConstraint *textTrailing;

// nil = no badge. The badge is only made once there is one to show.
@property (nonatomic, strong, nullable) PlorgLinkInfo *link;

@end

NS_ASSUME_NONNULL_END
