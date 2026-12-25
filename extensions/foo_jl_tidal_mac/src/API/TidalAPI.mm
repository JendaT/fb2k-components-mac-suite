//
//  TidalAPI.mm
//  foo_jl_tidal_mac
//

#import "TidalAPI.h"
#import "../../../../shared/mac/Services.h"
#import "../Core/TidalConvert.h"
#import "../Core/TidalErrors.h"
#import "../Core/TidalModels.h"
#import "SharedRateLimiter.h"
#import "TidalAPIPrivate.h"
#import "TidalAPITesting.h"
#import "TidalHttpClient.h"
#include "tidal/ApiClient.h"
#include "tidal/TidalLog.h"

using jl::ns;
using jl::optStr;
using jl::str;
using tidal::Done;
using tidal::Failure;

namespace {

NSError *errorOrNil(const std::optional<Failure> &failure) { return failure ? JLTidalErrorFrom(*failure) : nil; }

/// A completion for the core: `wrap` makes its object.
template <class T, class Completion, class Wrap> Done<T> done(Completion completion, Wrap wrap) {
    const Completion kept = [completion copy];
    return [kept, wrap](const T *result, const std::optional<Failure> &failure) {
        kept(result ? wrap(*result) : nil, errorOrNil(failure));
    };
}

Done<tidal::ListOf<tidal::Track>> done(JLTidalTracksCompletion completion) {
    return done<tidal::ListOf<tidal::Track>>(completion, JLTidalTracks);
}

Done<tidal::ListOf<tidal::Album>> done(JLTidalAlbumsCompletion completion) {
    return done<tidal::ListOf<tidal::Album>>(completion, JLTidalAlbums);
}

Done<tidal::Session> done(JLTidalSessionCompletion completion) {
    return done<tidal::Session>(completion, [](const tidal::Session &s) { return [[JLTidalSession alloc] initWithCore:s]; });
}

Done<jl::Json> done(JLTidalDataCompletion completion) {
    return done<jl::Json>(completion, [](const jl::Json &json) { return (NSDictionary *)tidal::foundationFrom(json); });
}

tidal::ApiClient::Finished finished(JLTidalBoolCompletion completion) {
    const JLTidalBoolCompletion kept = [completion copy];
    return [kept](const std::optional<Failure> &failure) { kept(!failure, errorOrNil(failure)); };
}

JLTidalRequestHandle *handle(tidal::ApiClient::Handle core) {
    return core ? [[JLTidalRequestHandle alloc] initWithCore:std::move(core)] : nil;
}

JLTidalOperationHandle *handle(tidal::ApiClient::Operation core) {
    return [[JLTidalOperationHandle alloc] initWithCore:std::move(core)];
}

NSURL *urlFrom(const std::string &text) { return [NSURL URLWithString:ns(text)]; }

/// Never destroyed: a request may give its slot back while the process exits.
const std::shared_ptr<tidal::ApiGates> &sharedGates() {
    static const auto *const gates = new std::shared_ptr<tidal::ApiGates>(std::make_shared<tidal::ApiGates>());
    return *gates;
}

}

@implementation JLTidalDeviceCode

- (instancetype)initWithDeviceCode:(NSString *)deviceCode
                          userCode:(NSString *)userCode
                   verificationURI:(NSURL *)verificationURI
           verificationURIComplete:(NSURL *)verificationURIComplete
                         expiresIn:(NSTimeInterval)expiresIn
                          interval:(NSTimeInterval)interval {
    self = [super init];
    if (self) {
        _deviceCode = [deviceCode copy];
        _userCode = [userCode copy];
        _verificationURI = [verificationURI copy];
        _verificationURIComplete = [verificationURIComplete copy];
        _expiresIn = expiresIn;
        _interval = interval;
    }
    return self;
}

@end

@implementation JLTidalAPI {
    std::shared_ptr<tidal::SessionHttpClient> _http;
    std::unique_ptr<const tidal::ApiClient> _client;
    BOOL _isSourceClient;
}

+ (instancetype)shared {
    static JLTidalAPI *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = 30;
        config.timeoutIntervalForResource = 60;
        instance = [[JLTidalAPI alloc] initWithSessionConfiguration:config];
    });
    return instance;
}

