//
//  ApiCalls.h
//  foo_jl_tidal_mac
//
//  The API client's calls against the stub, for the lines in
//  core/tidal/tests/fixtures/requests.tsv: what each one sends, logs and
//  delivers. All names, ids and tokens are invented.
//

#pragma once

#import "../src/API/SharedRateLimiter.h"
#import "../src/Core/TidalErrors.h"
#import "../src/Core/TidalModels.h"
#import "../src/Core/TidalConvert.h"
#import "StubURLProtocol.h"
#include "tidal/TidalLog.h"
#include "tidal/tests/Recorded.h"
#include <algorithm>
#include <functional>
#include <map>
#include <mutex>

namespace apicalls {

namespace recorded = jl::tidal::recorded;
using recorded::Value;
using Texts = std::vector<std::string>;

inline std::mutex g_mutex;
inline Texts g_requests, g_log;

inline std::string text(NSString *s) { return s ? std::string(s.UTF8String) : "~"; }

inline std::string bodyOf(NSURLRequest *r) {
    NSMutableData *data = [NSMutableData dataWithData:r.HTTPBody ?: [NSData data]];
    if (NSInputStream *stream = r.HTTPBodyStream) {
        [stream open];
        uint8_t buffer[4096];
        for (NSInteger n; (n = [stream read:buffer maxLength:sizeof buffer]) > 0;) [data appendBytes:buffer length:(NSUInteger)n];
        [stream close];
    }
    // The fields of a form are in no particular order.
    NSString *form = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return text([[[form componentsSeparatedByString:@"&"] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"&"]);
}

inline std::string requestLine(NSURLRequest *r) {
    std::string out = text(r.HTTPMethod) + " " + text(r.URL.absoluteString);
    for (NSString *name in @[@"Accept", @"Authorization", @"Content-Type", @"If-None-Match"]) {
        if (NSString *value = [r valueForHTTPHeaderField:name]) out += " " + text(name) + "=" + text(value);
    }
    const std::string body = bodyOf(r);
    return body.empty() ? out : out + " " + body;
}

/// "200 {json}", "200 ETag:x {json}" or "fail -1001".
inline StubReply *reply(const std::string &line) {
    NSString *s = @(line.c_str());
    if ([s hasPrefix:@"fail "]) return [StubReply failWithCode:[s substringFromIndex:5].integerValue];
    StubReply *r = [StubReply status:s.integerValue json:nil];
    NSRange space = [s rangeOfString:@" "];
    NSString *rest = space.length ? [s substringFromIndex:NSMaxRange(space)] : @"";
    space = [rest rangeOfString:@" "];
    const NSRange colon = [rest rangeOfString:@":"];
    if (rest.length && ![rest hasPrefix:@"{"] && colon.length && space.length) {
        r.headers = @{[rest substringToIndex:colon.location]: [rest substringWithRange:NSMakeRange(NSMaxRange(colon), space.location - NSMaxRange(colon))]};
        rest = [rest substringFromIndex:NSMaxRange(space)];
    }
    r.body = [rest dataUsingEncoding:NSUTF8StringEncoding];
    return r;
}

inline std::string shown(NSError *error) { return "error " + std::to_string(error.code) + " " + text(error.localizedDescription); }

struct Call {
    JLTidalAPI *api;
    Texts args;
    std::function<void(std::string)> done;
    NSString *arg(size_t i) const { return i < args.size() ? @(args[i].c_str()) : @""; }
    NSInteger number(size_t i) const { return arg(i).integerValue; }
};

inline std::string shown(JLTidalSession *s) {
    return "session " + text(s.accessToken) + " " + text(s.refreshToken) + " " + text(s.userId) + " " + text(s.countryCode) + " " +
           std::to_string(s.clientKind) + " " + std::to_string(llround(s.expiryDate.timeIntervalSinceNow));
}
inline JLTidalSessionCompletion session(Call c) {
    return ^(JLTidalSession *s, NSError *e) { c.done(s ? shown(s) : shown(e)); };
}
inline void (^list(Call c, NSString *idKey))(NSArray *, NSError *) {
    return ^(NSArray *items, NSError *e) {
        c.done(items ? "list " + text([[items valueForKey:idKey] componentsJoinedByString:@","]) : shown(e));
    };
}
inline JLTidalTracksCompletion tracks(Call c) { return list(c, @"trackID"); }
inline JLTidalAlbumsCompletion albums(Call c) { return list(c, @"albumID"); }
inline JLTidalBoolCompletion success(Call c) {
    return ^(BOOL ok, NSError *e) { c.done(ok ? "yes" : shown(e)); };
}
inline JLTidalDataCompletion data(Call c) {
    return ^(NSDictionary *json, NSError *e) {
        c.done(json ? "data " + text([[json.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]) : shown(e));
    };
}
inline std::string nodes(const std::vector<jl::tidal::FolderNode> &folders) {
    std::string out;
    for (const auto &f : folders) out += "[" + f.id + " " + f.name + " " + std::to_string(f.playlistUuids.size()) + nodes(f.subfolders) + "]";
    return out;
}

inline const std::map<std::string, std::function<void(Call)>> &functions() {
    static const std::map<std::string, std::function<void(Call)>> table = {
        {"deviceCode", [](Call c) {
             [c.api requestDeviceCodeWithCompletion:^(JLTidalDeviceCode *d, NSError *e) {
                 c.done(d ? "code " + text(d.deviceCode) + " " + text(d.userCode) + " " + text(d.verificationURI.absoluteString) + " " +
                                text(d.verificationURIComplete.absoluteString) + " " + std::to_string(llround(d.expiresIn)) + " " +
                                std::to_string(llround(d.interval))
                          : shown(e));
             }];
         }},
        {"poll", [](Call c) { [c.api pollForTokenWithDeviceCode:c.arg(0) completion:session(c)]; }},
        {"refresh", [](Call c) {
             if (c.args.empty()) [c.api updateSession:nil];
             else [c.api updateSession:[[JLTidalSession alloc] initWithAccessToken:@"old-access" refreshToken:c.arg(0) expiresIn:60 userId:@"1"
                                                                          username:nil email:nil countryCode:@"US"
                                                                        clientKind:(JLTidalClientKind)c.number(1)]];
             [c.api refreshTokenWithCompletion:session(c)];
         }},
        {"exchange", [](Call c) {
             const jl::tidal::PkceState state("invented-verifier", "0123456789abcdef", jl::WallTime());
             [c.api exchangeAuthorizationCode:c.arg(0) pkceState:state completion:session(c)];
         }},
        {"playbackInfo", [](Call c) {
             [c.api getPlaybackInfoForTrackID:c.arg(0) quality:(JLTidalQuality)c.number(1) completion:data(c)];
         }},
        {"metadata", [](Call c) { [c.api getTrackMetadataForTrackID:c.arg(0) completion:data(c)]; }},
        {"radio", [](Call c) { [c.api getTrackRadioForTrackID:c.arg(0) limit:c.number(1) completion:tracks(c)]; }},
        {"searchTracks", [](Call c) { [c.api searchTracksWithQuery:c.arg(0) limit:c.number(1) offset:c.number(2) completion:tracks(c)]; }},
        {"searchAlbums", [](Call c) { [c.api searchAlbumsWithQuery:c.arg(0) limit:c.number(1) offset:c.number(2) completion:albums(c)]; }},
        {"searchArtists", [](Call c) {
             [c.api searchArtistsWithQuery:c.arg(0) limit:c.number(1) offset:c.number(2) completion:list(c, @"artistID")];
         }},
        {"search", [](Call c) {
             [c.api searchWithQuery:c.arg(0) kinds:(JLTidalSearchKinds)c.number(1) limit:c.number(2) offset:c.number(3)
                         completion:^(JLTidalSearchResults *r, NSError *e) {
                 c.done(r ? "results " + std::to_string(r.requestedKinds) + " " + std::to_string(r.presentKinds) + " " +
                                std::to_string(r.tracks.count) + " " + std::to_string(r.albums.count) + " " +
                                std::to_string(r.artists.count) + " " + std::to_string(r.playlists.count)
                          : shown(e));
             }];
         }},
        {"album", [](Call c) {
             [c.api getAlbumForAlbumID:c.arg(0) completion:^(JLTidalAlbum *a, NSError *e) {
                 c.done(a ? "album " + text(a.albumID) + " " + text(a.artist) : shown(e));
             }];
         }},
        {"albumPage", [](Call c) { [c.api getAlbumTracksForAlbumID:c.arg(0) limit:c.number(1) offset:c.number(2) completion:tracks(c)]; }},
        {"albumTracks", [](Call c) { [c.api getAlbumTracksForAlbumID:c.arg(0) completion:tracks(c)]; }},
        {"completeAlbumTracks", [](Call c) { [c.api getCompleteAlbumTracksForAlbumID:c.arg(0) completion:tracks(c)]; }},
        {"topTracks", [](Call c) { [c.api getArtistTopTracksForArtistID:c.arg(0) limit:c.number(1) completion:tracks(c)]; }},
        {"artistAlbums", [](Call c) { [c.api getArtistAlbumsForArtistID:c.arg(0) limit:c.number(1) completion:albums(c)]; }},
        {"favoriteTracks", [](Call c) { [c.api getFavoriteTracksWithLimit:c.number(0) offset:c.number(1) completion:tracks(c)]; }},
        {"allFavoriteTracks", [](Call c) { [c.api getAllFavoriteTracksWithCompletion:tracks(c)]; }},
        {"favoriteAlbums", [](Call c) { [c.api getFavoriteAlbumsWithLimit:c.number(0) offset:c.number(1) completion:albums(c)]; }},
        {"allFavoriteAlbums", [](Call c) { [c.api getAllFavoriteAlbumsWithCompletion:albums(c)]; }},
        {"addFavorite", [](Call c) { [c.api addTrackToFavorites:c.arg(0) completion:success(c)]; }},
        {"removeFavorite", [](Call c) { [c.api removeTrackFromFavorites:c.arg(0) completion:success(c)]; }},
        {"playlists", [](Call c) { [c.api getUserPlaylistsWithCompletion:list(c, @"playlistUUID")]; }},
        {"playlistPage", [](Call c) { [c.api getPlaylistTracksForPlaylistID:c.arg(0) limit:c.number(1) offset:c.number(2) completion:tracks(c)]; }},
        {"playlistTracks", [](Call c) { [c.api getAllPlaylistTracksForPlaylistID:c.arg(0) completion:tracks(c)]; }},
        {"completePlaylistTracks", [](Call c) { [c.api getCompletePlaylistTracksForPlaylistID:c.arg(0) completion:tracks(c)]; }},
        {"createPlaylist", [](Call c) {
             [c.api createPlaylistWithTitle:c.arg(0) description:c.arg(1) completion:^(JLTidalPlaylist *p, NSError *e) {
                 c.done(p ? "playlist " + text(p.playlistUUID) : shown(e));
             }];
         }},
        {"addTracks", [](Call c) {
             NSArray *ids = c.arg(0).length ? [c.arg(0) componentsSeparatedByString:@","] : @[];
             [c.api addTrackIDs:ids toPlaylistID:c.arg(1) etag:c.arg(2) completion:success(c)];
         }},
        {"removeTracks", [](Call c) {
             NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
             for (NSString *n in c.arg(0).length ? [c.arg(0) componentsSeparatedByString:@","] : @[]) [indexes addIndex:(NSUInteger)n.integerValue];
             [c.api removeTrackAtIndices:indexes fromPlaylistID:c.arg(1) etag:c.arg(2) completion:success(c)];
         }},
        {"deletePlaylist", [](Call c) { [c.api deletePlaylistWithID:c.arg(0) completion:success(c)]; }},
        {"etag", [](Call c) {
             [c.api getPlaylistETagForID:c.arg(0) completion:^(NSString *tag, NSError *e) { c.done(tag ? "etag " + text(tag) : shown(e)); }];
         }},
        {"folderTree", [](Call c) {
             [c.api getPlaylistFolderTreeWithCompletion:^(JLTidalFolderTree *tree, NSError *e) {
                 c.done(tree ? "tree " + nodes(tree.core.folders) + " in " + std::to_string(tree.core.requestCount) : shown(e));
             }];
         }},
        {"isrc", [](Call c) { [c.api getTrackByISRC:c.arg(0) completion:tracks(c)]; }},
    };
    return table;
}

/// Who is signed in: "user", "no user" (without a user id), "expired", "nobody".
inline JLTidalSession *signedIn(const std::string &who) {
    if (who == "nobody") return nil;
    return [[JLTidalSession alloc] initWithAccessToken:@"access" refreshToken:@"refresh" expiresIn:who == "expired" ? -10 : 3600
                                                userId:who == "no user" ? nil : @"1" username:nil
                                           countryCode:who == "no country" ? nil : @"US"];
}

/// function, who, arguments, answers. The result lists the requests, the log
/// and what the completion got.
inline std::string run(const recorded::Call &call) {
    const Texts answers = recorded::items(call.args[2]);
    {
        const std::lock_guard lock(g_mutex);
        g_requests.clear();
        g_log.clear();
    }
    [StubURLProtocol resetWithResponder:^StubReply *(NSURLRequest *r, NSInteger i) {
        const std::lock_guard lock(g_mutex);
        g_requests.push_back(requestLine(r));
        // The last answer stands for all that follow.
        if (answers.empty()) return nil;
        size_t n = (size_t)i;
        // Three requests at once: each has an answer of its own.
        if (call.function == "artistAlbums") {
            n = [r.URL.query containsString:@"EPSANDSINGLES"] ? 1 : [r.URL.query containsString:@"COMPILATIONS"] ? 2 : 0;
        }
        return reply(answers[std::min(n, answers.size() - 1)]);
    }];
    jl::tidal::debugLoggingCacheRef() = true;
    jl::tidal::setLogBackend([](jl::tidal::LogLevel, const char *message) {
        const std::lock_guard lock(g_mutex);
        g_log.emplace_back(message);
    });
    tidal::sharedRateLimiter()->recordSuccess();  // a 429 of the last call
    JLTidalAPI *api = makeStubbedAPI();
    [api updateSession:signedIn(*call.args[0])];
    __block int refreshes = 0;
    __weak JLTidalAPI *owner = api;
    api.tokenRefreshHandler = ^(BOOL force, void (^completion)(BOOL)) {
        {
            const std::lock_guard lock(g_mutex);
            g_log.push_back(force ? "(refresh, forced)" : "(refresh)");
        }
        if (++refreshes == 1) [owner updateSession:signedIn("user")];
        completion(refreshes == 1);
    };
    api.core.setAlbumNoter([](const jl::tidal::ListOf<jl::tidal::Album> &list) {
        const std::lock_guard lock(g_mutex);
        g_log.push_back("(noted " + text([[JLTidalAlbums(list) valueForKey:@"albumID"] componentsJoinedByString:@","]) + ")");
    });
    const auto outcomes = std::make_shared<Texts>();
    functions().at(call.function)({api, recorded::items(call.args[1]), [outcomes](std::string s) {
        const std::lock_guard lock(g_mutex);
        outcomes->push_back(std::move(s));
    }});
    waitUntil(8, ^BOOL { const std::lock_guard lock(g_mutex); return !outcomes->empty(); });
    waitUntil(2, ^BOOL { return [JLTidalAPI requestSlotsInUse] == 0; });
    jl::tidal::setLogBackend(nullptr);

    const std::lock_guard lock(g_mutex);
    Texts out = g_requests;
    const size_t log = out.size();
    out.insert(out.end(), g_log.begin(), g_log.end());
    // Three requests at once, answered in any order.
    if (call.function == "artistAlbums") {
        std::sort(out.begin(), out.begin() + (long)log);
        std::sort(out.begin() + (long)log, out.end());
    }
    for (const std::string &s : *outcomes) out.push_back("-> " + s);
    return recorded::escaped(recorded::listed(out));
}

} // namespace apicalls
