//
//  TidalTrackInfo.cpp
//

#include "tidal/fb2k/TidalTrackInfo.h"

#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalHost.h"

JL_COMPONENT_BEGIN(tidal)

void setTags(file_info &info, const std::vector<Tag> &tags) {
    for (const Tag &tag : tags) {
        info.meta_set(tag.name, tag.values.front().c_str());
        for (std::size_t i = 1; i < tag.values.size(); ++i) info.meta_add(tag.name, tag.values[i].c_str());
    }
}

void setGain(file_info &info, const GainTags &gain) {
    if (gain.isEmpty()) return;
    replaygain_info out = info.get_replaygain();
    if (gain.trackGain) out.m_track_gain = *gain.trackGain;
    if (gain.trackPeak) out.m_track_peak = *gain.trackPeak;
    if (gain.albumGain) out.m_album_gain = *gain.albumGain;
    if (gain.albumPeak) out.m_album_peak = *gain.albumPeak;
    info.set_replaygain(out);
}

static void logTag(const Tag &tag) {
    std::string values;
    for (const std::string &value : tag.values) values += (values.empty() ? "" : "; ") + value;
    logDebug(std::string("TidalInfoReader: set ") + tag.name + "=" + values);
}

void applyTrack(file_info &info, const Track &track, bool isLogged) {
    const std::vector<Tag> tags = trackTags(track, component().platform.services.albumArtists.cachedArtist(track.albumId.value_or("")));
    setTags(info, tags);
    if (isLogged) {
        for (const Tag &tag : tags) {
            if (std::string_view(tag.name) == "TITLE" || std::string_view(tag.name) == "ARTIST") logTag(tag);
        }
    }
    if (const auto length = trackLength(track, info.get_length())) info.set_length(*length);
    if (TidalConfig::isReplayGainEnabled()) setGain(info, catalogueGain(track));
}

void fillTrackInfo(file_info &info, const Track &track) {
    applyTrack(info, track);
    if (!track.id.empty()) info.info_set(kMetadataTrackId.data(), track.id.c_str());
}

bool storedInfo(const std::string &path, metadb_info_container::ptr &out) {
    metadb_handle_ptr handle;
    metadb::get()->handle_create(handle, make_playable_location(path.c_str(), 0));
    return handle->get_info_ref(out);
}

void keepStoredAlbumArtist(file_info &info, const metadb_info_container::ptr &stored) {
    if (info.meta_exists("ALBUM ARTIST")) return;
    const char *const artist = stored->info().meta_get("ALBUM ARTIST", 0);
    if (artist && *artist) info.meta_set("ALBUM ARTIST", artist);
}

t_filestats unknownStats() {
    t_filestats out;
    out.m_size = filesize_invalid;
    out.m_timestamp = filetimestamp_invalid;
    return out;
}

std::size_t stripStoredReplayGain() {
    const auto playlists = playlist_manager::get();
    metadb_handle_list handles;
    for (t_size p = 0; p < playlists->get_playlist_count(); ++p) {
        metadb_handle_list items;
        playlists->playlist_get_all_items(p, items);
        for (t_size i = 0; i < items.get_count(); ++i) {
            if (isPlayableTrackUrl(items[i]->get_path())) handles.add_item(items[i]);
        }
    }
    handles.sort_by_pointer_remove_duplicates();

    const auto hints = metadb_io_v2::get()->create_hint_list();
    std::size_t changed = 0;
    for (t_size i = 0; i < handles.get_count(); ++i) {
        metadb_info_container::ptr stored;
        if (!handles[i]->get_info_ref(stored)) continue;
        const replaygain_info gain = stored->info().get_replaygain();
        if (!gain.is_track_gain_present() && !gain.is_album_gain_present() && !gain.is_track_peak_present() &&
            !gain.is_album_peak_present()) continue;
        file_info_impl copy(stored->info());
        copy.reset_replaygain();
        // Fresh, or the hint ranks below the info already stored and is dropped.
        hints->add_hint(handles[i], copy, stored->stats(), true);
        ++changed;
    }
    // on_done() refreshes every playlist and viewer, so only when it matters.
    if (changed > 0) hints->on_done();
    return changed;
}

JL_COMPONENT_END
