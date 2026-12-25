//
//  FileInfoPanel.cpp
//  foo_simplaylist_mac
//

#include "FileInfoPanel.h"

#include "HostText.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace fileinfo {

void FileInfoPanel::selectionChanged() {
    queuePass();
}

void FileInfoPanel::focusChanged() {
    if (m_tracks.selected() > 1) queuePass();
}

void FileInfoPanel::playbackChanged() {
    if (m_tracks.selected() == 0) queuePass();
}

void FileInfoPanel::infoChanged() {
    m_stale = true;
    queuePass();
}

void FileInfoPanel::lookChanged() {
    m_stale = true;
    queuePass();
}

void FileInfoPanel::shown() {
    if (m_state.waitsForShow && m_screen.showing()) queuePass();
}

std::string FileInfoPanel::copyAllText() const {
    return readHostText(copyText(m_view)).value_or("");
}

std::string FileInfoPanel::copyPathText() const {
    return readHostText(m_view.copyPath).value_or("");
}

void FileInfoPanel::queuePass() {
    m_state.events++;
    if (m_state.queued) return;
    m_state.queued = true;
    m_executor.postMain(m_life.guard([this] { runPass(); }));
}

void FileInfoPanel::runPass() {
    m_state.queued = false;
    if (!m_tracks.readable()) return;
    if (!m_screen.showing()) {
        m_state.waitsForShow = true;
        return;
    }
    m_state.waitsForShow = false;
    m_state.passes++;
    m_tracks.guarded([this] { pass(); });
}

void FileInfoPanel::pass() {
    const size_t count = m_tracks.selected();
    const std::optional<size_t> focus = count > 1 ? m_tracks.focusIndex() : std::nullopt;
    const ShownTrack track = pickShownTrack(count, focus, count == 0 && m_tracks.playing());
    const bool same = !m_stale && track.source == m_state.track.source && m_tracks.isShown(track);
    m_state.track = track;
    m_state.selected = count;
    if (same) {
        // Only its place in the selection can differ.
        m_view.caption = captionFor(track, count);
        m_screen.setCaption(m_view.caption);
        return;
    }
    m_stale = false;
    const std::optional<TrackFacts> facts = m_tracks.read(track);
    m_state.metas = facts ? facts->metas.size() : 0;
    m_state.infos = facts ? facts->infos.size() : 0;
    m_state.infoLoaded = facts && facts->infoLoaded;
    m_view = buildView(track, count, facts ? &*facts : nullptr, m_formatDate, m_style);
    m_screen.show(m_view);
    m_state.renders++;
}

}  // namespace fileinfo
JL_COMPONENT_END
