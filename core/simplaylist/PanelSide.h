//
//  PanelSide.h
//  foo_simplaylist_mac
//
//  What a panel does around an open or an edit of its session, in order: the rows go up, what goes by a row's or a track's
//  number is dropped, and the host's selection, focus and playing row are read. The panel's own part is PanelSidePort.
//
//  Main thread. No SDK. Tested by tests/PanelSideTests.cpp, and with a whole panel by the component's SimPlaylistPanelTests.
//

#pragma once

#include "PanelCommands.h"
#include "PlaylistViewportSession.h"
#include "SelectionHolderPolicy.h"
#include "SimPlaylistSettings.h"
#include "common/Collections.h"
#include "common/Executor.h"

#include <cstdint>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class PanelSidePort {
public:
    virtual ~PanelSidePort() = default;

    // --- The list ---
    virtual void setLayout(const DisplayLayout &layout) = 0;  // the frame is right when this returns
    virtual size_t groupCount() = 0;                          // estimated ones included, as in detectedGroups
    virtual IndexRange detectedGroups() = 0;
    virtual void setDurations(const std::optional<SharedList<double>> &seconds) = 0;  // one a group; none: not shown
    virtual void reload() = 0;
    virtual void redraw() = 0;
    virtual void setSelection(const IndexSet &selection) = 0;
    virtual void setFocus(int64_t track) = 0;    // -1 in these three: none
    virtual void setPlaying(int64_t track) = 0;
    virtual void setEcho(int64_t track) = 0;     // the Browser row that Now Playing is playing
    // Rows may name other tracks: a press, a waiting click or a tag edit on one means nothing now.
    virtual void tracksMayHaveChanged() = 0;
    virtual void closeTagEdit() = 0;             // unsaved
    // The playlist that a selection's anchor belongs to.
    virtual void setPlaylist(const std::optional<PlaylistRef> &ref) = 0;
    // The notes of the session's playlist, if they are others than those the rows went up with.
    virtual void refreshNotes() = 0;

    // --- What's drawn with the rows: covers, decorations, texts ---
    virtual void rowsGroupsChanged() = 0;        // other groups are about to land, not the same ones under new settings
    virtual void rowsReplaced() = 0;
    virtual void rowsMayHaveMoved() = 0;
    virtual void rowsEdited() = 0;
    virtual void rowsLeft() = 0;                 // the outgoing playlist's covers are no use now
    virtual void rowsAtPlace() = 0;              // no cover was asked for while the position wasn't final
    virtual void rowsTagged(const TrackList &tracks, const std::vector<IndexRange> &positions, bool byTrack) = 0;

    // --- The panel's other parts, told which playlist is on screen from here on ---
    virtual void adoptStyle(const std::optional<PlaylistRef> &ref) = 0;
    virtual void headerSortShows(const std::optional<PlaylistRef> &ref) = 0;
    virtual void linksShow(const std::optional<PlaylistRef> &ref) = 0;
    virtual void findShows() = 0;
    // A bound panel's: the callbacks watch that playlist now, and the band says which it is.
    virtual void boundShows(const std::optional<PlaylistRef> &ref) = 0;

    // --- Around the panel ---
    virtual void openWillBegin() = 0;            // before anything reads a position
    virtual void openBegan(const std::optional<PlaylistRef> &ref) = 0;   // a background build pauses, and one of this list stops
    virtual void landed() = 0;
    virtual void flushNoted() = 0;               // PanelHooks::flushNoted
    virtual void watchKnobRelease() = 0;
    virtual std::optional<size_t> playing(const PlaylistRef &ref) = 0;   // the playing track's place in it
    virtual std::optional<size_t> echo(const PlaylistRef &ref) = 0;      // reads nothing while Browsing is off
    virtual void followSelection(SelectionMoment moment) = 0;
};

class PanelSide final : public LayoutSink, public PanelHooks {
public:
    // All of it outlives this.
    struct Host {
        PanelSidePort &panel;
        PlaylistViewportSession &session;
        const PanelCommands &commands;
        const SimPlaylistSettings &settings;
        Executor &executor;
    };
    PanelSide() = default;
    PanelSide(const PanelSide &) = delete;
    PanelSide &operator=(const PanelSide &) = delete;
    // Before the session's first call. It isn't in the constructor, as the session needs this for its own.
    void start(const Host &host) { m_host.emplace(host); }
    // What was put off to a later turn doesn't come any more.
    void stop() { m_life.renew(); }

    void push(const GroupLayout &raw, size_t estimatedK, bool groupsChanged) override;
    void pushDurations(const GroupLayout &raw) override;
    void reload() override { m_host->panel.reload(); }
    void redraw() override { m_host->panel.redraw(); }
    size_t groupCount() override { return m_host->panel.groupCount(); }

    GroupSpec groupSpec() override;
    void openWillBegin() override { m_host->panel.openWillBegin(); }
    void openBegan(const std::optional<PlaylistRef> &active) override;
    void leftPlaylist() override { m_host->panel.rowsLeft(); }
    void rowsMayHaveMoved() override { m_host->panel.rowsMayHaveMoved(); }
    void showing(const std::optional<PlaylistRef> &ref, bool switching) override;
    void landed() override;
    void restoreEnded() override { m_host->panel.rowsAtPlace(); }
    void scheduleSecondRun(const PlaylistRef &target) override;
    void activeOpened(const std::optional<PlaylistRef> &left) override;
    void editFinished() override;
    void tracksChanged(const TrackList &tracks, const std::vector<IndexRange> &positions, bool byTrack) override {
        m_host->panel.rowsTagged(tracks, positions, byTrack);
    }
    void flushNoted() override { m_host->panel.flushNoted(); }
    void watchKnobRelease() override { m_host->panel.watchKnobRelease(); }

    // The host's selection of the panel's playlist, in the list. Nothing changes when there's no such playlist.
    void readSelection();
    void readPlaying();
    void readEcho();

private:
    std::optional<Host> m_host;
    LifeToken m_life;
};

JL_COMPONENT_END
