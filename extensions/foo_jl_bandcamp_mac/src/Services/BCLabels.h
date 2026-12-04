//
//  BCLabels.h
//  Whether the selling pages in the public lists (purchases, wishlist) are labels, asked from Bandcamp's public
//  search in the background (no login) and kept on disk for 90 days. Only the seller names already in the lists
//  are sent.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread when some page's label answer changed (during a run at most every 10 answers).
extern NSNotificationName const BCLabelsDidChangeNotification;

@interface BCLabels : NSObject

+ (instancetype)shared;

/// Any thread. Lower-case host of a selling page; YES only when Bandcamp said it is a label.
- (BOOL)isLabelHost:(NSString *)host;

/// Main thread, once, from the initquit hook: loads the saved file and schedules the first run.
- (void)startup;
/// Main thread, from on_quit: stops the running lookup; none starts afterwards.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
