//
//  FileInfoPanel.h
//  foo_simplaylist_mac
//
//  When a File Info panel reads and what it then shows (display-profiles design B.2, B.5). Each event that may change the
//  track or its facts queues one pass on the main thread; whatever else comes before it runs is that same pass. A pass whose
//  track is the one shown, with its info as it was, only sets the caption. While the panel is hidden a pass only marks it,
//  and the next show runs it.
//
//  FileInfoTracks is the host's side (fb2k/FileInfoTracks.h), FileInfoScreen the window's. Main thread only.
//  Tested by tests/FileInfoPanelTests.cpp.
//

#pragma once

#include "FileInfoModel.h"
#include "common/Executor.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)
namespace fileinfo {

struct FileInfoTracks {
    virtual ~FileInfoTracks() = default;
    virtual bool readable() const = 0;                   // false once the host quits: nothing reads it then
    virtual size_t selected() const = 0;                 // tracks in the last selection the host reported
    virtual std::optional<size_t> focusIndex() = 0;      // where the focus track first is in it; asked for with several selected
    virtual bool playing() = 0;                          // asked for with none selected; the track is kept for the two below
    virtual bool isShown(const ShownTrack &track) = 0;   // whether it is the one last given to read(), or both are none
    virtual std::optional<TrackFacts> read(const ShownTrack &track) = 0;  // nothing for none
    virtual void guarded(const std::function<void()> &pass) = 0;          // runs it: the host may throw in it
};

struct FileInfoScreen {
    virtual ~FileInfoScreen() = default;
    virtual bool showing() = 0;  // in a window, and nothing hides it
    virtual void show(const FileInfoView &view) = 0;
    virtual void setCaption(const std::string &caption) = 0;
};

class FileInfoPanel {
public:
    // All three outlive the panel.
    FileInfoPanel(FileInfoTracks &tracks, FileInfoScreen &screen, Executor &executor, DateFormatter formatDate,
                  path::Style style = path::kNative)
        : m_tracks(tracks), m_screen(screen), m_executor(executor), m_formatDate(std::move(formatDate)), m_style(style) {}

    void selectionChanged();
    void focusChanged();     // picks among several selected only
    void playbackChanged();  // the playing track shows only with nothing selected
    void infoChanged();      // the shown track's
    void lookChanged();      // the text's size
    void shown();            // the panel came to show, or may have

    const FileInfoView &view() const { return m_view; }
    // What the two copy commands put on the clipboard, always UTF-8. "": nothing, which a single byte that isn't UTF-8
    // makes of the whole.
    std::string copyAllText() const;
    std::string copyPathText() const;

    struct State {
        ShownTrack track;
        size_t selected = 0;  // at the last pass
        size_t metas = 0, infos = 0;
        bool infoLoaded = false;
        uint64_t events = 0, passes = 0, renders = 0;
        bool queued = false, waitsForShow = false;
    };
    const State &state() const { return m_state; }

private:
    void queuePass();
    void runPass();
    void pass();

    FileInfoTracks &m_tracks;
    FileInfoScreen &m_screen;
    Executor &m_executor;
    DateFormatter m_formatDate;
    path::Style m_style;
    FileInfoView m_view;
    State m_state;
    bool m_stale = true;  // the next pass renders whatever track it finds
    LifeToken m_life;
};

}  // namespace fileinfo
JL_COMPONENT_END
