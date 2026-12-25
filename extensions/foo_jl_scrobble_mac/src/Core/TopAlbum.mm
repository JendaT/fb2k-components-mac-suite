//
//  TopAlbum.mm
//  foo_jl_scrobble
//
//  A chart item of the core for the widget, with Foundation types
//

#import "TopAlbum.h"
#import "CoreBridge.h"

@implementation TopAlbum

+ (instancetype)albumWithItem:(const jl::scrobble::ChartItem &)item {
    TopAlbum *album = [[TopAlbum alloc] init];
    album.name = jl::ns(item.name);
    album.artist = jl::ns(item.artist);
    album.playcount = item.playcount;
    album.rank = item.rank;
    album.imageURL = ScrobbleURL(item.imageUrl);
    album.lastfmURL = ScrobbleURL(item.pageUrl);
    album.mbid = item.musicBrainzId ? jl::ns(*item.musicBrainzId) : nil;
    album.albumName = item.albumName ? jl::ns(*item.albumName) : nil;
    return album;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<TopAlbum: %@ - %@ (%ld plays)>",
            self.artist, self.name, (long)self.playcount];
}

@end
