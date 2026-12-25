//
//  PlaylistCallbacks.mm
//  foo_plorg_mac
//

#include "PlaylistCallbacks.h"
#import "../Core/ConfigHelper.h"
#import "../Core/TreeModel.h"
#import "LinkService.h"
#import "../UI/LinkReviewController.h"

#include "Services.h"
#include "fb2k/SdkServices.h"
#include "plorg/fb2k/FoobarLinks.h"
#include "plorg/fb2k/FoobarPlaylists.h"
// [plorg traktor selftest] begin (temporary, revert before merge)
void PlorgTraktorSelfTestStart();
// [plorg traktor selftest] end

#include <memory>
#include <optional>

using namespace jl::plorg;

namespace {

// Never destroyed: a callback can still come while foobar2000 quits.
struct Shared {
    PlaylistTree &tree = treeOf([TreeModel shared]);
    std::shared_ptr<PlaylistHost> playlists = makeFoobarPlaylists();
    std::shared_ptr<PlaylistIds> ids = makePlaylistIds();
    std::shared_ptr<jl::Log> log = jl::fb2kx::makeConsoleLog("[Plorg]");
    std::shared_ptr<jl::Executor> executor = jl::makeExecutor();
    PlaylistRoles roles{{tree, playlists, ids, plorg_config::sharedSettings(), log, executor}};
    PlaylistWatch watch{{tree, roles, playlists, ids, makePlaylistPlayer(), log, executor}};
    PlaylistListeners listeners{
        .watch = watch,
        .edited = [](size_t playlist) { linkEngine().playlistEdited(playlist); },
        .replaced = [](size_t playlist, const ReplacedItems &items) { tellReplaced(linkEngine(), playlist, items); },
        .renamed = [](size_t playlist, const std::string &name) { linkEngine().playlistRenamed(playlist, name); },
        .removed = [] { linkEngine().playlistsRemoved(); },
    };
    std::optional<RoleKeysWatch> roleKeys;
};
Shared &shared() {
    static Shared &made = *new Shared();
    return made;
}

// Initialize on component load
class plorg_init : public initquit {
public:
    void on_init() override {
        [[TreeModel shared] loadFromConfig];
        [[TreeModel shared] repairCorruptedFoobarNames];
        shared().watch.start();
        [PlorgLinkReviewController start];
        [[PlorgLinkService shared] start];
        shared().roleKeys.emplace(shared().roles, *shared().log);
        shared().roles.place();
        // [plorg traktor selftest] begin (temporary, revert before merge)
        PlorgTraktorSelfTestStart();
        // [plorg traktor selftest] end
        console::info("[Plorg] Playlist Organizer initialized");
    }

    void on_quit() override {
        [[PlorgLinkService shared] stop];
        shared().roles.stop();
        shared().roleKeys.reset();
        [[TreeModel shared] saveToConfig];
    }
};

FB2K_SERVICE_FACTORY(plorg_init);

} // anonymous namespace

PlaylistListeners &jl::plorg::playlistListeners() {
    return shared().listeners;
}

PlaylistRoles &sharedPlaylistRoles() {
    return shared().roles;
}

PlaylistWatch &sharedPlaylistWatch() {
    return shared().watch;
}
