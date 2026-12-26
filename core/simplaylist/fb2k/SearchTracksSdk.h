//
//  SearchTracksSdk.h
//  foo_simplaylist_mac
//
//  SearchHost's tracks on foobar2000's handles. Main thread.
//

#pragma once

#include "simplaylist/SearchHost.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

// A list given on to the host: borrowed, or its own. As metadb_handle_list_cref throughout: a metadb_handle_list reference
// would be to a copy of the list, which may be the whole library.
class HandleTracks final : public SearchTracks {
public:
    explicit HandleTracks(metadb_handle_list_cref borrowed) : m_tracks(borrowed) {}
    explicit HandleTracks(std::shared_ptr<const metadb_handle_list> owned) : m_owned(std::move(owned)), m_tracks(*m_owned) {}

    size_t count() const override { return m_tracks.get_count(); }
    const char *path(size_t i) const override { return m_tracks[i]->get_path(); }
    uint32_t subsong(size_t i) const override { return m_tracks[i]->get_subsong_index(); }
    bool is(size_t i, const TrackHandle &track) const override { return m_tracks[i].get_ptr() == track.get(); }
    std::shared_ptr<const SearchTracks> kept() const override;
    std::shared_ptr<const SearchTracks> withoutGaps(size_t &place) const override;

    metadb_handle_list_cref list() const { return m_tracks; }

private:
    const std::shared_ptr<const metadb_handle_list> m_owned;
    metadb_handle_list_cref m_tracks;
};
// The handles behind the host's tracks. Any from elsewhere throw std::bad_cast.
metadb_handle_list_cref foundHandles(const SearchTracks &tracks);

TrackHandle heldTrack(metadb_handle *track);                              // null for null
TrackHandle trackHandleAt(const std::string &location, uint32_t subsong);   // null for a location no handle is made for
std::shared_ptr<const SearchTracks> tracksOfHandles(const std::vector<TrackHandle> &tracks);
HostFileStats statsOfTrack(const TrackHandle &track);                     // get_filestats, from memory

}  // namespace search
JL_COMPONENT_END
