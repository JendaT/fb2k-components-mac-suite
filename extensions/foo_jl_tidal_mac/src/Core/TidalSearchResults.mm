//
//  TidalSearchResults.mm
//  foo_jl_tidal_mac
//

#import "TidalSearchResults.h"
#import "TidalConvert.h"

using jl::Json;
using jl::ns;
using jl::str;

static tidal::SearchKinds coreKinds(JLTidalSearchKinds kinds) { return static_cast<tidal::SearchKinds>(kinds); }

NSString *JLTidalSearchURLString(NSString *baseURL, NSString *encodedQuery,
                                 JLTidalSearchKinds kinds, NSInteger limit, NSInteger offset) {
    return ns(tidal::searchUrl(str(baseURL), str(encodedQuery), coreKinds(kinds), limit, offset));
}

@implementation JLTidalSearchResults {
    tidal::SearchResults _core;
}

- (instancetype)initWithCore:(tidal::SearchResults)core {
    if ((self = [super init])) {
        _core = std::move(core);
        _tracks = JLTidalTracks(_core.tracks.items);
        _albums = JLTidalAlbums(_core.albums.items);
        _artists = JLTidalArtists(_core.artists.items);
        _playlists = JLTidalPlaylists(_core.playlists.items);
    }
    return self;
}

- (const tidal::SearchResults &)core { return _core; }

- (JLTidalSearchKinds)requestedKinds { return _core.requested; }
- (JLTidalSearchKinds)presentKinds { return _core.present; }
- (NSInteger)totalTracks { return _core.tracks.total; }
- (NSInteger)totalAlbums { return _core.albums.total; }
- (NSInteger)totalArtists { return _core.artists.total; }
- (NSInteger)totalPlaylists { return _core.playlists.total; }

+ (instancetype)emptyResultsForKinds:(JLTidalSearchKinds)kinds {
    return [[self alloc] initWithCore:{.requested = coreKinds(kinds)}];
}

+ (instancetype)resultsFromResponse:(id)json kinds:(JLTidalSearchKinds)kinds {
    return [[self alloc] initWithCore:tidal::raising([&] {
        const Json value = tidal::jsonFrom(json);
        return tidal::readSearchResults(&value, coreKinds(kinds));
    })];
}

- (NSUInteger)countForKind:(JLTidalSearchKinds)kind { return _core.count(coreKinds(kind)); }

- (JLTidalSearchResults *)resultsByMergingResults:(JLTidalSearchResults *)other {
    return other ? [[JLTidalSearchResults alloc] initWithCore:_core.mergedWith(other->_core)] : self;
}

@end