- (instancetype)initWithSessionConfiguration:(NSURLSessionConfiguration *)configuration {
    self = [super init];
    if (self) {
        _http = std::make_shared<tidal::SessionHttpClient>(configuration);
        _client = std::make_unique<const tidal::ApiClient>(tidal::ApiServices{.http = _http,
                                                                              .executor = jl::makeExecutor(),
                                                                              .clock = jl::makeClock(),
                                                                              .limiter = tidal::sharedRateLimiter(),
                                                                              .gates = sharedGates()});
    }
    return self;
}

- (instancetype)initAsSourceClientOf:(JLTidalAPI *)owner {
    self = [super init];
    if (self) {
        _http = owner->_http;
        _client = std::make_unique<const tidal::ApiClient>(owner->_client->sourceClient());
        _isSourceClient = YES;
    }
    return self;
}

- (JLTidalAPI *)sourceClient { return _isSourceClient ? self : [[JLTidalAPI alloc] initAsSourceClientOf:self]; }

- (JLTidalSession *)session {
    const auto session = _client->session();
    return session ? [[JLTidalSession alloc] initWithCore:*session] : nil;
}

- (void)setTokenRefreshHandler:(void (^)(BOOL, void (^)(BOOL)))handler {
    tidal::RefreshHandler core;
    if (handler) {
        void (^const kept)(BOOL, void (^)(BOOL)) = [handler copy];
        core = [kept](bool force, std::function<void(bool)> refreshed) {
            kept(force, ^(BOOL success) { refreshed(success); });
        };
    }
    _client->setRefreshHandler(std::move(core));
}

- (void)setAlbumNoter:(JLTidalAlbumNoter)noter {
    tidal::AlbumNoter core;
    if (noter) {
        const JLTidalAlbumNoter kept = [noter copy];
        core = [kept](const tidal::ListOf<tidal::Album> &albums) { kept(JLTidalAlbums(albums)); };
    }
    _client->setAlbumNoter(std::move(core));
}

- (void)cancelAllRequests {
    _client->close();
    _http->close();
    tidal::logDebug("API session invalidated");
}

#pragma mark - OAuth

- (void)requestDeviceCodeWithCompletion:(JLTidalDeviceCodeCompletion)completion {
    _client->requestDeviceCode(done<tidal::DeviceCode>(completion, [](const tidal::DeviceCode &code) {
        return [[JLTidalDeviceCode alloc]
                 initWithDeviceCode:ns(code.deviceCode)
                           userCode:ns(code.userCode)
                    verificationURI:urlFrom(code.verificationUrl)
            verificationURIComplete:code.verificationUrlComplete ? urlFrom(*code.verificationUrlComplete) : nil
                          expiresIn:code.expiresIn
                           interval:code.interval];
    }));
}

- (void)pollForTokenWithDeviceCode:(NSString *)deviceCode completion:(JLTidalSessionCompletion)completion {
    _client->pollForToken(str(deviceCode), done(completion));
}

- (void)refreshTokenWithCompletion:(JLTidalSessionCompletion)completion {
    _client->refreshToken(done(completion));
}

- (void)exchangeAuthorizationCode:(NSString *)code
                        pkceState:(const jl::tidal::PkceState &)state
                       completion:(JLTidalSessionCompletion)completion {
    _client->exchangeCode(str(code), state, done(completion));
}

#pragma mark - Tracks

- (void)getPlaybackInfoForTrackID:(NSString *)trackID
                          quality:(JLTidalQuality)quality
                       completion:(JLTidalDataCompletion)completion {
    _client->playbackInfo(str(trackID), JLTidalCoreQuality(quality), done(completion));
}

- (JLTidalRequestHandle *)getTrackMetadataForTrackID:(NSString *)trackID completion:(JLTidalDataCompletion)completion {
    return handle(_client->trackMetadata(str(trackID), done(completion)));
}

- (JLTidalRequestHandle *)getTrackRadioForTrackID:(NSString *)trackID
                                            limit:(NSInteger)limit
                                       completion:(JLTidalTracksCompletion)completion {
    return handle(_client->trackRadio(str(trackID), limit, done(completion)));
}

