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
};

@interface BCSong : NSObject
@property (nonatomic, copy) NSString *songId;   // "t:<digits>"
@property (nonatomic, copy) NSString *path;     // "bandcamp://track/<digits>"
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *albumArtist; // the album's artist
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
@property (nonatomic, copy) NSString *year;     // first non-empty song year
@property (nonatomic, copy) NSString *created;
@property (nonatomic) NSInteger songCount;      // as reported by the list call
@property (nonatomic, copy) NSArray<BCSong *> *songs;
@end

@interface BCResponseParser : NSObject
// 500 = BadLogin; 200 without "subsonic-response" = Unsupported; non-JSON = ServerError.
+ (BCResult)resultForStatus:(NSInteger)status data:(nullable NSData *)data;
// Songs are empty. nil when the data is not a valid list answer.
+ (nullable NSArray<BCAlbum *> *)albumsFromListData:(NSData *)data;
+ (nullable BCAlbum *)albumFromData:(NSData *)data;
@end

NS_ASSUME_NONNULL_END
