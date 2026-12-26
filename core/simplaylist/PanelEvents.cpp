//
//  PanelEvents.cpp
//  foo_simplaylist_mac
//

#include "PanelEvents.h"

#include <exception>

JL_COMPONENT_BEGIN(simplaylist)

PanelEvents::PanelEvents(Host host)
    : m_host(std::move(host)), m_notes([this] {
          m_host.executor.postMain(m_life.guard([this] {
              m_notes.hopArrived();
              flush();
          }));
      }) {}

void PanelEvents::toEach(std::function<void(EventPanel &)> handler) {
    if (!m_host.panels.any()) return;
    m_host.executor.postMain(m_life.guard([this, handler = std::move(handler)] {
        // Asked for before the quit, running after it. A handler could start new workers.
        if (m_host.gate.isShuttingDown()) return;
        flush();
        for (const std::shared_ptr<EventPanel> &panel : m_host.panels.all()) {
            m_host.guard([&] { handler(*panel); });
        }
    }));
}

void PanelEvents::flush() {
    const PlaylistChangesPtr changes = m_notes.take();
    if (!changes) return;
    struct Span {
        PanelEventsTrace &trace;
        explicit Span(PanelEventsTrace &t) : trace(t) { trace.flushBegins(); }
        ~Span() { trace.flushEnds(); }
    } span(m_host.trace);
    const ChangedTracksPtr tracks = m_host.takeTracks();
    // As above.
    if (m_host.gate.isShuttingDown()) return;
    const std::vector<std::shared_ptr<EventPanel>> panels = m_host.panels.all();
    if (panels.empty()) return;
    m_host.trace.flushed(*changes, tracks ? tracks->count() : 0);
    for (const std::shared_ptr<EventPanel> &panel : panels) {
        m_host.guard([&] { panel->changesCame(changes, tracks); });
    }
}

void PanelEvents::drop() {
    m_notes.take();
    m_host.takeTracks();
}

void PanelEvents::switched() {
    toEach([](EventPanel &panel) { panel.playlistSwitched(); });
    m_host.panelsMoved();
}

void PanelEvents::setChanged() {
    toEach([](EventPanel &panel) { panel.playlistSetChanged(); });
    m_host.panelsMoved();
}

void PanelEvents::selectionChanged(std::optional<PlaylistRef> playlist, bool bound) {
    toEach([playlist, bound](EventPanel &panel) { panel.selectionChanged(playlist, bound); });
}

void PanelEvents::focusChanged(std::optional<size_t> from, std::optional<size_t> to, std::optional<PlaylistRef> playlist,
                               bool bound) {
    toEach([=](EventPanel &panel) { panel.focusChanged(from, to, playlist, bound); });
}

void PanelEvents::renamed(const PlaylistRef &playlist) {
    toEach([playlist](EventPanel &panel) { panel.playlistRenamed(playlist); });
}

void PanelEvents::newTrack() { toEach([](EventPanel &panel) { panel.newTrack(); }); }

void PanelEvents::playbackStopped() { toEach([](EventPanel &panel) { panel.playbackStopped(); }); }

void PanelEvents::queueChanged() { toEach([](EventPanel &panel) { panel.queueChanged(); }); }

void PanelEvents::watch(const void *panel, const std::optional<PlaylistRef> &playlist) {
    const auto held = m_shownBy.find(panel);
    if (held != m_shownBy.end()) {
        if (playlist && held->second == *playlist) return;
        const auto shown = m_watched.find(held->second);
        if (shown != m_watched.end() && --shown->second == 0) m_watched.erase(shown);
        m_shownBy.erase(held);
    }
    if (playlist && !m_host.gate.isShuttingDown()) {
        m_shownBy.emplace(panel, *playlist);
        m_watched[*playlist]++;
    }
}

void PanelEvents::unwatchAll() {
    m_shownBy.clear();
    m_watched.clear();
}

void PanelEvents::quitPanels() {
    for (const std::shared_ptr<EventPanel> &panel : m_host.panels.all()) {
        // A throw here would end the host's shutdown and cost every panel after it its position.
        try {
            panel->saveForQuit();
        } catch (const std::exception &e) {
            m_host.say(std::string("[SimPlaylist] Save on shutdown failed: ") + e.what());
        } catch (...) {
            m_host.say("[SimPlaylist] Save on shutdown failed");
        }
        // Outside the try: a failed save must not leave detection running.
        panel->stopForQuit();
    }
}

JL_COMPONENT_END