- (void)getTrackByISRC:(NSString *)isrc completion:(JLTidalTracksCompletion)completion {
    _client->tracksByIsrc(str(isrc), done(completion));
}

#pragma mark - Search

- (JLTidalRequestHandle *)searchTracksWithQuery:(NSString *)query
                                          limit:(NSInteger)limit
                                         offset:(NSInteger)offset
                                     completion:(JLTidalTracksCompletion)completion {
    return handle(_client->searchTracks(str(query), limit, offset, done(completion)));
}

- (JLTidalRequestHandle *)searchAlbumsWithQuery:(NSString *)query
                                          limit:(NSInteger)limit
                                         offset:(NSInteger)offset
                                     completion:(JLTidalAlbumsCompletion)completion {
    return handle(_client->searchAlbums(str(query), limit, offset, done(completion)));
}

- (JLTidalRequestHandle *)searchArtistsWithQuery:(NSString *)query
                                           limit:(NSInteger)limit
                                          offset:(NSInteger)offset
                                      completion:(JLTidalArtistsCompletion)completion {
    return handle(_client->searchArtists(str(query), limit, offset,
                                         done<tidal::ListOf<tidal::Artist>>(completion, JLTidalArtists)));
}

- (JLTidalRequestHandle *)searchWithQuery:(NSString *)query
                                    kinds:(JLTidalSearchKinds)kinds
                                    limit:(NSInteger)limit
                                   offset:(NSInteger)offset
                               completion:(JLTidalSearchResultsCompletion)completion {
    return handle(_client->search(str(query), static_cast<tidal::SearchKinds>(kinds), limit, offset,
                                  done<tidal::SearchResults>(completion, [](const tidal::SearchResults &results) {
                                      return [[JLTidalSearchResults alloc] initWithCore:results];
                                  })));
}

#pragma mark - Albums and artists

- (JLTidalRequestHandle *)getAlbumForAlbumID:(NSString *)albumID completion:(JLTidalAlbumCompletion)completion {
    return handle(_client->album(str(albumID), done<tidal::Album>(completion, [](const tidal::Album &album) {
        return [[JLTidalAlbum alloc] initWithCore:std::make_shared<const tidal::Album>(album)];
    })));
}

- (JLTidalRequestHandle *)getAlbumTracksForAlbumID:(NSString *)albumID
                                             limit:(NSInteger)limit
                                            offset:(NSInteger)offset
                                        completion:(JLTidalTracksCompletion)completion {
    return handle(_client->albumTracks(str(albumID), limit, offset, done(completion)));
}

- (JLTidalOperationHandle *)getAlbumTracksForAlbumID:(NSString *)albumID completion:(JLTidalTracksCompletion)completion {
    return handle(_client->allAlbumTracks(str(albumID), false, done(completion)));
}

- (JLTidalOperationHandle *)getCompleteAlbumTracksForAlbumID:(NSString *)albumID
                                                  completion:(JLTidalTracksCompletion)completion {
    return handle(_client->allAlbumTracks(str(albumID), true, done(completion)));
}

- (JLTidalRequestHandle *)getArtistTopTracksForArtistID:(NSString *)artistID
                                                  limit:(NSInteger)limit
                                             completion:(JLTidalTracksCompletion)completion {
    return handle(_client->artistTopTracks(str(artistID), limit, done(completion)));
}

- (void)getArtistAlbumsForArtistID:(NSString *)artistID
                             limit:(NSInteger)limit
                        completion:(JLTidalAlbumsCompletion)completion {
    _client->artistAlbums(str(artistID), limit, done(completion));
}

#pragma mark - Favorites

- (void)getFavoriteTracksWithLimit:(NSInteger)limit offset:(NSInteger)offset completion:(JLTidalTracksCompletion)completion {
    _client->favoriteTracks(limit, offset, done(completion));
}

- (void)getAllFavoriteTracksWithCompletion:(JLTidalTracksCompletion)completion {
    _client->allFavoriteTracks(done(completion));
}

- (void)getFavoriteAlbumsWithLimit:(NSInteger)limit offset:(NSInteger)offset completion:(JLTidalAlbumsCompletion)completion {
    _client->favoriteAlbums(limit, offset, done(completion));
}

