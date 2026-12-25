//
//  OnlineSearch.mm
//  foo_jl_album_art_mac
//
//  What the online sources get from this Mac: network, TIDAL's credentials,
//  the region and the host's name and version
//

#import "OnlineSearch.h"
#import "../../../../shared/NetworkReachability.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/MusicBrainz.h"
#include "album_art/fb2k/HostExecutor.h"

using namespace jl::album_art;

namespace {

struct SystemLog final : jl::Log {
    void line(std::string_view text) override { NSLog(@"[AlbumArt] %@", jl::ns(text)); }
};

// Lives as long as the process, and so do the sources
std::shared_ptr<jl::Executor> sharedExecutor() { return {std::shared_ptr<void>(), &hostExecutor()}; }

ArtworkSources makeSources() {
    NSDictionary *host = NSBundle.mainBundle.infoDictionary;
    return makeOnlineSources({
        .http = jl::makeHttpClient({.cookies = true, .diskCache = true}),
        .executor = sharedExecutor(),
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

RemoteArtworkSearchController *AlbumArtNewOnlineSearch(void) {
    // Never destroyed: a reply may come while the process exits
    static const auto *const sources = new ArtworkSources(makeSources());
    return [[RemoteArtworkSearchController alloc] initWithSources:*sources
                                                         executor:sharedExecutor()
                                                           online:[] { return (bool)[JLNetworkReachability sharedInstance].isReachable; }
                                                              log:std::make_shared<SystemLog>()];
}
