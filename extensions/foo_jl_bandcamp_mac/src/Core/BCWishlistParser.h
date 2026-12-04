//
//  BCWishlistParser.h
//  Bandcamp's public wishlist answers turned into model objects (Foundation only).
//

#pragma once

#import "BCResponseParser.h"

NS_ASSUME_NONNULL_BEGIN

// What the public profile page says.
@interface BCWishlistPage : NSObject
@property (nonatomic, copy) NSString *fanId;        // digits, "" when the page has none
@property (nonatomic) NSInteger itemCount;          // -1 when the page did not say
@property (nonatomic) BOOL hidden;                  // the wishlist is private
@end

// One entry of the wishlist list call.
@interface BCWishlistItem : NSObject
@property (nonatomic, copy) NSString *key;          // "a:<digits>" or "t:<digits>", also the album id
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic) NSInteger streamable;         // songs that can be streamed, -1 when unknown
@end

@interface BCWishlistList : NSObject
@property (nonatomic, copy) NSArray<BCWishlistItem *> *items;
@property (nonatomic) BOOL more;
@property (nonatomic, copy) NSString *lastToken;    // "" when absent
@end

@interface BCWishlistParser : NSObject
// The profile page's data-blob (HTML-escaped JSON in the element with id="pagedata"); nil when it is missing.
+ (nullable BCWishlistPage *)pageFromHTML:(NSData *)html;
// nil when the data has no item list. Items of other kinds or without a numeric id are left out.
+ (nullable BCWishlistList *)listFromData:(NSData *)data;
// Public tralbum details of `key` ("a:<digits>" / "t:<digits>") as an album whose songs are the streamable ones
// (a song without an mp3-128 link is left out); display names, seller (band.name) and page are set. The album id is
// `key`. nil when the answer is not that item's details.
+ (nullable BCAlbum *)albumFromDetailsData:(NSData *)data key:(NSString *)key;
// The mp3-128 link of song `songId` ("t:<digits>") in a details answer; "" when there is none.
+ (NSString *)streamingURLFromDetailsData:(NSData *)data songId:(NSString *)songId;
// The mp3-128 links of all songs in a details answer, by song id ("t:<digits>"); songs without a link or marked
// not streamable are left out. Empty when the answer is not details.
+ (NSDictionary<NSString *, NSString *> *)streamingURLsFromDetailsData:(NSData *)data;
// Decodes the entities of an HTML attribute value.
+ (NSString *)htmlUnescape:(NSString *)s;
@end

NS_ASSUME_NONNULL_END
