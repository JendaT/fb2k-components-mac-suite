//
//  OnlineSearch.mm
//  foo_jl_album_art_mac
//
//  What the online sources get from this Mac: network, the suite's Tidal
//  component or TIDAL's credentials, the region and the host's name and version
//

#import "OnlineSearch.h"
#import "../UI/SaveDialogs.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/ArtSettings.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostExecutor.h"
#include "album_art/fb2k/SuiteTidal.h"
#include "fb2k/SdkServices.h"
#include "tidal/fb2k/TidalSourceGuid.h"
#if DEBUG
#include "album_art/fb2k/MatchTrial.h"
#endif

using namespace jl::album_art;

namespace {

constexpr bool same(const GUID &a, const GUID &b) {
    if (a.Data1 != b.Data1 || a.Data2 != b.Data2 || a.Data3 != b.Data3) return false;
    for (int i = 0; i < 8; ++i) {
        if (a.Data4[i] != b.Data4[i]) return false;
    }
    return true;
}
// What the two components agree on. The interfaces' ids are const, not constexpr: the compiler folds them only behind this builtin.
#define FOLDED(x) (__builtin_constant_p(x) ? (x) : (x))
static_assert(same(kSuiteTidalGuid, jl::tidal::kTidalSourceGuid));
static_assert(FOLDED(same(jl_source_task::class_guid, {0xe4a3ee36, 0xeab6, 0x40e6, {0x87, 0xc6, 0xa1, 0xd5, 0x7d, 0xb1, 0xad, 0xc3}})));
static_assert(FOLDED(same(jl_search_sink::class_guid, {0x6ddffc6c, 0x221c, 0x4eab, {0x9b, 0xa3, 0xfd, 0xd0, 0x5d, 0xc1, 0xcb, 0x36}})));
static_assert(FOLDED(same(jl_resolve_notify::class_guid, {0xd8c6dc2e, 0xb4b8, 0x4b69, {0x8c, 0x1e, 0xa2, 0x9b, 0x14, 0xba, 0xc3, 0x0e}})));
static_assert(FOLDED(same(jl_source_provider::class_guid, {0xb6e66eaa, 0xfcb1, 0x4f35, {0xa2, 0x13, 0xaa, 0x11, 0xef, 0x80, 0xfa, 0x2a}})));
#undef FOLDED

struct SystemLog final : jl::Log {
    void line(std::string_view text) override { NSLog(@"[AlbumArt] %@", jl::ns(text)); }
};

// These, what the sources share and the loader are never destroyed: a reply may come while the process exits

std::shared_ptr<jl::Executor> sharedExecutor() { return {std::shared_ptr<void>(), &hostExecutor()}; }

std::shared_ptr<jl::HttpClient> onlineHttp() {
    static const auto *const http = new std::shared_ptr<jl::HttpClient>(jl::makeHttpClient({.cookies = true, .diskCache = true}));
    return *http;
}

TidalCredentials tidalCredentials() {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return {jl::str([defaults stringForKey:@"JLAlbumArtTidalClientID"]), jl::str([defaults stringForKey:@"JLAlbumArtTidalClientSecret"])};
}

OnlineServices makeServices() {
    NSDictionary *host = NSBundle.mainBundle.infoDictionary;
    const auto clock = jl::makeClock();
    return {
        .http = onlineHttp(),
        .executor = sharedExecutor(),
        .clock = clock,
        .musicBrainz = std::make_shared<MusicBrainz>(onlineHttp(), sharedExecutor(), clock, musicBrainzUserAgent(jl::optStr(host[@"CFBundleName"]), jl::optStr(host[@"CFBundleShortVersionString"]))),
        .tidalCredentials = tidalCredentials,
        .suiteTidal = [clock]() -> std::shared_ptr<ArtworkSource> { return SuiteTidal::installed() ? std::make_shared<SuiteTidal>(clock) : nullptr; },
        .region = [] { return jl::str([NSLocale.currentLocale objectForKey:NSLocaleCountryCode]); },
        .sourceOn = [settings = jl::fb2kx::makeSettingsStore()](const std::string &id) { return storedSourceOn(*settings, id); },
    };
}

ArtworkSources onlineSources() {
    static const auto *const services = new OnlineServices(makeServices());
    return makeOnlineSources(*services);
}

std::shared_ptr<CoverFinder> newFinder() {
    return std::make_shared<CoverFinder>(onlineSources, AlbumArtPictureLoader(), jl::makeImageCodec(), sharedExecutor(), jl::makeClock(), AlbumArtLog());
}

std::string profileFolder() {
    pfc::string8 profile;
    filesystem::g_get_native_path(core_api::get_profile_path(), profile);
    return jl::path::join(profile.c_str(), "foo_jl_album_art");
}

}  // namespace

std::shared_ptr<jl::album_art::PictureLoader> AlbumArtPictureLoader(void) {
    static const auto *const loader = new auto(std::make_shared<PictureLoader>(onlineHttp(), sharedExecutor(), jl::makeImageCodec()));
    return *loader;
}

bool AlbumArtOnline(void) {
    static const auto *const network = new std::shared_ptr<jl::Reachability>(jl::makeReachability(sharedExecutor()));
    return (*network)->online();
}

TidalState AlbumArtTidalState(void) {
    const TidalCredentials keys = tidalCredentials();
    return suiteTidalState(!keys.clientId.empty() && !keys.clientSecret.empty());
}

std::shared_ptr<jl::Log> AlbumArtLog(void) { return std::make_shared<SystemLog>(); }

std::shared_ptr<OnlineSearch> AlbumArtNewOnlineSearch(SearchEvents events) {
    return std::make_shared<ArtworkSearch>(onlineSources, sharedExecutor(), AlbumArtOnline, AlbumArtLog(), std::move(events));
}

CoverPlatform jl::album_art::coverPlatform() {
    return {
        .finder = newFinder(),
        .sources = [] {
            std::set<std::string> ids;
            for (const auto &source : onlineSources()) if (source->configured()) ids.insert(source->id());
            return ids;
        },
        .online = AlbumArtOnline,
        .writer = AlbumArtWriteHost(),
        .files = jl::decomposing(jl::makeFiles()),
        .settings = AlbumArtSettings(),
        .clock = jl::makeClock(),
        .calendar = jl::makeCalendar({.date = jl::DateStyle::Short, .time = jl::DateStyle::Short}),
        .prompts = jl::makePrompts(),
        .log = AlbumArtLog(),
        .folder = profileFolder(),
        .cacheFolder = jl::path::join(jl::makeFolders({})->cache(), "foo_jl_album_art/covers"),
    };
}

#if DEBUG
TrialParts jl::album_art::trialParts() { return {.finder = newFinder(), .files = jl::decomposing(jl::makeFiles()), .folder = profileFolder()}; }
#endif
