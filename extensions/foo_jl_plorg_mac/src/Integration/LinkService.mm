//
//  LinkService.mm
//  foo_plorg_mac
//

#import "LinkService.h"

#import "MacTraktorHost.h"
#import "../Core/ConfigHelper.h"
#import "../Core/MirrorStatusService.h"
#import "../Core/TreeModel.h"
#include "../Core/MacDisk.h"
#include "Bridge.h"
#include "Services.h"
#include "plorg/TraktorRemote.h"
#include "plorg/fb2k/FoobarLinks.h"
#include "plorg/fb2k/FoobarPlaylists.h"

using namespace jl::plorg;

NSNotificationName const PlorgLinksChangedNotification = @"PlorgLinksChangedNotification";
NSNotificationName const PlorgLinkReviewSuggestedNotification = @"PlorgLinkReviewSuggestedNotification";

namespace {

// For something that is never destroyed.
template <class T>
std::shared_ptr<T> borrowed(T &kept) {
    return {std::shared_ptr<void>(), &kept};
}

std::string documentsFolder() {
    return jl::str(NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject);
}

LinkEngine &makeEngine() {
    const std::shared_ptr<jl::Files> files = borrowed(plorg_link::macFiles());
    const std::shared_ptr<PlorgDisk> disk = borrowed(plorg_link::macDisk());
    const std::shared_ptr<jl::Log> log = jl::fb2kx::makeConsoleLog("[Plorg]");
    const std::shared_ptr<jl::Executor> executor = jl::makeExecutor();
    const std::shared_ptr<jl::Clock> clock = jl::makeClock();
    const std::shared_ptr<LinkHub> hub = makeLinkHub(executor);
    const auto traktor = [=] {
        return makeTraktorRemote({
            .host = makeTraktorHost(),
            .hub = hub,
            .settings = plorg_config::sharedSettings(),
            .files = files,
            .disk = disk,
            .log = log,
            .executor = executor,
            .clock = clock,
            .calendar = jl::makeCalendar(),
            .home = homeDirectory(),
            .documents = documentsFolder(),
            .backups = homeDirectory() + "/Library/Application Support/foo_jl_plorg/traktor",
        });
    };
    return *new LinkEngine({
        .tree = treeOf([TreeModel shared]),
        .playlists = makeFoobarPlaylists(),
        .ids = makePlaylistIds(),
        .hub = hub,
        .makeRemote = traktor,
        .settings = plorg_config::sharedSettings(),
        .files = files,
        .disk = disk,
        .log = log,
        .executor = executor,
        .clock = clock,
        .make = makeTreeNode,
    });
}

} // namespace

// Never destroyed: a callback can still come while foobar2000 quits.
LinkEngine &jl::plorg::linkEngine() {
    static LinkEngine &engine = makeEngine();
    return engine;
}

PlaylistLinks &playlistLinks() {
    return linkEngine();
}

@implementation PlorgLinkService {
    jl::ObserverList<>::Token _changed, _suggested;
}

+ (instancetype)shared {
    static PlorgLinkService *service;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        service = [[PlorgLinkService alloc] init];
    });
    return service;
}

- (instancetype)init {
    if ((self = [super init])) {
        const auto post = [](NSNotificationName name) {
            return [name] { [[NSNotificationCenter defaultCenter] postNotificationName:name object:[PlorgLinkService shared]]; };
        };
        _changed = linkEngine().changed.add(post(PlorgLinksChangedNotification));
        _suggested = linkEngine().reviewSuggested.add(post(PlorgLinkReviewSuggestedNotification));
    }
    return self;
}

- (void)start {
    linkEngine().start(filesystem::g_get_native_path(core_api::pathInProfile("plorg_links.json")).c_str(), core_api::get_profile_path());
}
- (void)stop { linkEngine().stop(); }
- (void)settingsChanged { linkEngine().settingsChanged(); }

- (BOOL)active { return linkEngine().active(); }
- (NSString *)problem {
    const auto problem = linkEngine().problem();
    return problem ? jl::ns(*problem) : nil;
}
- (std::vector<LinkInfo>)links { return linkEngine().links(); }
- (std::optional<LinkInfo>)linkForPlaylist:(NSString *)playlistName { return linkEngine().linkOf(jl::str(playlistName)); }
- (NSString *)whyNotLinkable:(NSString *)playlistName {
    const auto why = linkEngine().whyNotLinkable(jl::str(playlistName));
    return why ? jl::ns(*why) : nil;
}

- (NSString *)statusText { return jl::ns(linkEngine().statusText()); }
- (void)refreshStatus { linkEngine().refreshStatus(); }

@end
