//
//  SearchTracksSdk.cpp
//  foo_simplaylist_mac
//

#include "SearchTracksSdk.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

std::shared_ptr<const SearchTracks> HandleTracks::kept() const {
    if (m_owned) return std::make_shared<HandleTracks>(m_owned);
    return std::make_shared<HandleTracks>(std::make_shared<const metadb_handle_list>(m_tracks));
}

std::shared_ptr<const SearchTracks> HandleTracks::withoutGaps(size_t &place) const {
    const size_t count = m_tracks.get_count();
    size_t first = 0;
    while (first < count && m_tracks[first].is_valid()) first++;
    if (first == count) return nullptr;
    auto there = std::make_shared<metadb_handle_list>();
    size_t goneBefore = 0;
    for (size_t i = 0; i < count; i++) {
        if (m_tracks[i].is_valid()) {
            there->add_item(m_tracks[i]);
        } else if (i < place) {
            goneBefore++;
        }
    }
    place -= goneBefore;
    return std::make_shared<HandleTracks>(std::shared_ptr<const metadb_handle_list>(std::move(there)));
}

metadb_handle_list_cref foundHandles(const SearchTracks &tracks) { return dynamic_cast<const HandleTracks &>(tracks).list(); }

TrackHandle heldTrack(metadb_handle *track) {
    if (!track) return nullptr;
    return TrackHandle(track, [held = metadb_handle_ptr(track)](metadb_handle *) {});
}

TrackHandle trackHandleAt(const std::string &location, uint32_t subsong) {
    try {
        return heldTrack(metadb::get()->handle_create(make_playable_location(location.c_str(), subsong)).get_ptr());
    } catch (...) {
        return nullptr;
    }
}

std::shared_ptr<const SearchTracks> tracksOfHandles(const std::vector<TrackHandle> &tracks) {
    auto list = std::make_shared<metadb_handle_list>();
    for (const TrackHandle &track : tracks) list->add_item(metadb_handle_ptr(track.get()));
    return std::make_shared<HandleTracks>(std::shared_ptr<const metadb_handle_list>(std::move(list)));
}

HostFileStats statsOfTrack(const TrackHandle &track) {
    const t_filestats seen = track->get_filestats();
    return {seen.m_size, seen.m_timestamp};
}

}  // namespace search
JL_COMPONENT_END
