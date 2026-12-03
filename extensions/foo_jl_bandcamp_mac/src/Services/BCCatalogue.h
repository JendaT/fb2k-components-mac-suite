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

NS_ASSUME_NONNULL_END
