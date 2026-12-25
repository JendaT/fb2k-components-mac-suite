//
//  ResponseParser.h
//  foo_jl_tidal_mac
//
//  The readers of tidal/AnswerParser.h for Objective-C, where they are
//  explained. JLTidalAPI hands response dictionaries here.
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"
#import "../API/TidalSession.h"
#include "tidal/AnswerParser.h"

NS_ASSUME_NONNULL_BEGIN

/// One page of a paged listing.
@interface JLTidalListingPage : NSObject
/// The entries that could be read.
@property (nonatomic, copy, readonly) NSArray *entries;
/// Entries the response had, read or not. Paging goes by this count.
@property (nonatomic, readonly) NSInteger itemCount;
/// The response's totalNumberOfItems; -1 when absent.
@property (nonatomic, readonly) NSInteger total;
@end

@interface JLTidalResponseParser : NSObject

/// Extract `data[].id` from a JSON:API collection document (openapi.tidal.com).
/// Non-string ids and malformed entries are skipped.
+ (NSArray<NSString *> *)trackIDsFromJSONAPIData:(nullable id)data;

#pragma mark - OAuth token responses

/// Parse a token response (device-code poll or PKCE code exchange). The
/// session carries `clientKind`, the client that was granted the tokens.
/// Returns nil when access_token or refresh_token is missing.
+ (nullable JLTidalSession *)sessionFromTokenResponse:(NSDictionary *)json
                                           clientKind:(JLTidalClientKind)clientKind;

/// Parse a refresh response, handling refresh-token rotation: Tidal issues
/// a new refresh token with each refresh, revoking the old one; when the
/// response carries none, the current session's token is kept. The client
/// kind is the current session's. Returns nil when access_token is missing.
+ (nullable JLTidalSession *)sessionFromRefreshResponse:(NSDictionary *)json
                                         currentSession:(JLTidalSession *)currentSession;

/// As above, but the new session carries `clientKind`: the client that
/// actually answered the refresh (the invalid_client fallback may have used
/// the other one).
+ (nullable JLTidalSession *)sessionFromRefreshResponse:(NSDictionary *)json
                                         currentSession:(JLTidalSession *)currentSession
                                             clientKind:(JLTidalClientKind)clientKind;

/// `GET /v1/sessions`: fills userId and countryCode where `session` has
/// none. Returns `session` itself when the response adds nothing.
+ (JLTidalSession *)session:(JLTidalSession *)session
    byApplyingSessionsResponse:(nullable id)json;

#pragma mark - Item lists

/// Plain item lists (search results, album/artist/playlist tracks).
+ (NSArray<JLTidalTrack *> *)tracksFromItems:(nullable NSArray *)items;
+ (NSArray<JLTidalAlbum *> *)albumsFromItems:(nullable NSArray *)items;
/// Listing pages, entries wrapped in "item" or not. A video is no track and is
/// left out of a track page. With `strict` the result is nil when `items` is
/// missing or any other entry can't be read: sync removes what a listing
/// doesn't have, so a gap must not pass for a removal. A withdrawn track still
/// has its id and reads as a track.
+ (nullable JLTidalListingPage *)trackPageFromResponse:(nullable id)json strict:(BOOL)strict;
+ (nullable JLTidalListingPage *)albumPageFromResponse:(nullable id)json strict:(BOOL)strict;
+ (nullable JLTidalListingPage *)playlistPageFromResponse:(nullable id)json strict:(BOOL)strict;

/// ISRC lookup goes through the search API, which returns fuzzy matches;
/// keep only tracks whose ISRC equals the requested one exactly.
+ (NSArray<JLTidalTrack *> *)tracksFromItems:(nullable NSArray *)items
                               matchingISRC:(NSString *)isrc;

@end

NS_ASSUME_NONNULL_END
