//
//  BCCatalogueStore.h
//  Saved-file format of the catalogue (Foundation only). Loading goes through the response
//  parser, so the saved song keys are the answer's keys ("track", not "number").
//

#pragma once

#import "BCResponseParser.h"

NS_ASSUME_NONNULL_BEGIN

@interface BCCatalogueStore : NSObject
+ (nullable NSData *)dataForAlbums:(NSArray<BCAlbum *> *)albums;
/// nil when the data is not a catalogue file.
+ (nullable NSArray<BCAlbum *> *)albumsFromData:(NSData *)data;
/// Same, for a file that belongs to one wishlist profile: the name is saved with the albums, and
/// `albumsFromData:profile:` returns nil for a file of another profile (or of none).
+ (nullable NSData *)dataForAlbums:(NSArray<BCAlbum *> *)albums profile:(NSString *)profile;
+ (nullable NSArray<BCAlbum *> *)albumsFromData:(NSData *)data profile:(NSString *)profile;
@end

NS_ASSUME_NONNULL_END
