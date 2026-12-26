//
//  PanelCallbacks.h
//  foo_simplaylist_mac
//
//  SimPlaylist's callbacks in foobar2000, what each does, and the order in which the component's parts start and quit.
//  PanelEvents.h has what the panels hear of them. Main thread, as the callbacks are.
//

#pragma once

#include "PlaylistNotesService.h"
#include "ProfileLayouts.h"
#include "simplaylist/PanelEvents.h"

#include <SDK/foobar2000.h>

#include <memory>

JL_COMPONENT_BEGIN(simplaylist)

// The component's other parts, as the callbacks use them.
class PanelCallbackParts {
public:
    virtual ~PanelCallbackParts() = default;

    // --- Events ---

    // Files' tags were read or written. First of all, as what's in memory outlives every panel.
    virtual void artMayHaveChanged(metadb_handle_list_cref tracks) = 0;
    virtual void browserMayHaveChanged() = 0;   // PlaylistKindsReader.h
    virtual void panelsMoved() = 0;             // the status line looks at the panels again
    // A playback start and a new track are when the decoder opens and fills its buffer: the background builder pauses.
    virtual void playbackActivity() = 0;

    // --- on_init ---

    virtual void startPlayingGuard() = 0;
    virtual void startLibrarySort() = 0;
    virtual void startFinderOpen() = 0;
    virtual void startRouter() = 0;
    virtual void startKinds() = 0;

    // --- on_quit, in this order ---

    virtual void stopRouter() = 0;       // its lock comes off the Browser and no hop of its runs from here on
    virtual void stopKinds() = 0;
    virtual void closeGate() = 0;        // nothing that starts from here on reaches the host from a worker
    virtual void stopSorts() = 0;        // aborted, so the wait at the end isn't its timeout
    virtual void stopSearch() = 0;
    virtual void stopWelcome() = 0;
    virtual void stopStatus() = 0;
    virtual void stopArt() = 0;
    virtual void stopBuilder() = 0;
    // Here the panels save.
    virtual void flushLayouts() = 0;     // waits for the writes already queued
    virtual void stopPlayingGuard() = 0;
    // The callback of every playlist goes.
    virtual void stopLibrarySort() = 0;
    virtual void stopFinderOpen() = 0;
    // The other callbacks go. Then how many workers are still in after that time at most.
    virtual size_t waitForWorkers(Millis limit) = 0;
};

// For the Mac's probe.
class PanelCallbacksTrace : public PanelEventsTrace {
public:
    virtual void switchHeard() {}
    virtual void tagsBegin() {}
    virtual void tagsEnd(size_t /*tracks*/, bool /*fromHook*/, bool /*noted*/) {}
    virtual void gateClosed() {}
    virtual void waitBegins() {}
    virtual void waitEnded(size_t /*stillRunning*/) {}
};

// One in a process, whose playback and queue services use it. Never destroyed.
class PanelCallbacks {
public:
    // All of it outlives this.
    struct Host {
        Executor &executor;
        QuitGate &gate;
        EventPanels &panels;
        PanelCallbackParts &parts;
        PanelCallbacksTrace &trace;
        ProfileLayouts &layouts;
        PlaylistNotesService &notes;   // followed here, and saved after flushLayouts, while the callback of every playlist still listens
    };
    explicit PanelCallbacks(Host host);
    ~PanelCallbacks();
    PanelCallbacks(const PanelCallbacks &) = delete;
    PanelCallbacks &operator=(const PanelCallbacks &) = delete;

    void start();
    void quit();

    PanelEvents &events() { return m_events; }
    PlaylistNotesStore &notes() { return m_host.notes.store(); }
    // PanelEvents::watch, with a callback of its own for as long as any playlist is watched.
    void watch(const void *panel, const std::optional<PlaylistRef> &playlist);
    // The active playlist's selection.
    void selectionChanged();
    void playbackActivity() { m_host.parts.playbackActivity(); }

private:
    class Active;
    class Tags;
    class Every;
    class Watched;

    // The active playlist, for a change the panels' own callback heard: none while no playlist is watched, and then the host
    // isn't asked.
    std::optional<PlaylistRef> activeIfWatched() const;

    const Host m_host;
    std::shared_ptr<metadb_handle_list> m_tracks;  // the tags' notes'
    PanelEvents m_events;
    std::unique_ptr<Active> m_active;
    std::unique_ptr<Tags> m_tags;
    std::unique_ptr<Every> m_every;
    std::unique_ptr<Watched> m_watched;
};

JL_COMPONENT_END
