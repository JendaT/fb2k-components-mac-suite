//
//  BCWishlist.h
//  The albums on the user's public Bandcamp wishlist: cached on disk (for one profile), refreshed in the
//  background without any login. Albums already bought are left out.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/BCResponseParser.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread whenever the albums or the status text change.
extern NSNotificationName const BCWishlistDidChangeNotification;

@interface BCWishlist : NSObject   // thread-safe reads

+ (instancetype)shared;

/// The wishlist in Bandcamp's order, without the albums in the purchases.
@property (readonly) NSArray<BCAlbum *> *albums;
@property (readonly) NSString *statusText;      // "" when fine
@property (readonly) BOOL refreshing;
/// The profile name in use ("" when none).
@property (readonly) NSString *profile;

- (nullable BCSong *)songForPath:(NSString *)path;
/// The album ("a:<digits>" / "t:<digits>") that holds the song "t:<digits>", nil when it is not on the wishlist.
- (nullable NSString *)albumIdForSongId:(NSString *)songId;

/// Main thread. Takes what the person typed (a name or a bandcamp.com link), keeps the profile name it holds
/// and returns it ("" when there is none). A different profile drops the old wishlist and loads the new one.
/// Only an empty field clears the profile; input that is not a profile changes nothing and returns the profile in use.
- (NSString *)applyProfileInput:(NSString *)typed;

- (void)refresh;
- (void)refreshIfOlderThan:(NSTimeInterval)seconds;
/// Main thread, once, from the initquit hook: loads the saved file and schedules the first refresh.
- (void)startup;
/// Main thread, from on_quit: stops the running refresh; none starts afterwards.
- (void)shutdown;

@end

/// The song of a bandcamp://track/ path: from the purchases, else from the wishlist.
BCSong *_Nullable BCSongForPath(NSString *path);

NS_ASSUME_NONNULL_END
