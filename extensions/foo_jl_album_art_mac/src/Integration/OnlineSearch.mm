//
//  OnlineSearch.mm
//  foo_jl_album_art_mac
//
//  What the online sources get from this Mac: network, TIDAL's credentials,
//  the region and the host's name and version
//

#import "OnlineSearch.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/MusicBrainz.h"
#include "album_art/fb2k/HostExecutor.h"

using namespace jl::album_art;

namespace {

struct SystemLog final : jl::Log {
    void line(std::string_view text) override { NSLog(@"[AlbumArt] %@", jl::ns(text)); }
};

ArtworkSources makeSources() {
    NSDictionary *host = NSBundle.mainBundle.infoDictionary;
    return makeOnlineSources({
        .http = AlbumArtOnlineHttp(),
        .executor = AlbumArtSharedExecutor(),
        .clock = jl::makeClock(),
        .musicBrainzUserAgent = musicBrainzUserAgent(jl::optStr(host[@"CFBundleName"]), jl::optStr(host[@"CFBundleShortVersionString"])),
        .tidalCredentials = [] {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            return TidalCredentials{jl::str([defaults stringForKey:@"JLAlbumArtTidalClientID"]), jl::str([defaults stringForKey:@"JLAlbumArtTidalClientSecret"])};
        },
        .region = [] { return jl::str([NSLocale.currentLocale objectForKey:NSLocaleCountryCode]); },
    });
}

}  // namespace

// These and the sources are never destroyed: a reply may come while the process exits

std::shared_ptr<jl::Executor> AlbumArtSharedExecutor(void) { return {std::shared_ptr<void>(), &hostExecutor()}; }

std::shared_ptr<jl::HttpClient> AlbumArtOnlineHttp(void) {
    static const auto *const http = new std::shared_ptr<jl::HttpClient>(jl::makeHttpClient({.cookies = true, .diskCache = true}));
    return *http;
}

bool AlbumArtOnline(void) {
    static const auto *const network = new std::shared_ptr<jl::Reachability>(jl::makeReachability(AlbumArtSharedExecutor()));
    return (*network)->online();
}

RemoteArtworkSearchController *AlbumArtNewOnlineSearch(void) {
    static const auto *const sources = new ArtworkSources(makeSources());
    return [[RemoteArtworkSearchController alloc] initWithSources:*sources
                                                         executor:AlbumArtSharedExecutor()
                                                           online:AlbumArtOnline
                                                              log:std::make_shared<SystemLog>()];
}
