//
//  RowSources.cpp
//  foo_simplaylist_mac
//

#include "RowSources.h"

#include "ArtHostTracks.h"
#include "SdkPlaylists.h"

JL_COMPONENT_BEGIN(simplaylist)

std::optional<art::CoverTrack> coverTrackAt(size_t playlist, size_t index, const QuitGate &gate) {
    metadb_handle_ptr track;
    if (!playlist_manager::get()->playlist_get_item_handle(track, playlist, index)) return std::nullopt;
    const char *path = track->get_path();
    return art::CoverTrack{path ? path : "", static_cast<uint32_t>(track->get_subsong_index()),
                           [track, &gate] { return art::makeArtJob(track, gate); }};
}

metadb_handle_list handlesAt(const TrackList &tracks, const std::vector<IndexRange> &places) {
    const metadb_handle_list &all = handlesOf(tracks);
    metadb_handle_list found;
    for (const IndexRange &range : places) {
        for (size_t i = range.begin; i < range.end; i++) found.add_item(all[i]);
    }
    return found;
}

JL_COMPONENT_END
