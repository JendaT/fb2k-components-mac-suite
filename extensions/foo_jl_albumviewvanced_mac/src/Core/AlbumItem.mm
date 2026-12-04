#import "AlbumItem.h"

@implementation AlbumTrack
@end

@implementation AlbumItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _tracks = [NSMutableArray array];
        _artistName = @"";
        _albumName = @"";
        _year = @"";
        _artPath = @"";
        _seller = @"";
    }
    return self;
}

- (NSString *)groupKey {
    return [NSString stringWithFormat:@"%@||%@", _albumName, _year];
}

- (NSArray<NSString *> *)allTrackPaths {
    NSMutableArray *paths = [NSMutableArray arrayWithCapacity:_tracks.count];
    for (AlbumTrack *t in _tracks) {
        [paths addObject:t.path];
    }
    return paths;
}

@end

NSComparisonResult AlbumItemCompare(AlbumItem *a, AlbumItem *b) {
    NSComparisonResult cmp = [a.artistName localizedCaseInsensitiveCompare:b.artistName];
    if (cmp != NSOrderedSame) return cmp;
    return [a.albumName localizedCaseInsensitiveCompare:b.albumName];
}

NSArray<AlbumItem *> *AlbumItemsSorted(NSArray<AlbumItem *> *albums) {
    return [albums sortedArrayWithOptions:NSSortStable
                          usingComparator:^NSComparisonResult(AlbumItem *a, AlbumItem *b) {
        return AlbumItemCompare(a, b);
    }];
}

NSInteger AlbumItemsIndexOfSameAlbum(NSArray<AlbumItem *> *albums, AlbumItem *target) {
    if (!target) return NSNotFound;
    NSSet<NSString *> *paths = [NSSet setWithArray:[target allTrackPaths]];
    NSInteger first = NSNotFound;
    for (NSUInteger i = 0; i < albums.count; i++) {
        AlbumItem *a = albums[i];
        if (![a.artistName isEqualToString:target.artistName] ||
            ![a.albumName isEqualToString:target.albumName] ||
            ![a.year isEqualToString:target.year]) continue;
        if (first == NSNotFound) first = (NSInteger)i;
        for (AlbumTrack *t in a.tracks) {
            if ([paths containsObject:t.path]) return (NSInteger)i;
        }
    }
    return first;
}
