//
//  FileInfoTracks.cpp
//  foo_simplaylist_mac
//

#include "FileInfoTracks.h"

#include "SDKGuard.h"

JL_COMPONENT_BEGIN(simplaylist)

using fileinfo::ShownSource;
using fileinfo::ShownTrack;

void HostFileInfoTracks::start(fileinfo::FileInfoPanel &panel) {
    FileInfoEvents events;
    events.selection = [this, &panel](metadb_handle_list_cref selection) {
        m_selection = selection;
        panel.selectionChanged();
    };
    events.focus = [&panel] { panel.focusChanged(); };
    events.playback = [&panel] { panel.playbackChanged(); };
    events.changed = [this, &panel](metadb_handle_list_cref tracks) {
        if (m_shown.is_valid() && metadb_handle_list_helper::bsearch_by_pointer(tracks, m_shown) != SIZE_MAX) panel.infoChanged();
    };
    // The panel may stay until exit(), which comes after foobar2000 has shut down.
    events.quit = [this] {
        m_selection.remove_all();
        m_playing.release();
        m_shown.release();
    };
    m_watch = std::make_unique<FileInfoWatch>(std::move(events));
    if (!m_watch->attached()) return;
    runGuarded("File Info selection seed", [&] { readSelection(m_selection); });
    panel.selectionChanged();
}

std::optional<size_t> HostFileInfoTracks::focusIndex() {
    metadb_handle_ptr focus;
    if (!playlist_manager::get()->activeplaylist_get_focus_item_handle(focus)) return std::nullopt;
    for (size_t i = 0; i < m_selection.get_count(); i++) {
        if (m_selection[i] == focus) return i;
    }
    return std::nullopt;
}

bool HostFileInfoTracks::playing() {
    m_playing.release();
    return playback_control::get()->get_now_playing(m_playing);
}

metadb_handle_ptr HostFileInfoTracks::trackOf(const ShownTrack &track) const {
    switch (track.source) {
        case ShownSource::Selection: return m_selection[track.index];
        case ShownSource::Playing: return m_playing;
        case ShownSource::None: break;
    }
    return {};
}

std::optional<fileinfo::TrackFacts> HostFileInfoTracks::read(const ShownTrack &track) {
    m_shown = trackOf(track);
    if (!m_shown.is_valid()) return std::nullopt;
    return readTrackFacts(m_shown);
}

void HostFileInfoTracks::guarded(const std::function<void()> &pass) {
    runGuarded("File Info pass", pass);
    m_playing.release();  // a panel keeps only the track it shows
}

JL_COMPONENT_END
