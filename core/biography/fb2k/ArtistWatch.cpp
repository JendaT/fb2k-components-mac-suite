#include "biography/fb2k/ArtistWatch.h"
#include "biography/ShownTrack.h"
JL_COMPONENT_BEGIN(biography)
namespace {
std::optional<std::size_t> known(t_size index) { return index == pfc::infinite_size ? std::nullopt : std::optional<std::size_t>(index); }

metadb_handle_ptr selectedTrack() {
    const auto playlists = playlist_manager::get();
    const auto active = known(playlists->get_active_playlist());
    if (!active) return {};
    const auto focus = known(playlists->playlist_get_focus_item(*active));
    if (!focus) return {};
    const t_size count = playlists->playlist_get_item_count(*active);
    pfc::bit_array_bittable selection(count);
    playlists->playlist_get_selection_mask(*active, selection);
    metadb_handle_ptr track;
    if (const auto item = shownItem(count, focus, [&](std::size_t i) { return selection.get(i); })) playlists->playlist_get_item_handle(track, *active, *item);
    return track;
}

std::string trackArtist(const metadb_handle_ptr& track) {
    metadb_info_container::ptr info;
    if (!track.is_valid() || !track->get_info_ref(info) || !info.is_valid()) return {};
    return artistOf([&](const char* name) { return info->info().meta_get(name, 0); });
}
}

void ArtistWatch::playing(metadb_handle_ptr track) {
    playing_ = track;
    tell();
}

void ArtistWatch::stopped(bool anotherFollows) {
    playing_.release();
    if (!anotherFollows) tell();
}

void ArtistWatch::selectionChanged() { tell(); }

void ArtistWatch::tell() {
    metadb_handle_ptr track = selectedTrack();
    if (!track.is_valid()) track = playing_;
    executor_->postMain([this, artist = trackArtist(track)] { observers_.notify(artist); });
}

ArtistWatch& artistWatch() {
    static ArtistWatch& watch = *new ArtistWatch(hostExecutor());
    return watch;
}
JL_COMPONENT_END
