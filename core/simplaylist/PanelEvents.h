//
//  PanelEvents.h
//  foo_simplaylist_mac
//
//  What the panels hear of foobar2000's events, and in which order. An event reaches them one main hop later, never from
//  inside the host's callback, and only while there is a panel.
//
//  The notes first: what the item and tag callbacks noted goes to every panel, as one change, before any other handler
//  runs. Each of them reads the rows or what's in them: a switch or a change to the set of playlists opens or keeps a
//  position, the selection and the focus are row numbers, a new track and a stop set the playing row, and the queue's
//  numbers go by track. Without it, whichever hop came first would decide whether they read the rows from before an edit
//  the host has already made. One place, so an event added here gets it too.
//
//  One panel's failure stops neither the others nor the host. Main thread. Tested by tests/PanelEventsTests.cpp.
//

#pragma once

#include "PlaylistChangeFlush.h"
#include "PlaylistHost.h"
#include "QuitGate.h"
#include "common/Executor.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class EventPanel {
public:
    virtual ~EventPanel() = default;
    virtual void playlistSwitched() = 0;
    // Playlists were made, removed or moved: numbers have shifted, and another one may be active by now.
    virtual void playlistSetChanged() = 0;
    // The same objects for every panel. tracks: those whose tags changed, null for none.
    virtual void changesCame(const PlaylistChangesPtr &changes, const ChangedTracksPtr &tracks) = 0;
    // bound: of a watched playlist that isn't the active one, which only a bound panel showing it takes. Otherwise the active
    // one's, which is named only while a playlist is watched, as nobody else reads it.
    virtual void selectionChanged(const std::optional<PlaylistRef> &playlist, bool bound) = 0;
    virtual void focusChanged(std::optional<size_t> from, std::optional<size_t> to, const std::optional<PlaylistRef> &playlist,
                              bool bound) = 0;
    // A watched playlist, active or not.
    virtual void playlistRenamed(const PlaylistRef &playlist) = 0;
    virtual void newTrack() = 0;
    virtual void playbackStopped() = 0;
    virtual void queueChanged() = 0;

    // On Windows the window's own quit comes first and has done both already (PanelInput::quitting in fb2k/PanelView.h): then
    // neither does anything.
    //
    // At quit, after the gate has closed: plain writes, with nothing that could start a worker. Column widths that wait for a
    // gesture's end, and the position. May throw.
    virtual void saveForQuit() = 0;
    // Then, whether or not that worked: detection stops and the tracks go.
    virtual void stopForQuit() = 0;
};

// The panels that exist.
class EventPanels {
public:
    virtual ~EventPanels() = default;
    virtual bool any() = 0;
    // They live as long as what is returned, however a handler changes the set.
    virtual std::vector<std::shared_ptr<EventPanel>> all() = 0;
};

// For the Mac's probe.
class PanelEventsTrace {
public:
    virtual ~PanelEventsTrace() = default;
    // Around a flush with something to take.
    virtual void flushBegins() {}
    virtual void flushEnds() {}
    // Once a flush that reaches a panel, before the first one.
    virtual void flushed(const PlaylistChanges &, size_t /*changedTracks*/) {}
};

class PanelEvents {
public:
    // All of it outlives this.
    struct Host {
        Executor &executor;
        QuitGate &gate;
        EventPanels &panels;
        PanelEventsTrace &trace;
        std::function<void(const std::function<void()> &handler)> guard;   // runs it, says what it threw and swallows it
        std::function<void(const std::string &line)> say;                  // to the console
        std::function<ChangedTracksPtr()> takeTracks;                      // those that wait beside the notes; null for none
        std::function<void()> panelsMoved;   // after a switch or a change to the set, behind the panels' own hop
    };
    explicit PanelEvents(Host host);

    // --- The notes, from inside the host's callbacks ---

    // With no panel there's nothing to note.
    bool wanted() { return m_host.panels.any(); }
    PlaylistChangeFlush &notes() { return m_notes; }
    // Noted, and not yet with the panels: a list read now may already hold an edit the next flush will bring.
    bool pending() const { return m_notes.hasPending(); }
    // To the panels now, if anything waits. The first note arms a hop that does it, and every other event does it first.
    void flush();
    // Nothing more will be noted: what waits is dropped.
    void drop();

    // --- The other events ---

    void switched();
    void setChanged();
    void selectionChanged(std::optional<PlaylistRef> playlist, bool bound);
    void focusChanged(std::optional<size_t> from, std::optional<size_t> to, std::optional<PlaylistRef> playlist, bool bound);
    void renamed(const PlaylistRef &playlist);
    void newTrack();
    void playbackStopped();
    void queueChanged();

    // --- The playlists bound panels show ---

    // The one this panel shows, none for none, in place of what it showed before. Nothing new once the host quits.
    void watch(const void *panel, const std::optional<PlaylistRef> &playlist);
    bool isWatched(const PlaylistRef &playlist) const { return m_watched.count(playlist) > 0; }
    bool anyWatched() const { return !m_watched.empty(); }
    void unwatchAll();

    // Each panel saves and stops.
    void quitPanels();

private:
    void toEach(std::function<void(EventPanel &)> handler);

    const Host m_host;
    PlaylistChangeFlush m_notes;
    std::unordered_map<const void *, PlaylistRef> m_shownBy;
    std::unordered_map<PlaylistRef, size_t, PlaylistRefHash> m_watched;  // by how many panels
    LifeToken m_life;
};

JL_COMPONENT_END
