//
//  DragTracks.h
//  foo_simplaylist_mac
//
//  The tracks of a drag, from the handles its capture holds. Main thread.
//

#pragma once

#include "SdkPlaylists.h"
#include "simplaylist/DragPlan.h"

JL_COMPONENT_BEGIN(simplaylist)

// In the list's order, without those that have no path or one that isn't text. Their files' stats are what the host last saw,
// from memory: no file access.
inline std::vector<DragTrack> dragTracksOf(metadb_handle_list_cref handles) {
    std::vector<DragTrack> tracks;
    tracks.reserve(handles.get_count());
    for (t_size i = 0; i < handles.get_count(); i++) {
        const metadb_handle_ptr &handle = handles[i];
        const char *path = handle->get_path();
        if (!path) continue;
        std::optional<std::string> text = readHostText(path);
        if (!text) continue;
        const t_filestats seen = handle->get_filestats();
        tracks.push_back({std::move(*text), {seen.m_size, seen.m_timestamp}, handle->get_subsong_index()});
    }
    return tracks;
}
inline std::vector<DragTrack> dragTracksOf(const TrackList &list) { return dragTracksOf(handlesOf(list)); }

JL_COMPONENT_END
