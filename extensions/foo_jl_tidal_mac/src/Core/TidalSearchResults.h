//
//  TidalSearchResults.h
//  foo_jl_tidal_mac
//
//  The /v1/search request and its answer: which kinds to ask for, the URL,
//  and the per-kind blocks of the response. Foundation-only, unit-tested
//  standalone (Tests/SearchResultsTests.mm).
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_OPTIONS(NSUInteger, JLTidalSearchKinds) {
    JLTidalSearchKindTracks    = 1u << 0,
    JLTidalSearchKindAlbums    = 1u << 1,
    JLTidalSearchKindArtists   = 1u << 2,
    JLTidalSearchKindPlaylists = 1u << 3,
};

static const JLTidalSearchKinds JLTidalSearchKindsAll =
    JLTidalSearchKindTracks | JLTidalSearchKindAlbums |
    JLTidalSearchKindArtists | JLTidalSearchKindPlaylists;

/// Number of kinds in `kinds` (unknown bits are ignored).
NSUInteger JLTidalSearchKindCount(JLTidalSearchKinds kinds);

/// The `types=` value: TRACKS,ALBUMS,ARTISTS,PLAYLISTS, in that order, for the
/// kinds in `kinds`. Empty for none.
NSString *JLTidalSearchTypesParameter(JLTidalSearchKinds kinds);

/// GET <base>/v1/search?query=<q>&types=<types>&limit=<l>&offset=<o>.
/// `encodedQuery` is already percent-encoded as a query value. For one kind
/// this is the exact URL the per-kind search methods have always sent.
NSString *JLTidalSearchURLString(NSString *baseURL, NSString *encodedQuery,
                                 JLTidalSearchKinds kinds, NSInteger limit, NSInteger offset);

/// One page of a search, per kind. Arrays are never nil.
@interface JLTidalSearchResults : NSObject

/// The kinds the request asked for.
@property (nonatomic, readonly) JLTidalSearchKinds requestedKinds;
/// The requested kinds whose block the response carried (a dictionary with
/// an `items` array). A requested kind missing here has an empty array.
@property (nonatomic, readonly) JLTidalSearchKinds presentKinds;

@property (nonatomic, copy, readonly) NSArray<JLTidalTrack *> *tracks;
@property (nonatomic, copy, readonly) NSArray<JLTidalAlbum *> *albums;
@property (nonatomic, copy, readonly) NSArray<JLTidalArtist *> *artists;
@property (nonatomic, copy, readonly) NSArray<JLTidalPlaylist *> *playlists;

/// `totalNumberOfItems` of each block; -1 when the block or the field is absent.
@property (nonatomic, readonly) NSInteger totalTracks;
@property (nonatomic, readonly) NSInteger totalAlbums;
@property (nonatomic, readonly) NSInteger totalArtists;
@property (nonatomic, readonly) NSInteger totalPlaylists;

- (instancetype)initWithRequestedKinds:(JLTidalSearchKinds)requestedKinds
                          presentKinds:(JLTidalSearchKinds)presentKinds
                                tracks:(nullable NSArray<JLTidalTrack *> *)tracks
                                albums:(nullable NSArray<JLTidalAlbum *> *)albums
                               artists:(nullable NSArray<JLTidalArtist *> *)artists
                             playlists:(nullable NSArray<JLTidalPlaylist *> *)playlists
                           totalTracks:(NSInteger)totalTracks
                           totalAlbums:(NSInteger)totalAlbums
                          totalArtists:(NSInteger)totalArtists
                        totalPlaylists:(NSInteger)totalPlaylists NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

/// No results, nothing present: the answer to an empty query.
+ (instancetype)emptyResultsForKinds:(JLTidalSearchKinds)kinds;

/// Parse a /v1/search response. Only the requested kinds are read; each
/// from its own block ("tracks", "albums", "artists", "playlists").
+ (instancetype)resultsFromResponse:(nullable id)json kinds:(JLTidalSearchKinds)kinds;

/// Number of items parsed for one kind (a single JLTidalSearchKind bit).
- (NSUInteger)countForKind:(JLTidalSearchKinds)kind;

/// These results with `other`'s block taken for every kind `other` carries
/// (its presentKinds). Requested kinds are the union.
- (JLTidalSearchResults *)resultsByMergingResults:(JLTidalSearchResults *)other;

@end

NS_ASSUME_NONNULL_END
