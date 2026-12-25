//
//  TidalAPI.h
//  foo_jl_tidal_mac
//
//  HTTP client for Tidal API requests
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalSession.h"
#import "TidalConstants.h"
#import "TidalRequestHandle.h"
#include "tidal/PKCEAuth.h"
#import "../Core/TidalSearchResults.h"

NS_ASSUME_NONNULL_BEGIN

/// Device code response from OAuth device authorization
@interface JLTidalDeviceCode : NSObject
@property (nonatomic, copy, readonly) NSString *deviceCode;
@property (nonatomic, copy, readonly) NSString *userCode;
@property (nonatomic, copy, readonly) NSURL *verificationURI;
@property (nonatomic, copy, readonly, nullable) NSURL *verificationURIComplete;
@property (nonatomic, readonly) NSTimeInterval expiresIn;
@property (nonatomic, readonly) NSTimeInterval interval;

- (instancetype)initWithDeviceCode:(NSString *)deviceCode
                          userCode:(NSString *)userCode
                   verificationURI:(NSURL *)verificationURI
           verificationURIComplete:(nullable NSURL *)verificationURIComplete
                         expiresIn:(NSTimeInterval)expiresIn
                          interval:(NSTimeInterval)interval;
@end

@class JLTidalTrack;
@class JLTidalAlbum;
@class JLTidalArtist;
@class JLTidalPlaylist;
@class JLTidalFolderTree;

/// Completion handlers
typedef void (^JLTidalDeviceCodeCompletion)(JLTidalDeviceCode * _Nullable deviceCode, NSError * _Nullable error);
typedef void (^JLTidalSessionCompletion)(JLTidalSession * _Nullable session, NSError * _Nullable error);
typedef void (^JLTidalDataCompletion)(NSDictionary * _Nullable json, NSError * _Nullable error);
typedef void (^JLTidalTracksCompletion)(NSArray<JLTidalTrack *> * _Nullable tracks, NSError * _Nullable error);
typedef void (^JLTidalAlbumsCompletion)(NSArray<JLTidalAlbum *> * _Nullable albums, NSError * _Nullable error);
typedef void (^JLTidalAlbumCompletion)(JLTidalAlbum * _Nullable album, NSError * _Nullable error);
typedef void (^JLTidalArtistsCompletion)(NSArray<JLTidalArtist *> * _Nullable artists, NSError * _Nullable error);
typedef void (^JLTidalPlaylistsCompletion)(NSArray<JLTidalPlaylist *> * _Nullable playlists, NSError * _Nullable error);
typedef void (^JLTidalPlaylistCompletion)(JLTidalPlaylist * _Nullable playlist, NSError * _Nullable error);
typedef void (^JLTidalFolderTreeCompletion)(JLTidalFolderTree * _Nullable tree, NSError * _Nullable error);
typedef void (^JLTidalBoolCompletion)(BOOL success, NSError * _Nullable error);
typedef void (^JLTidalETagCompletion)(NSString * _Nullable etag, NSError * _Nullable error);
typedef void (^JLTidalSearchResultsCompletion)(JLTidalSearchResults * _Nullable results, NSError * _Nullable error);

/// Told of album records an answer carried.
typedef void (^JLTidalAlbumNoter)(NSArray<JLTidalAlbum *> *albums);

@interface JLTidalAPI : NSObject

/// Shared API client instance
+ (instancetype)shared;

/// Current session. Readonly: JLTidalAuthService is the sole writer
/// (via -updateSession: in TidalAPIPrivate.h).
@property (atomic, strong, readonly, nullable) JLTidalSession *session;

/// Installed once by JLTidalAuthService. Invoked when a request needs a
/// token refresh (expired-session pre-check, 401 retry). Keeps the API
/// layer free of any dependency on the Services layer. The completion
/// must always be called exactly once.
/// Installed by the auth service. `force` asks for a refresh grant to be
/// posted even when the stored token has not locally expired -- the 401 path
/// needs that, because a token the server has already rejected still looks
/// valid to a local clock check.
@property (atomic, copy, nullable) void (^tokenRefreshHandler)(BOOL force, void (^completion)(BOOL success));

