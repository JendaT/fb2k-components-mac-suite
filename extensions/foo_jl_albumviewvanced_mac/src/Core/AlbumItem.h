#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AlbumTrack : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *path;       // fb2k path (e.g. mac-volume://...)
@property (nonatomic, copy) NSString *duration;
@property (nonatomic, copy) NSString *artistName;
@property (nonatomic, assign) NSInteger rating;
@property (nonatomic, assign) NSUInteger trackNumber;
@end

@interface AlbumItem : NSObject
@property (nonatomic, copy) NSString *artistName;
@property (nonatomic, copy) NSString *albumName;
@property (nonatomic, copy) NSString *year;
@property (nonatomic, copy) NSString *artPath;     // fb2k path of first track
@property (nonatomic, strong) NSMutableArray<AlbumTrack *> *tracks;
@property (nonatomic, assign) NSUInteger trackCount;
@property (nonatomic, assign) NSInteger rating;
/// YES when any track is streamed (not a local file), e.g. from the Bandcamp component.
@property (nonatomic, assign) BOOL streams;

@property (nonatomic, copy, readonly) NSString *groupKey;

- (NSArray<NSString *> *)allTrackPaths;
@end

/// Library ordering: artist, then album name (localized, case-insensitive).
FOUNDATION_EXPORT NSComparisonResult AlbumItemCompare(AlbumItem *a, AlbumItem *b);
FOUNDATION_EXPORT NSArray<AlbumItem *> *AlbumItemsSorted(NSArray<AlbumItem *> *albums);

NS_ASSUME_NONNULL_END
