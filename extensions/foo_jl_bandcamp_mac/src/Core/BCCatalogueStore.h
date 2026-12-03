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
@end

NS_ASSUME_NONNULL_END