/// Installed once, at startup. Called with every album record TIDAL sends (a
/// search's, favourites, an artist's, a single album), on any thread and before
/// that request's own completion.
@property (atomic, copy, nullable) JLTidalAlbumNoter albumNoter;

/// A client for SimPlaylist's search source (TidalSourceProvider's search and
/// resolve). Its requests take a gate of 2 slots of their own and never one of
/// the 4 every other request shares (browser, lookups, album store, sync,
/// decoder), so a search never waits behind those. Everything else is this
/// client's: session, token refresh, album noter, URL session (this client's
/// -cancelAllRequests ends its requests too), rate limiter, retry ladder. Set
/// the session and the handlers here, never on the client returned. Each
/// call returns a new client; they all share the one source gate.
- (JLTidalAPI *)sourceClient;

#pragma mark - OAuth Device Authorization

/// Request device code for OAuth flow
- (void)requestDeviceCodeWithCompletion:(JLTidalDeviceCodeCompletion)completion;

/// Poll for access token using device code
/// Returns JLTidalErrorDeviceCodePending if user hasn't approved yet
- (void)pollForTokenWithDeviceCode:(NSString *)deviceCode
                        completion:(JLTidalSessionCompletion)completion;

/// Refresh the access token with the client that issued the current
/// session (its clientKind). A refresh answered with invalid_client or
/// unauthorized_client is retried once with the other client; the session
/// handed back carries the kind of the client that answered.
- (void)refreshTokenWithCompletion:(JLTidalSessionCompletion)completion;

#pragma mark - OAuth Browser Sign-in (PKCE)

/// Exchange an authorization code from the browser sign-in for tokens.
/// The session handed back has clientKind PKCE; when the token response
/// lacks userId or countryCode they are read from GET /v1/sessions.
/// Errors: NetworkFailure, RateLimited and ServerError are transient (the
/// same code may be tried again); anything else means the code was rejected
/// or used up.
- (void)exchangeAuthorizationCode:(NSString *)code
                        pkceState:(const jl::tidal::PkceState &)state
                       completion:(JLTidalSessionCompletion)completion;

#pragma mark - Track API

/// Get playback info for a track
/// Returns stream URL and manifest information
- (void)getPlaybackInfoForTrackID:(NSString *)trackID
                          quality:(JLTidalQuality)quality
                       completion:(JLTidalDataCompletion)completion;

/// Get track metadata
- (JLTidalRequestHandle *)getTrackMetadataForTrackID:(NSString *)trackID
                                          completion:(JLTidalDataCompletion)completion;

/// Tracks like this one, in TIDAL's order, the track itself first. One page:
/// TIDAL has 100 at most. TrackNotFound when the track has no radio. nil for
/// an empty track ID (completion ran).
- (nullable JLTidalRequestHandle *)getTrackRadioForTrackID:(NSString *)trackID
                                                     limit:(NSInteger)limit
                                                completion:(JLTidalTracksCompletion)completion;

#pragma mark - Search API

// Each returns the request's cancel handle, or nil for an empty query, whose
// completion (an empty list) has already run.

/// Search for tracks
- (nullable JLTidalRequestHandle *)searchTracksWithQuery:(NSString *)query
                                                   limit:(NSInteger)limit
                                                  offset:(NSInteger)offset
                                              completion:(JLTidalTracksCompletion)completion;

/// Search for albums
- (nullable JLTidalRequestHandle *)searchAlbumsWithQuery:(NSString *)query
                                                   limit:(NSInteger)limit
                                                  offset:(NSInteger)offset
                                              completion:(JLTidalAlbumsCompletion)completion;

/// Search for artists
- (nullable JLTidalRequestHandle *)searchArtistsWithQuery:(NSString *)query
                                                    limit:(NSInteger)limit
                                                   offset:(NSInteger)offset
                                               completion:(JLTidalArtistsCompletion)completion;

