#include "cloud_streamer/fb2k/AddToPlaylist.h"
JL_COMPONENT_BEGIN(cloud_streamer)

namespace {
// The place is the one from when it was added, whatever happened to the playlists since.
class InsertWhenRead : public process_locations_notify {
public:
    InsertWhenRead(t_size playlist, t_size place, bool play, const char* location)
        : m_playlist(playlist), m_place(place), m_play(play), m_location(location) {}

    const char* location() const { return m_location.c_str(); }

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0) return;
        auto pm = playlist_manager::get();
        if (m_playlist >= pm->get_playlist_count()) return;
        pm->playlist_insert_items(m_playlist, m_place, items, pfc::bit_array_false());
        if (m_play) pm->playlist_execute_default_action(m_playlist, m_place);
    }
    void on_aborted() override {}

private:
    const t_size m_playlist, m_place;
    const bool m_play;
    const pfc::string8 m_location;                                 // foobar2000 is given a pointer to it
};
}

void addToActivePlaylist(const std::string& location, bool play) {
    auto pm = playlist_manager::get();
    t_size active = pm->get_active_playlist();
    if (active == pfc::infinite_size) {
        active = pm->get_playlist_count() == 0 ? pm->create_playlist_autoname(0) : 0;
        pm->set_active_playlist(active);
    }

    auto notify = fb2k::service_new<InsertWhenRead>(active, pm->playlist_get_item_count(active), play, location.c_str());
    pfc::list_t<const char*> locations;
    locations.add_item(notify->location());
    playlist_incoming_item_filter_v2::get()->process_locations_async(
        locations, playlist_incoming_item_filter_v2::op_flag_no_filter | playlist_incoming_item_filter_v2::op_flag_delay_ui,
        nullptr, nullptr, nullptr, notify);
}

JL_COMPONENT_END
