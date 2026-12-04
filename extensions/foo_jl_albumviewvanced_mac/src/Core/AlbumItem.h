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
/// The selling page's name (label), "" when unknown. Not part of groupKey.
@property (nonatomic, copy) NSString *seller;

@property (nonatomic, copy, readonly) NSString *groupKey;

- (NSArray<NSString *> *)allTrackPaths;
@end

/// Library ordering: artist, then album name (localized, case-insensitive).
FOUNDATION_EXPORT NSComparisonResult AlbumItemCompare(AlbumItem *a, AlbumItem *b);
FOUNDATION_EXPORT NSArray<AlbumItem *> *AlbumItemsSorted(NSArray<AlbumItem *> *albums);

/// Index of the album in `albums` that is the same album as `target` after an update, or NSNotFound.
/// Same identity = artist + album + year. Among several with that identity the one sharing a
/// track path with `target` wins; if none shares a path, the first one does.
FOUNDATION_EXPORT NSInteger AlbumItemsIndexOfSameAlbum(NSArray<AlbumItem *> *albums, AlbumItem *_Nullable target);

NS_ASSUME_NONNULL_END
