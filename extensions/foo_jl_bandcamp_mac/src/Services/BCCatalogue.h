//
//  BCCatalogue.h
//  The user's Bandcamp collection: cached on disk, refreshed in the background.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/BCResponseParser.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread whenever albums or the status text change.
extern NSNotificationName const BCCatalogueDidChangeNotification;

@interface BCCatalogue : NSObject   // thread-safe reads

+ (instancetype)shared;

@property (readonly) NSArray<BCAlbum *> *albums;
@property (readonly) NSString *statusText;      // "" when fine
@property (readonly) BOOL refreshing;

- (nullable BCSong *)songForPath:(NSString *)path;

- (void)refresh;
- (void)refreshIfOlderThan:(NSTimeInterval)seconds;
/// Drops the albums, deletes the saved file and stops any running refresh from writing.
- (void)clear;
/// Main thread, from on_quit: stops the running refresh and its metadb hints; no refresh starts afterwards.
- (void)shutdown;

@end

/// Any thread. Gives foobar2000 the songs' metadata (on the main thread) so lists show titles without opening a
/// stream. Nothing happens once foobar2000 is quitting.
void BCHintSongsOnMain(NSArray<BCSong *> *songs);

/// Like `BCHintSongsOnMain` for wishlist songs: songs that are in the purchases are left out (checked on the
/// main thread, so a purchase's own hints stay), and a long list is hinted in chunks of about 200 per main-thread turn.
void BCHintWishlistSongsOnMain(NSArray<BCSong *> *songs);

NS_ASSUME_NONNULL_END
