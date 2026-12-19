//
//  PlorgPlaylistRoles.mm
//  foo_plorg_mac
//

#import "PlorgPlaylistRoles.h"
#import "../Core/ConfigHelper.h"
#import "../Core/TreeModel.h"
#import "../Core/TreeNode.h"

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

// An owner key's playlist GUID, guid_null without one.
GUID ownerGuid(const char *key) {
    fb2k::stringRef value = fb2k::configStore::get()->getConfigString(key, nullptr);
    if (!value.is_valid() || value->length() == 0) return pfc::guid_null;
    return pfc::GUID_from_text(value->c_str());
}

}  // namespace

void PlorgPlaceRolePlaylists(void) {
    try {
        auto pm = playlist_manager_v5::tryGet();
        if (pm.is_empty()) return;
        if (fb2k::configStore::get()->getConfigInt(jl_router::kModeKey, 0) != 1) return;

        // The GUIDs placed before, less playlists that are gone, so the list stays short
        NSString *stored = plorg_config::getConfigString(plorg_config::kRolesPlaced, "");
        NSMutableArray<NSString *> *placed = [NSMutableArray array];
        for (NSString *text in [stored componentsSeparatedByString:@" "]) {
            if (text.length == 0 || [placed containsObject:text]) continue;
            const GUID guid = pfc::GUID_from_text(text.UTF8String);
            if (guid != pfc::guid_null && pm->find_playlist_by_guid(guid) != pfc::infinite_size) [placed addObject:text];
        }
        BOOL changed = ![[placed componentsJoinedByString:@" "] isEqualToString:stored];

        TreeModel *model = [TreeModel shared];
        TreeNode *browserNode = nil;
        const struct {
            const char *key;
            PlorgPlaylistRole role;
        } owners[] = {
            {jl_router::kOwnerBrowserKey, PlorgPlaylistRoleBrowser},
            {jl_router::kOwnerNowPlayingKey, PlorgPlaylistRoleNowPlaying},
        };
        for (const auto &owner : owners) {
            const GUID guid = ownerGuid(owner.key);
            if (guid == pfc::guid_null) continue;
            const t_size index = pm->find_playlist_by_guid(guid);
            if (index == pfc::infinite_size) continue;
            pfc::string8 name;
            if (!pm->playlist_get_name(index, name)) continue;
            NSString *foobarName = [NSString stringWithUTF8String:name.c_str()];
            TreeNode *node = foobarName.length > 0 ? [model findPlaylistForFoobarName:foobarName] : nil;
            if (!node) continue;  // not in the tree yet: adding it calls this again
            if (owner.role == PlorgPlaylistRoleBrowser) browserNode = node;

            NSString *guidText = [NSString stringWithUTF8String:pfc::print_guid(guid).c_str()];
            if (guidText.length == 0 || [placed containsObject:guidText]) continue;
            // In a folder: the user put it there, so it stays
            if (node.parent == nil) {
                // Browser first; Now Playing right after it when Browser is at the top
                NSArray<TreeNode *> *roots = model.rootNodes;
                const NSUInteger target =
                    (owner.role == PlorgPlaylistRoleNowPlaying && browserNode && roots.firstObject == browserNode) ? 1 : 0;
                if ([roots indexOfObjectIdenticalTo:node] != target) [model moveNode:node toParent:nil atIndex:target];
            }
            [placed addObject:guidText];
            changed = YES;
        }
        if (changed) plorg_config::setConfigString(plorg_config::kRolesPlaced, [placed componentsJoinedByString:@" "]);
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] Can't put SimPlaylist's Browser and Now Playing at the top";
    }
}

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
                    PlorgPlaceRolePlaylists();
                    [[NSNotificationCenter defaultCenter] postNotificationName:PlorgPlaylistRolesChangedNotification
                                                                        object:nil];
                });
            }));
        }
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] Can't watch SimPlaylist's Browser and Now Playing playlists";
    }
    PlorgPlaceRolePlaylists();
}

void PlorgPlaylistRolesStop(void) {
    if (g_alive) g_alive->store(false);
    g_notifies.clear();
}
