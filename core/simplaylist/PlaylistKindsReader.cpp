//
//  PlaylistKindsReader.cpp
//  foo_simplaylist_mac
//

#include "PlaylistKindsReader.h"

JL_COMPONENT_BEGIN(simplaylist)

PlaylistKindsReader::PlaylistKindsReader(Executor &executor, PlaylistKindsHost &host)
    : m_executor(executor),
      m_host(host),
      m_reread(executor, [this] {
          if (!m_stopped) readKey();
      }),
      m_tell(executor, [this] {
          if (!m_stopped) m_host.marksChanged();
      }),
      m_browserHop(executor, [this] {
          if (m_stopped || !m_host.browsingOn()) return;
          const PlaylistKind kind = browserKind();
          if (m_browserKind == kind) return;
          m_browserKind = kind;
          m_host.browserKindChanged();
      }) {}

void PlaylistKindsReader::start() {
    if (m_started) return;
    m_started = true;
    m_executor.postMain(m_life.guard([this] {
        if (m_stopped) return;
        // From another thread a hop first, as changed() reads what main writes.
        m_host.watch([this, &executor = m_executor, later = Task(m_life.guard([this] { changed(); }))] {
            if (executor.onMain()) {
                changed();
            } else {
                executor.postMain(later);
            }
        });
        readKey();
    }));
}

void PlaylistKindsReader::stop() {
    m_stopped = true;
    m_host.unwatch();
}

void PlaylistKindsReader::changed() {
    if (!m_stopped) m_reread.ask();
}

void PlaylistKindsReader::refresh() {
    if (m_stopped || m_readThisTurn) return;
    m_readThisTurn = true;
    m_executor.postMain(m_life.guard([this] { m_readThisTurn = false; }));
    readKey();
}

void PlaylistKindsReader::readKey() {
    const KindsMap::Take take = m_map.take(m_host.readMarks());
    m_host.noteRead(m_map.linkedCount());
    if (take == KindsMap::Take::Changed) m_tell.ask();
}

KindPin PlaylistKindsReader::resolve(KindRoleBind role, const std::optional<PlaylistRef> &shown,
                                     std::optional<DisplayStyle> layout) {
    if (!m_stopped && !m_map.read()) readKey();
    const PlaylistKind kind = panelKind(
        role, shown, [this] { return m_host.browsingOnNow(); }, [this] { return m_host.owner(PanelRole::Browser); },
        [this] { return m_host.browserHoldsRadio(); }, [this](const PlaylistRef &ref) { return m_map.kindOf(ref); },
        [this] { return m_host.owner(PanelRole::NowPlaying); });
    return resolveKindPin(layout, kind, [this](PlaylistKind of) { return m_host.kindStyle(of); });
}

void PlaylistKindsReader::markSavedRadio(const PlaylistRef &saved, std::string_view kind) {
    if (m_stopped) return;
    const std::string marks = m_host.readMarks();
    const std::string marked = withRadioMark(marks, saved, kind);
    if (marked == marks) return;
    m_host.writeMarks(marked);
    changed();  // not every write is heard of
}

PlaylistKind PlaylistKindsReader::browserKind() {
    return m_host.browsingOn() && m_host.browserHoldsRadio() ? PlaylistKind::Radio : PlaylistKind::Search;
}

void PlaylistKindsReader::browserMayHaveChanged() {
    if (!m_host.browsingOn()) {
        m_browserKind.reset();  // the events since aren't followed
        return;
    }
    if (!m_stopped) m_browserHop.ask();
}

JL_COMPONENT_END
