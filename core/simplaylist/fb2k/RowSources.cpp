//
//  RowSources.cpp
//  foo_simplaylist_mac
//

#include "RowSources.h"

#include "ArtHostTracks.h"

JL_COMPONENT_BEGIN(simplaylist)

std::optional<art::CoverTrack> coverTrackAt(size_t playlist, size_t index, const QuitGate &gate) {
    metadb_handle_ptr track;
    if (!playlist_manager::get()->playlist_get_item_handle(track, playlist, index)) return std::nullopt;
    const char *path = track->get_path();
    return art::CoverTrack{path ? path : "", static_cast<uint32_t>(track->get_subsong_index()),
                           [track, &gate] { return art::makeArtJob(track, gate); }};
}

JL_COMPONENT_END
