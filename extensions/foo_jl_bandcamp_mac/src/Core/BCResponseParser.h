//
//  BCResponseParser.h
//  Bandcamp's Subsonic answers turned into model objects (Foundation only).
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BCResult) {
    BCResultOK,
    BCResultBadLogin,
    BCResultUnsupported,
    BCResultServerError,
    BCResultOffline,
    BCResultRateLimited,   // HTTP 429 from a public bandcamp.com request
};

@interface BCSong : NSObject
@property (nonatomic, copy) NSString *songId;   // "t:<digits>"
@property (nonatomic, copy) NSString *path;     // "bandcamp://track/<digits>"
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *albumArtist; // the album's artist
// What Bandcamp sent. title, artist and albumArtist above are the display names made from these.
@property (nonatomic, copy) NSString *rawTitle;
@property (nonatomic, copy) NSString *rawArtist;
@property (nonatomic, copy) NSString *rawAlbumArtist;
@property (nonatomic, copy) NSString *coverArt;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *year;
@property (nonatomic) NSInteger number;
@property (nonatomic) double duration;
@property (nonatomic) long long size;
@end

@interface BCAlbum : NSObject
@property (nonatomic, copy) NSString *albumId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *coverArt;
@property (nonatomic, copy) NSString *genre;
// What Bandcamp sent; title and artist are the display names made from these.
@property (nonatomic, copy) NSString *rawTitle;
@property (nonatomic, copy) NSString *rawArtist;
@property (nonatomic, copy) NSString *labelName;  // selling page's name, "" when unknown
@property (nonatomic, copy) NSString *pageURL;    // public Bandcamp page (https, no login), "" when unknown
@property (nonatomic, copy) NSString *year;     // first non-empty song year
@property (nonatomic, copy) NSString *created;
@property (nonatomic) NSInteger songCount;      // as reported by the list call
@property (nonatomic, copy) NSArray<BCSong *> *songs;
@end

// What the public album details say about the seller and the page.
@interface BCSellerInfo : NSObject
@property (nonatomic, copy) NSString *name;     // "" when unknown
@property (nonatomic, copy) NSString *pageURL;  // checked by +validPageURL:, "" when unusable
@end

@interface BCResponseParser : NSObject
// 500 = BadLogin; 200 without "subsonic-response" = Unsupported; non-JSON = ServerError.
+ (BCResult)resultForStatus:(NSInteger)status data:(nullable NSData *)data;
// Songs are empty. nil when the data is not a valid list answer.
+ (nullable NSArray<BCAlbum *> *)albumsFromListData:(NSData *)data;
+ (nullable BCAlbum *)albumFromData:(NSData *)data;
// A copy (the argument is never changed) whose display names are made from the raw ones with
// the given label name (nil or "" when unknown).
+ (BCAlbum *)albumWithDisplayNames:(BCAlbum *)album label:(nullable NSString *)label;
// Same, with the page URL set explicitly (the other form keeps the album's).
+ (BCAlbum *)albumWithDisplayNames:(BCAlbum *)album label:(nullable NSString *)label pageURL:(nullable NSString *)pageURL;
// Seller name and page from a public album-details answer; nil when the answer has neither a seller name nor a usable page URL.
+ (nullable BCSellerInfo *)sellerInfoFromData:(NSData *)data;
// The URL when its scheme is https, it has a host and no user, password or port; else "".
+ (NSString *)validPageURL:(nullable NSString *)url;
@end

NS_ASSUME_NONNULL_END
