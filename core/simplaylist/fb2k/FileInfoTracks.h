//
//  FileInfoTracks.h
//  foo_simplaylist_mac
//
//  The host's side of a File Info panel (FileInfoPanel.h): the selection as it last came, the focus and the playing track,
//  their facts, and the events that queue the panel's passes. Main thread only.
//

#pragma once

#include "simplaylist/FileInfoPanel.h"
#include "simplaylist/fb2k/FileInfoReader.h"

#include <functional>
#include <memory>
#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

class HostFileInfoTracks final : public fileinfo::FileInfoTracks {
public:
    // stopping: whether the host is quitting.
    explicit HostFileInfoTracks(std::function<bool()> stopping) : m_stopping(std::move(stopping)) {}

    // The host's events go to the panel from here on, and it shows what is selected now. Nothing after on_quit. The panel
    // goes first, or stop() comes before it goes.
    void start(fileinfo::FileInfoPanel &panel);
    void stop() { m_watch.reset(); }
    bool attached() const { return m_watch && m_watch->attached(); }

    const metadb_handle_ptr &shownTrack() const { return m_shown; }  // null for none

    bool readable() const override { return attached() && !m_stopping(); }
    size_t selected() const override { return m_selection.get_count(); }
    std::optional<size_t> focusIndex() override;
    bool playing() override;
    bool isShown(const fileinfo::ShownTrack &track) override { return trackOf(track) == m_shown; }
    std::optional<fileinfo::TrackFacts> read(const fileinfo::ShownTrack &track) override;
    void guarded(const std::function<void()> &pass) override;

private:
    metadb_handle_ptr trackOf(const fileinfo::ShownTrack &track) const;

    std::function<bool()> m_stopping;
    metadb_handle_list m_selection;  // copied once: a pass never asks the host for it again
    metadb_handle_ptr m_playing;     // as playing() found it
    metadb_handle_ptr m_shown;
    std::unique_ptr<FileInfoWatch> m_watch;
};

JL_COMPONENT_END
