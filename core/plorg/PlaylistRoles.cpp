//
//  PlaylistRoles.cpp
//  foo_plorg
//

#include "plorg/PlaylistRoles.h"

#include "common/PlayRouterCore.h"
#include "common/Text.h"
#include "plorg/PlainSearch.h"
#include "plorg/PlorgSettings.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::optional<Uuid> idFrom(std::string_view text) {
    const auto id = Uuid::parse(text);
    return id == Uuid{} ? std::nullopt : id;
}

} // namespace

std::vector<std::string> PlaylistRoles::keys() {
    return {router::kModeKey, router::kOwnerBrowserKey, router::kOwnerNowPlayingKey};
}

Task PlaylistRoles::keyChanged() {
    return [executor = services_.executor, told = life_.guard([this] {
        place();
        changed.notify();
    })] { executor->postMain(told); };
}

bool PlaylistRoles::browsing() {
    return services_.settings->getInt(router::kModeKey, 0) == 1;
}

// The name of the playlist that a role's owner key names. id: that playlist's.
std::optional<std::string> PlaylistRoles::owned(const std::string &key, std::optional<Uuid> &id) {
    id = idFrom(services_.settings->getString(key, ""));
    const auto index = id ? services_.ids->find(*id) : std::nullopt;
    if (!index) return std::nullopt;
    auto name = text::decodeLikeNSString(services_.playlists->name(*index));
    return name && !name->empty() ? name : std::nullopt;
}

std::map<std::string, PlaylistRole> PlaylistRoles::byName() {
    std::map<std::string, PlaylistRole> out;
    if (!browsing()) return out;
    std::optional<Uuid> id;
    if (const auto name = owned(router::kOwnerBrowserKey, id)) out.insert_or_assign(*name, PlaylistRole::Browser);
    if (const auto name = owned(router::kOwnerNowPlayingKey, id)) out.insert_or_assign(*name, PlaylistRole::NowPlaying);
    return out;
}

void PlaylistRoles::place() {
    try {
        placeAll();
    } catch (...) {
        services_.log->line("Can't put SimPlaylist's Browser and Now Playing at the top");
    }
}

void PlaylistRoles::placeAll() {
    if (!browsing() || !services_.ids->available()) return;

    // The ones placed before, less playlists that are gone, so the list stays short.
    const std::string stored = textSetting(*services_.settings, settings::kRolesPlaced);
    std::vector<std::string> placed;
    for (const std::string &text : splitAt(stored, " ")) {
        const auto id = idFrom(text);
        if (id && services_.ids->find(*id) && std::ranges::find(placed, text) == placed.end()) placed.push_back(text);
    }

    PlaylistTree &tree = services_.tree;
    NodePtr browser;
    for (const PlaylistRole role : {PlaylistRole::Browser, PlaylistRole::NowPlaying}) {
        const bool isBrowser = role == PlaylistRole::Browser;
        std::optional<Uuid> id;
        const auto name = owned(isBrowser ? router::kOwnerBrowserKey : router::kOwnerNowPlayingKey, id);
        const NodePtr node = name ? tree.findPlaylistForFoobarName(*name) : nullptr;
        if (!node) continue;  // not in the tree yet: adding it calls this again
        if (isBrowser) browser = node;

        const std::string text = id->text(true);
        if (std::ranges::find(placed, text) != placed.end()) continue;
        // In a folder: the user put it there, so it stays.
        if (!node->parent()) {
            const Nodes &roots = tree.roots();
            const size_t target = !isBrowser && browser && roots.front() == browser ? 1 : 0;
            if (target >= roots.size() || roots[target] != node) tree.move(node, nullptr, static_cast<int64_t>(target));
        }
        placed.push_back(text);
    }

    std::string all;
    for (const std::string &text : placed) all += (all.empty() ? "" : " ") + text;
    if (all != stored) services_.settings->setString(settings::kRolesPlaced, all);
}

JL_COMPONENT_END
