//
//  TidalSearchResults.mm
//  foo_jl_tidal_mac
//

#import "TidalSearchResults.h"
#import "ResponseParser.h"

namespace {

// String literals only, which live for the whole process: no ARC ownership,
// so the table needs no static destructor.
struct KindInfo {
    JLTidalSearchKinds kind;
    __unsafe_unretained NSString *typeName;   // the `types=` token
    __unsafe_unretained NSString *blockKey;   // the response block
};

// Request order of the `types=` value.
const KindInfo kKinds[] = {
    {JLTidalSearchKindTracks,    @"TRACKS",    @"tracks"},
    {JLTidalSearchKindAlbums,    @"ALBUMS",    @"albums"},
    {JLTidalSearchKindArtists,   @"ARTISTS",   @"artists"},
    {JLTidalSearchKindPlaylists, @"PLAYLISTS", @"playlists"},
};

// The block's items, or nil unless the block is a dictionary with an array.
NSArray *blockItems(NSDictionary *block) {
    id items = [block isKindOfClass:[NSDictionary class]] ? block[@"items"] : nil;
    return [items isKindOfClass:[NSArray class]] ? (NSArray *)items : nil;
}

NSInteger blockTotal(NSDictionary *block) {
    if (![block isKindOfClass:[NSDictionary class]]) return -1;
    id total = block[@"totalNumberOfItems"];
    return [total isKindOfClass:[NSNumber class]] ? [total integerValue] : -1;
}

} // namespace

NSUInteger JLTidalSearchKindCount(JLTidalSearchKinds kinds) {
    NSUInteger count = 0;
    for (const KindInfo &info : kKinds) {
        if (kinds & info.kind) ++count;
    }
    return count;
}

NSString *JLTidalSearchTypesParameter(JLTidalSearchKinds kinds) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (const KindInfo &info : kKinds) {
        if (kinds & info.kind) [names addObject:info.typeName];
    }
    return [names componentsJoinedByString:@","];
}

NSString *JLTidalSearchURLString(NSString *baseURL, NSString *encodedQuery,
                                 JLTidalSearchKinds kinds, NSInteger limit, NSInteger offset) {
    return [NSString stringWithFormat:@"%@/v1/search?query=%@&types=%@&limit=%ld&offset=%ld",
            baseURL, encodedQuery, JLTidalSearchTypesParameter(kinds), (long)limit, (long)offset];
}

@implementation JLTidalSearchResults

- (instancetype)initWithRequestedKinds:(JLTidalSearchKinds)requestedKinds
                          presentKinds:(JLTidalSearchKinds)presentKinds
                                tracks:(NSArray<JLTidalTrack *> *)tracks
                                albums:(NSArray<JLTidalAlbum *> *)albums
                               artists:(NSArray<JLTidalArtist *> *)artists
                             playlists:(NSArray<JLTidalPlaylist *> *)playlists
                           totalTracks:(NSInteger)totalTracks
                           totalAlbums:(NSInteger)totalAlbums
                          totalArtists:(NSInteger)totalArtists
                        totalPlaylists:(NSInteger)totalPlaylists {
    if ((self = [super init])) {
        _requestedKinds = requestedKinds;
        _presentKinds = presentKinds;
        _tracks = [tracks copy] ?: @[];
        _albums = [albums copy] ?: @[];
        _artists = [artists copy] ?: @[];
        _playlists = [playlists copy] ?: @[];
        _totalTracks = totalTracks;
        _totalAlbums = totalAlbums;
        _totalArtists = totalArtists;
        _totalPlaylists = totalPlaylists;
    }
    return self;
}

+ (instancetype)emptyResultsForKinds:(JLTidalSearchKinds)kinds {
    return [[self alloc] initWithRequestedKinds:kinds presentKinds:0
                                         tracks:nil albums:nil artists:nil playlists:nil
                                    totalTracks:-1 totalAlbums:-1 totalArtists:-1 totalPlaylists:-1];
}

+ (instancetype)resultsFromResponse:(id)json kinds:(JLTidalSearchKinds)kinds {
    NSDictionary *root = [json isKindOfClass:[NSDictionary class]] ? json : nil;
    JLTidalSearchKinds present = 0;
    NSArray *items[4] = {nil, nil, nil, nil};
    NSInteger totals[4] = {-1, -1, -1, -1};
    for (size_t i = 0; i < 4; ++i) {
        const KindInfo &info = kKinds[i];
        if (!(kinds & info.kind)) continue;
        NSDictionary *block = root[info.blockKey];
        items[i] = blockItems(block);
        if (items[i]) {
            present |= info.kind;
            totals[i] = blockTotal(block);
        }
    }
    return [[self alloc] initWithRequestedKinds:kinds
                                   presentKinds:present
                                         tracks:[JLTidalResponseParser tracksFromItems:items[0]]
                                         albums:[JLTidalResponseParser albumsFromItems:items[1]]
                                        artists:[JLTidalResponseParser artistsFromItems:items[2]]
                                      playlists:[JLTidalResponseParser playlistsFromItems:items[3]]
                                    totalTracks:totals[0]
                                    totalAlbums:totals[1]
                                   totalArtists:totals[2]
                                 totalPlaylists:totals[3]];
}

- (NSUInteger)countForKind:(JLTidalSearchKinds)kind {
    switch (kind) {
        case JLTidalSearchKindTracks:    return self.tracks.count;
        case JLTidalSearchKindAlbums:    return self.albums.count;
        case JLTidalSearchKindArtists:   return self.artists.count;
        case JLTidalSearchKindPlaylists: return self.playlists.count;
        default:                         return 0;
    }
}

- (JLTidalSearchResults *)resultsByMergingResults:(JLTidalSearchResults *)other {
    JLTidalSearchKinds take = other.presentKinds;
    BOOL t = (take & JLTidalSearchKindTracks) != 0;
    BOOL al = (take & JLTidalSearchKindAlbums) != 0;
    BOOL ar = (take & JLTidalSearchKindArtists) != 0;
    BOOL pl = (take & JLTidalSearchKindPlaylists) != 0;
    return [[JLTidalSearchResults alloc]
        initWithRequestedKinds:self.requestedKinds | other.requestedKinds
                  presentKinds:self.presentKinds | take
                        tracks:t ? other.tracks : self.tracks
                        albums:al ? other.albums : self.albums
                       artists:ar ? other.artists : self.artists
                     playlists:pl ? other.playlists : self.playlists
                   totalTracks:t ? other.totalTracks : self.totalTracks
                   totalAlbums:al ? other.totalAlbums : self.totalAlbums
                  totalArtists:ar ? other.totalArtists : self.totalArtists
                totalPlaylists:pl ? other.totalPlaylists : self.totalPlaylists];
}

@end
