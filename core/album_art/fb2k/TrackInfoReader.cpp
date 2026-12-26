#include "album_art/fb2k/TrackInfoReader.h"

JL_COMPONENT_BEGIN(album_art)

std::optional<TrackInfo> trackInfoOf(const metadb_handle_ptr& track) {
    if (!track.is_valid()) return std::nullopt;
    metadb_info_container::ptr info;
    const bool known = track->get_info_ref(info) && info.is_valid();
    pfc::string8 native;
    const bool found = filesystem::g_get_native_path(track->get_path(), native);
    TrackInfo read = readTrackInfo([&](const char* field) { return known ? info->info().meta_get(field, 0) : nullptr; }, track->get_path(), path::kNative,
                         found ? std::optional<std::string>(native.c_str()) : std::nullopt);
    read.subsong = track->get_subsong_index();
    return read;
}

JL_COMPONENT_END
