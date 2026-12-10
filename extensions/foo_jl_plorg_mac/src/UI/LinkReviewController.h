//
//  LinkReviewController.h
//  foo_plorg_mac
//
//  The window that shows what updating linked playlists would change, and
//  asks. There is only one.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface PlorgLinkReviewController : NSWindowController

// Called from initquit. From then on it opens by itself when there is
// something new to look at.
+ (void)start;

// linkId: the link to show first.
+ (void)showForLink:(nullable NSString *)linkId;

@end

NS_ASSUME_NONNULL_END
