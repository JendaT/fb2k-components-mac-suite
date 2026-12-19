//
//  PlorgPlaylistRoles.mm
//  foo_plorg_mac
//

#import "PlorgPlaylistRoles.h"

#include "../fb2k_sdk.h"
#include "../../../../shared/JLPlayRouterCore.h"

#include <atomic>
#include <memory>

NSNotificationName const PlorgPlaylistRolesChangedNotification = @"PlorgPlaylistRolesChangedNotification";

namespace {

std::vector<fb2k::objRef> g_notifies;
// Shared with the notify blocks: once false, a late notify posts nothing.
std::shared_ptr<std::atomic<bool>> g_alive;

// The playlist a role's owner key names, by its current name.
void addOwner(NSMutableDictionary<NSString *, NSNumber *> *out, playlist_manager_v5::ptr pm,
              const char *key, PlorgPlaylistRole role) {
    fb2k::stringRef value = fb2k::configStore::get()->getConfigString(key, nullptr);
    if (!value.is_valid() || value->length() == 0) return;
    const GUID guid = pfc::GUID_from_text(value->c_str());
    if (guid == pfc::guid_null) return;
    const t_size index = pm->find_playlist_by_guid(guid);
    if (index == pfc::infinite_size) return;
    pfc::string8 name;
    if (!pm->playlist_get_name(index, name)) return;
    NSString *ns = [NSString stringWithUTF8String:name.c_str()];
    if (ns.length > 0) out[ns] = @(role);
}

}  // namespace

NSDictionary<NSString *, NSNumber *> *PlorgPlaylistRolesByName(void) {
    try {
        auto pm = playlist_manager_v5::tryGet();
        if (pm.is_empty()) return nil;
        if (fb2k::configStore::get()->getConfigInt(jl_router::kModeKey, 0) != 1) return nil;
        NSMutableDictionary<NSString *, NSNumber *> *out = [NSMutableDictionary dictionary];
        addOwner(out, pm, jl_router::kOwnerBrowserKey, PlorgPlaylistRoleBrowser);
        addOwner(out, pm, jl_router::kOwnerNowPlayingKey, PlorgPlaylistRoleNowPlaying);
        return out.count > 0 ? out : nil;
    } catch (...) {
        return nil;
    }
}

void PlorgPlaylistRolesStart(void) {
    if (g_alive) return;
    g_alive = std::make_shared<std::atomic<bool>>(true);
    auto alive = g_alive;
    try {
        auto store = fb2k::configStore::get();
        for (const char *key : {jl_router::kModeKey, jl_router::kOwnerBrowserKey, jl_router::kOwnerNowPlayingKey}) {
            g_notifies.push_back(store->addNotify(key, [alive] {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!alive->load()) return;
                    [[NSNotificationCenter defaultCenter] postNotificationName:PlorgPlaylistRolesChangedNotification
                                                                        object:nil];
                });
            }));
        }
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] Can't watch SimPlaylist's Browser and Now Playing playlists";
    }
}

void PlorgPlaylistRolesStop(void) {
    if (g_alive) g_alive->store(false);
    g_notifies.clear();
}
