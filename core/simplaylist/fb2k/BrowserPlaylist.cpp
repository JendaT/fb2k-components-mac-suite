//
//  BrowserPlaylist.cpp
//  foo_simplaylist_mac
//

#include "BrowserPlaylist.h"

#include "SdkPlaylists.h"
#include "simplaylist/PanelCommands.h"

JL_COMPONENT_BEGIN(simplaylist)

bool BrowserPlaylist::hasFocusItem() const {
    const std::optional<size_t> at = m_find();
    return at && playlist_manager::get()->playlist_get_focus_item(*at) != SIZE_MAX;
}

bool BrowserPlaylist::hasTracks() const {
    const std::optional<size_t> at = m_find();
    return at && playlist_manager::get()->playlist_get_item_count(*at) > 0;
}

void BrowserPlaylist::focusFirst() const {
    const std::optional<size_t> at = m_find();
    if (!at) return;
    auto manager = playlist_manager::get();
    if (manager->playlist_get_item_count(*at) > 0) manager->playlist_set_focus_item(*at, 0);
}

void BrowserPlaylist::select(size_t place) const {
    const std::optional<size_t> at = m_find();
    if (!at) return;
    auto manager = playlist_manager::get();
    if (place >= manager->playlist_get_item_count(*at)) return;
    // From outside for every panel, the clicked one too, whose press may have pushed the same index in the list before.
    if (const std::optional<PlaylistRef> ref = playlistRefAt(*at)) PanelCommands::forgetPushedFocusIn(ref);
    manager->playlist_set_selection(*at, pfc::bit_array_true(), pfc::bit_array_one(place));
    manager->playlist_set_focus_item(*at, place);
}

JL_COMPONENT_END