/// One /v1/search request for every kind in `kinds` (types=TRACKS,ALBUMS,...),
/// `limit` per kind. For a single kind the URL is the per-kind method's. A
/// requested kind whose block the answer lacks is absent from presentKinds.
- (nullable JLTidalRequestHandle *)searchWithQuery:(NSString *)query
                                             kinds:(JLTidalSearchKinds)kinds
                                             limit:(NSInteger)limit
                                            offset:(NSInteger)offset
                                        completion:(JLTidalSearchResultsCompletion)completion;

#pragma mark - Album API

/// One album (GET /v1/albums/<id>): artist, title, release date. A track's
/// own album object carries no artist; this does ("Various Artists" for a
/// compilation). Fails with InvalidResponse when the answer has no id. nil for
/// an unusable album ID (completion ran).
- (nullable JLTidalRequestHandle *)getAlbumForAlbumID:(NSString *)albumID
                                           completion:(JLTidalAlbumCompletion)completion;

/// Get tracks for an album (ordered by track number)
/// One page of an album's tracks. nil for an empty album ID (completion ran).
- (nullable JLTidalRequestHandle *)getAlbumTracksForAlbumID:(NSString *)albumID
                                                      limit:(NSInteger)limit
                                                     offset:(NSInteger)offset
                                                 completion:(JLTidalTracksCompletion)completion;

/// Every page of an album's tracks. Cancelling the handle cancels the page in
/// flight and starts no further page; the completion then reports
/// JLTidalErrorCancelled.
- (JLTidalOperationHandle *)getAlbumTracksForAlbumID:(NSString *)albumID
                                          completion:(JLTidalTracksCompletion)completion;

/// The same for sync: a page without its items, or with an entry that can't be
/// read, fails the fetch instead of giving fewer tracks.
- (JLTidalOperationHandle *)getCompleteAlbumTracksForAlbumID:(NSString *)albumID
                                                  completion:(JLTidalTracksCompletion)completion;

#pragma mark - Artist API

/// Get top tracks for an artist. nil for an empty artist ID (completion ran).
- (nullable JLTidalRequestHandle *)getArtistTopTracksForArtistID:(NSString *)artistID
                                                           limit:(NSInteger)limit
                                                      completion:(JLTidalTracksCompletion)completion;

/// Get albums for an artist
- (void)getArtistAlbumsForArtistID:(NSString *)artistID
                             limit:(NSInteger)limit
                        completion:(JLTidalAlbumsCompletion)completion;

#pragma mark - Favorites API

/// Get user's favorite tracks
- (void)getFavoriteTracksWithLimit:(NSInteger)limit
                            offset:(NSInteger)offset
                        completion:(JLTidalTracksCompletion)completion;

/// Get ALL favorite tracks, paging until a short page. Fails (nil result)
/// on any page error, when the pagination ceiling is hit, when a page has no
/// items or an entry that can't be read, or below the stated total — never returns a partial list as
/// if complete.
- (void)getAllFavoriteTracksWithCompletion:(JLTidalTracksCompletion)completion;

/// Get user's favorite albums
- (void)getFavoriteAlbumsWithLimit:(NSInteger)limit
                            offset:(NSInteger)offset
                        completion:(JLTidalAlbumsCompletion)completion;

/// Get ALL favorite albums, paging until a short page (same failure
/// semantics as getAllFavoriteTracksWithCompletion:).
- (void)getAllFavoriteAlbumsWithCompletion:(JLTidalAlbumsCompletion)completion;

/// Add a track to favorites
- (void)addTrackToFavorites:(NSString *)trackID
                 completion:(JLTidalBoolCompletion)completion;

/// Remove a track from favorites
- (void)removeTrackFromFavorites:(NSString *)trackID
                      completion:(JLTidalBoolCompletion)completion;

#pragma mark - Playlists API

/// Get user's playlists. Pages internally until a short page, so the
/// result is always the complete list (or an error — never truncated). A list
/// with a playlist twice, with fewer than its stated total, or with neither
/// playlists nor a total is read once more from the start, then it is an error.
- (void)getUserPlaylistsWithCompletion:(JLTidalPlaylistsCompletion)completion;

/// Get tracks for a playlist (single page). nil for an empty UUID (completion ran).
- (nullable JLTidalRequestHandle *)getPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                            limit:(NSInteger)limit
                                                           offset:(NSInteger)offset
                                                       completion:(JLTidalTracksCompletion)completion;

