//
//  PrefsTracks.cpp
//  foo_simplaylist_mac
//
//  See PrefsTracks.h.
//

#include <SDK/foobar2000.h>

#include "PrefsTracks.h"

#include "SdkPlaylists.h"
#include "TitleFormatHelper.h"

JL_COMPONENT_BEGIN(simplaylist)

std::string patternPreview(std::string_view pattern) {
    if (pattern.empty()) return {};
    const auto manager = playlist_manager::get();
    const t_size active = manager->get_active_playlist();
    if (active == SIZE_MAX) return "(no active playlist)";
    if (manager->playlist_get_item_count(active) == 0) return "(active playlist is empty)";
    metadb_handle_ptr track;
    if (!manager->playlist_get_focus_item_handle(track, active) || track.is_empty()) {
        track = manager->playlist_get_item_handle(active, 0);
    }
    if (track.is_empty()) return "(no track to preview)";
    // Without a fallback, which would show a pattern that doesn't compile as the track's file name.
    const auto script = TitleFormatHelper::compileWithFallback(std::string(pattern).c_str(), nullptr);
    if (script.is_empty()) return "(invalid pattern)";
    return previewOf(TitleFormatHelper::format(track, script));
}

LinePlaylists linePlaylists() {
    LinePlaylists out;
    const auto manager = playlist_manager::get();
    const t_size count = manager->get_playlist_count(), active = manager->get_active_playlist();
    pfc::string8 name;
    for (t_size i = 0; i < count; i++) {
        const std::optional<PlaylistRef> playlist = playlistRefAt(i);
        if (!playlist) continue;
        if (i == active) out.active = out.playlists.size();
        out.playlists.push_back(linePlaylist(manager->playlist_get_name(i, name) ? name.c_str() : "", *playlist));
    }
    return out;
}

JL_COMPONENT_END