- (void)getAllFavoriteAlbumsWithCompletion:(JLTidalAlbumsCompletion)completion {
    _client->allFavoriteAlbums(done(completion));
}

- (void)addTrackToFavorites:(NSString *)trackID completion:(JLTidalBoolCompletion)completion {
    _client->addFavoriteTrack(str(trackID), finished(completion));
}

- (void)removeTrackFromFavorites:(NSString *)trackID completion:(JLTidalBoolCompletion)completion {
    _client->removeFavoriteTrack(str(trackID), finished(completion));
}

#pragma mark - Playlists

- (void)getUserPlaylistsWithCompletion:(JLTidalPlaylistsCompletion)completion {
    _client->userPlaylists(done<tidal::ListOf<tidal::Playlist>>(completion, JLTidalPlaylists));
}

- (JLTidalRequestHandle *)getPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                   limit:(NSInteger)limit
                                                  offset:(NSInteger)offset
                                              completion:(JLTidalTracksCompletion)completion {
    return handle(_client->playlistTracks(str(playlistUUID), limit, offset, done(completion)));
}

- (JLTidalOperationHandle *)getAllPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                   completion:(JLTidalTracksCompletion)completion {
    return handle(_client->allPlaylistTracks(str(playlistUUID), false, done(completion)));
}

- (JLTidalOperationHandle *)getCompletePlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                        completion:(JLTidalTracksCompletion)completion {
    return handle(_client->allPlaylistTracks(str(playlistUUID), true, done(completion)));
}

- (void)createPlaylistWithTitle:(NSString *)title
                    description:(NSString *)description
                     completion:(JLTidalPlaylistCompletion)completion {
    _client->createPlaylist(str(title ?: @"Untitled"), str(description),
                            done<tidal::Playlist>(completion, [](const tidal::Playlist &playlist) {
                                return [[JLTidalPlaylist alloc] initWithCore:std::make_shared<const tidal::Playlist>(playlist)];
                            }));
}

- (void)addTrackIDs:(NSArray<NSString *> *)trackIDs
       toPlaylistID:(NSString *)playlistUUID
               etag:(NSString *)etag
         completion:(JLTidalBoolCompletion)completion {
    _client->addTracks(jl::strs(trackIDs), str(playlistUUID), str(etag), finished(completion));
}

- (void)removeTrackAtIndices:(NSIndexSet *)indices
              fromPlaylistID:(NSString *)playlistUUID
                        etag:(NSString *)etag
                  completion:(JLTidalBoolCompletion)completion {
    __block std::vector<std::int64_t> indexes;
    [indices enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *) { indexes.push_back((std::int64_t)index); }];
    _client->removeTracks(indexes, str(playlistUUID), str(etag), finished(completion));
}

- (void)deletePlaylistWithID:(NSString *)playlistUUID completion:(JLTidalBoolCompletion)completion {
    _client->deletePlaylist(str(playlistUUID), finished(completion));
}

- (void)getPlaylistETagForID:(NSString *)playlistUUID completion:(JLTidalETagCompletion)completion {
    _client->playlistETag(str(playlistUUID), done<std::string>(completion, [](const std::string &etag) { return ns(etag); }));
}

- (void)getPlaylistFolderTreeWithCompletion:(JLTidalFolderTreeCompletion)completion {
    _client->playlistFolderTree(done<tidal::FolderTree>(completion, [](const tidal::FolderTree &tree) {
        return [[JLTidalFolderTree alloc] initWithCore:tree];
    }));
}

#pragma mark - Tests

+ (NSInteger)requestSlotsInUse { return sharedGates()->shared.inUse(); }

+ (NSInteger)sourceRequestSlotsInUse { return sharedGates()->source.inUse(); }

- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                              completion:(JLTidalDataCompletion)completion {
    const auto json = done(completion);
    return handle(_client->request({.url = str(url.absoluteString), .method = str(method)},
                                   [json](const tidal::ApiAnswer *answer, const std::optional<Failure> &failure) {
                                       json(answer ? &answer->json : nullptr, failure);
                                   }));
}

@end

@implementation JLTidalAPI (SessionOwner)

- (void)updateSession:(JLTidalSession *)session {
    std::optional<tidal::Session> core;
    if (session) core = session.core;
    _client->setSession(std::move(core));
}

@end
