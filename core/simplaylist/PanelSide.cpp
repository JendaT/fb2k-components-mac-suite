//
//  PanelSide.cpp
//  foo_simplaylist_mac
//

#include "PanelSide.h"

#include "GroupLayout.h"
#include "OpenPathMarks.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

int64_t orNone(const std::optional<size_t> &track) { return track ? static_cast<int64_t>(*track) : -1; }

// The two steps of deriving what's shown, as the open path's intervals.
void timeDeriveStep(DeriveStep step, bool ended) {
    if (step == DeriveStep::Filter) {
        if (ended) SPL_END(apply_filter);
        else SPL_BEGIN(apply_filter);
    } else {
        if (ended) SPL_END(apply_pad);
        else SPL_BEGIN(apply_pad);
    }
}

}  // namespace

// The one way the rows change, with new groups or new settings.
void PanelSide::push(const GroupLayout &raw, size_t estimatedK, bool groupsChanged) {
    PanelSidePort &panel = m_host->panel;
    if (groupsChanged) panel.rowsGroupsChanged();
    SPL_BEGIN(apply);
    panel.setLayout(deriveDisplayLayout(raw, displayPolicy(m_host->settings), estimatedK, timeDeriveStep));
    panel.rowsReplaced();
    SPL_END(apply, static_cast<int32_t>(raw.groupStarts.size()));
}

// What the headers show. It's always the layout's: detection sums it off main as it reads.
void PanelSide::pushDurations(const GroupLayout &raw) {
    PanelSidePort &panel = m_host->panel;
    const bool shown = m_host->settings.showGroupDuration && !raw.groupStarts.empty() && raw.groupDurations.size() == raw.groupStarts.size();
    SPL_BEGIN(dur_walk);
    panel.setDurations(shown ? displayGroupDurations(raw.groupDurations, panel.detectedGroups(), panel.groupCount()) : std::nullopt);
    SPL_END(dur_walk, static_cast<int32_t>(raw.groupStarts.size()));
}

GroupSpec PanelSide::groupSpec() { return simplaylist::groupSpec(m_host->settings); }

// Every change to a playlist comes through an open or an edit, and a correction through neither, as it changes no track.
void PanelSide::openBegan(const std::optional<PlaylistRef> &active) {
    m_host->panel.tracksMayHaveChanged();
    m_host->panel.openBegan(active);
}

// On a switch the panel first takes the incoming playlist's display style, before the open reads the group spec or
// derives; a refresh keeps the style it shows.
//
// A header sort's mark ends when the panel shows another playlist, or none. So does a clicked link's wait, and an open tag
// edit: its row is another playlist's now. A refresh of the same playlist leaves the edit to tracksMayHaveChanged, which
// on a switch still read the playlist left.
//
// A bound panel's band is told here rather than at landed, which an empty or gone playlist's open never reaches.
void PanelSide::showing(const std::optional<PlaylistRef> &ref, bool switching) {
    PanelSidePort &panel = m_host->panel;
    if (switching) panel.adoptStyle(ref);
    panel.headerSortShows(ref);
    panel.linksShow(ref);
    if (switching || !ref) panel.closeTagEdit();
    panel.findShows();
    if (!m_host->session.followsActive()) panel.boundShows(ref);
    panel.setPlaylist(ref);
    // The empty list was pushed while the playlist left was still the panel's, with its notes.
    if (!ref) panel.refreshNotes();
}

// An edit the session can't build on lands here, not in editFinished: an undo in a grouped list, which puts back the
// selection of its point. So a bound panel that has the focus sets its tracks again here too.
void PanelSide::landed() {
    m_host->panel.refreshNotes();   // a reorder can keep every group, and then no rows were pushed
    SPL_BEGIN(sel_sync);
    readSelection();
    SPL_END(sel_sync);

    m_host->panel.setFocus(m_host->commands.hostFocus());

    SPL_BEGIN(playing);
    readPlaying();
    SPL_END(playing);
    readEcho();

    m_host->panel.followSelection(SelectionMoment::SelectionChanged);
    m_host->panel.landed();
}

void PanelSide::scheduleSecondRun(const PlaylistRef &target) {
    m_host->executor.postMain(m_life.guard([this, target] { m_host->session.secondRun(target); }));
}

// A pushed index means nothing in the playlist left or in the one opened. A push in a playlist this panel never showed is
// another panel's.
void PanelSide::activeOpened(const std::optional<PlaylistRef> &left) {
    PanelCommands::forgetPushedFocusIn(left);
    PanelCommands::forgetPushedFocusIn(m_host->session.current());
    m_host->panel.followSelection(SelectionMoment::ActiveOpened);
}

// The tracks selected may be others now, for a bound panel that has the focus.
void PanelSide::editFinished() {
    PanelSidePort &panel = m_host->panel;
    panel.tracksMayHaveChanged();
    panel.rowsEdited();
    panel.refreshNotes();
    readSelection();
    panel.setFocus(m_host->commands.hostFocus());
    readPlaying();
    readEcho();
    panel.reload();
    panel.followSelection(SelectionMoment::SelectionChanged);
}

void PanelSide::readSelection() {
    if (const std::optional<IndexSet> selection = m_host->commands.hostSelection()) m_host->panel.setSelection(*selection);
}

// None first: the row it stays on is drawn anew too, as its texts may go by what plays.
void PanelSide::readPlaying() {
    m_host->panel.setPlaying(-1);
    const std::optional<PlaylistRef> &ref = m_host->session.current();
    const std::optional<size_t> track = ref ? m_host->panel.playing(*ref) : std::nullopt;
    if (track) m_host->panel.setPlaying(orNone(track));
}

void PanelSide::readEcho() {
    const std::optional<PlaylistRef> &ref = m_host->session.current();
    m_host->panel.setEcho(orNone(ref ? m_host->panel.echo(*ref) : std::nullopt));
}

JL_COMPONENT_END
