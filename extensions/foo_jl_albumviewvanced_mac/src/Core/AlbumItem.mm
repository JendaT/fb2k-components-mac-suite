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
