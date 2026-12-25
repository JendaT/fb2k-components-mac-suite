//
//  ResponseParser.mm
//  foo_jl_tidal_mac
//

#import "ResponseParser.h"
#import "TidalConvert.h"

using jl::Json;
using jl::ns;
using jl::str;

@implementation JLTidalFolderListing

- (instancetype)initWithFolders:(NSArray<JLTidalPlaylistFolder *> *)folders
                  playlistUUIDs:(NSArray<NSString *> *)playlistUUIDs
                         cursor:(NSString *)cursor
             malformedItemCount:(NSInteger)malformedItemCount {
    self = [super init];
    if (self) {
        _folders = [folders copy];
        _playlistUUIDs = [playlistUUIDs copy];
        _cursor = [cursor copy];
        _malformedItemCount = malformedItemCount;
    }
    return self;
}

@end

@implementation JLTidalListingPage

- (instancetype)initWithEntries:(NSArray *)entries itemCount:(NSInteger)itemCount total:(NSInteger)total {
    self = [super init];
    if (self) {
        _entries = [entries copy];
        _itemCount = itemCount;
        _total = total;
    }
    return self;
}

@end

// `read` applied to an answer, which may be nil or of any type.
template <class Read> static auto answer(id json, Read read) {
    return tidal::raising([&] {
        const Json value = tidal::jsonFrom(json);
        return read(&value);
    });
}

static NSArray<JLTidalPlaylistFolder *> *folderModels(const std::vector<tidal::PlaylistFolder> &folders) {
    NSMutableArray<JLTidalPlaylistFolder *> *out = [NSMutableArray arrayWithCapacity:folders.size()];
    for (const tidal::PlaylistFolder &folder : folders) [out addObject:[[JLTidalPlaylistFolder alloc] initWithCore:folder]];
    return [out copy];
}

static NSArray<NSString *> *strings(const std::vector<std::string> &list) {
    return ns(std::span<const std::string>(list));
}

static JLTidalSession *sessionOrNil(std::optional<tidal::Session> session) {
    return session ? [[JLTidalSession alloc] initWithCore:*std::move(session)] : nil;
}

template <class Model, class Wrap>
static JLTidalListingPage *pageOrNil(const std::optional<tidal::ListingPage<Model>> &page, Wrap wrap) {
    if (!page) return nil;
    return [[JLTidalListingPage alloc] initWithEntries:wrap(page->entries) itemCount:page->itemCount total:page->total];
}

@implementation JLTidalResponseParser

+ (NSArray<NSString *> *)trackIDsFromJSONAPIData:(id)data {
    return strings(answer(data, tidal::readDataIds));
}

#pragma mark - OAuth token responses

+ (JLTidalSession *)sessionFromTokenResponse:(NSDictionary *)json
                                  clientKind:(JLTidalClientKind)clientKind {
    return sessionOrNil(answer(json, [&](const Json *value) {
        return tidal::readTokenAnswer(*value, static_cast<tidal::ClientKind>(clientKind), tidal::wallNow());
    }));
}

+ (JLTidalSession *)sessionFromRefreshResponse:(NSDictionary *)json
                                currentSession:(JLTidalSession *)currentSession {
    return [self sessionFromRefreshResponse:json
                             currentSession:currentSession
                                 clientKind:currentSession.clientKind];
}

+ (JLTidalSession *)sessionFromRefreshResponse:(NSDictionary *)json
                                currentSession:(JLTidalSession *)currentSession
                                    clientKind:(JLTidalClientKind)clientKind {
    // Without a current session the new one has no user, and an empty refresh
    // token if the answer brings none.
    const tidal::Session current = currentSession ? currentSession.core : tidal::Session{};
    return sessionOrNil(answer(json, [&](const Json *value) {
        return tidal::readRefreshAnswer(*value, current, static_cast<tidal::ClientKind>(clientKind), tidal::wallNow());
    }));
}

+ (JLTidalSession *)session:(JLTidalSession *)session
    byApplyingSessionsResponse:(id)json {
    if (!session) return nil;
    return sessionOrNil(answer(json, [&](const Json *value) { return tidal::readSessionsAnswer(value, session.core); }))
        ?: session;
}

#pragma mark - Item lists

+ (NSArray<JLTidalTrack *> *)tracksFromItems:(NSArray *)items { return JLTidalTracks(answer(items, tidal::readTracks)); }

+ (NSArray<JLTidalAlbum *> *)albumsFromItems:(NSArray *)items { return JLTidalAlbums(answer(items, tidal::readAlbums)); }

+ (JLTidalListingPage *)trackPageFromResponse:(id)json strict:(BOOL)strict {
    return pageOrNil(answer(json, [&](const Json *value) { return tidal::readTrackPage(value, strict); }), JLTidalTracks);
}

+ (JLTidalListingPage *)albumPageFromResponse:(id)json strict:(BOOL)strict {
    return pageOrNil(answer(json, [&](const Json *value) { return tidal::readAlbumPage(value, strict); }), JLTidalAlbums);
}

+ (JLTidalListingPage *)playlistPageFromResponse:(id)json strict:(BOOL)strict {
    return pageOrNil(answer(json, [&](const Json *value) { return tidal::readPlaylistPage(value, strict); }),
                     JLTidalPlaylists);
}

#pragma mark - v2 folders listing

+ (JLTidalFolderListing *)folderListingFromResponse:(id)json {
    const auto listing = answer(json, tidal::readFolderListing);
    if (!listing) return nil;
    return [[JLTidalFolderListing alloc] initWithFolders:folderModels(listing->folders)
                                           playlistUUIDs:strings(listing->playlistUuids)
                                                  cursor:tidal::nsOrNil(listing->cursor)
                                      malformedItemCount:listing->malformedItemCount];
}

+ (NSArray<JLTidalTrack *> *)tracksFromItems:(NSArray *)items
                               matchingISRC:(NSString *)isrc {
    return JLTidalTracks(answer(items, [&](const Json *value) { return tidal::readTracksWithIsrc(value, str(isrc)); }));
}

@end