/// Get ALL tracks for a playlist, paging until a short page. Entries that
/// can't be read are left out. Cancels like getAlbumTracksForAlbumID:completion:.
- (JLTidalOperationHandle *)getAllPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                   completion:(JLTidalTracksCompletion)completion;

/// The same for sync, with the failure semantics of
/// getAllFavoriteTracksWithCompletion:.
- (JLTidalOperationHandle *)getCompletePlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                        completion:(JLTidalTracksCompletion)completion;

/// Create a new playlist. An answer without the playlist's id is an error.
- (void)createPlaylistWithTitle:(NSString *)title
                    description:(nullable NSString *)description
                     completion:(JLTidalPlaylistCompletion)completion;

/// Add tracks to a playlist (requires ETag for concurrency)
- (void)addTrackIDs:(NSArray<NSString *> *)trackIDs
       toPlaylistID:(NSString *)playlistUUID
               etag:(NSString *)etag
         completion:(JLTidalBoolCompletion)completion;

/// Remove tracks from a playlist by index (requires ETag for concurrency)
- (void)removeTrackAtIndices:(NSIndexSet *)indices
              fromPlaylistID:(NSString *)playlistUUID
                        etag:(NSString *)etag
                  completion:(JLTidalBoolCompletion)completion;

/// Delete a playlist
- (void)deletePlaylistWithID:(NSString *)playlistUUID
                  completion:(JLTidalBoolCompletion)completion;

/// Get the ETag for a playlist (needed before mutations)
- (void)getPlaylistETagForID:(NSString *)playlistUUID
                  completion:(JLTidalETagCompletion)completion;

/// The whole playlist folder tree (v2 API): every folder level, every page.
/// Any failed or incomplete listing fails the whole fetch, never returning a
/// partial tree (see JLTidalFolderTreeWalker).
- (void)getPlaylistFolderTreeWithCompletion:(JLTidalFolderTreeCompletion)completion;

/// Search for a track by ISRC
- (void)getTrackByISRC:(NSString *)isrc
            completion:(JLTidalTracksCompletion)completion;

#pragma mark - Generic Request

/// Cancel every in-flight request and stop accepting new ones. Called from
/// on_quit so a response cannot land after fb2k has torn down the services its
/// completion would touch.
- (void)cancelAllRequests;

/// Completion that also hands back the response headers (for ETag probes).
typedef void (^JLTidalDataHeadersCompletion)(NSDictionary * _Nullable json,
                                             NSDictionary * _Nullable headers,
                                             NSError * _Nullable error);

// Every request form returns the request's cancel handle; callers may ignore
// it. The completion runs exactly once. After a cancel it reports
// JLTidalErrorCancelled: at once for a request in flight, and for one still
// waiting for a request slot as soon as it gets one (it then sends nothing).

/// Make authenticated API request
- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(nullable NSDictionary *)body
                              completion:(JLTidalDataCompletion)completion;

/// Make authenticated API request with extra headers
- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(nullable NSDictionary *)body
                                 headers:(nullable NSDictionary<NSString *, NSString *> *)extraHeaders
                              completion:(JLTidalDataCompletion)completion;

/// As above; `formEncoded` posts the body as application/x-www-form-urlencoded
/// instead of JSON. The v1 mutation endpoints (favorites add, playlist create,
/// playlist items add) bind request parameters and ignore a JSON body.
- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(nullable NSDictionary *)body
                             formEncoded:(BOOL)formEncoded
                                 headers:(nullable NSDictionary<NSString *, NSString *> *)extraHeaders
                              completion:(JLTidalDataCompletion)completion;

/// As above, but the completion also receives the response headers. Used by
/// the ETag probe so it inherits token refresh, rate limiting, countryCode
/// injection, retry and status mapping like every other request.
- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(nullable NSDictionary *)body
                                 headers:(nullable NSDictionary<NSString *, NSString *> *)extraHeaders
                       headersCompletion:(JLTidalDataHeadersCompletion)completion;

@end

NS_ASSUME_NONNULL_END
