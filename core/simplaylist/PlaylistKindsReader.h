//
//  PlaylistKindsReader.h
//  foo_simplaylist_mac
//
//  The reader of the suite's kinds key, jl.playlist.kinds (common/PlaylistKinds.h), and what a panel's kind needs besides
//  (KindStyle.h). plorg writes the key's linked family, markSavedRadio the radio one.
//
//  - The start is one main hop after on_init: the host watches the key from then, and it is read. A panel that resolves a
//    kind before that reads the key then, so a linked playlist is right from its first draw.
//  - It is read again at every playlist switch and when Browsing changed (refresh), at most once a turn of the main thread,
//    and one hop after a change was heard (changed), once however many came. When the marked playlists changed, the panels
//    hear of it one hop later, never from inside the caller, which may be a panel's open.
//  - What the Browser holds decides between the search view and a radio. A panel on it asks again in the flush that brings it
//    the change; the search strip, which may have no panel, hears browserKindChanged, one hop after the change.
//
//  Main thread. Tested by tests/PlaylistKindsReaderTests.cpp.
//

#pragma once

#include "KindMarks.h"
#include "KindStyle.h"
#include "MainHop.h"
#include "RolePanelPlan.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)

class PlaylistKindsHost {
public:
    virtual ~PlaylistKindsHost() = default;
    // Calls changed() for each change of the key it hears of, until unwatch. On any thread: foobar2000 doesn't say on which
    // its notify runs.
    virtual void watch(std::function<void()> changed) = 0;
    virtual void unwatch() = 0;
    virtual std::string readMarks() = 0;
    virtual void writeMarks(const std::string &marks) = 0;
    // The router's cached mode; and the same, or before the router has applied it what it will find.
    virtual bool browsingOn() = 0;
    virtual bool browsingOnNow() = 0;
    // The playlist recorded for the role, and whether the Browser holds a source's radio. Asked with Browsing on.
    virtual std::optional<PlaylistRef> owner(PanelRole role) = 0;
    virtual bool browserHoldsRadio() = 0;
    // The kind's style key, as acceptedKindStyle has it. Asked only for a kind other than Main.
    virtual int64_t kindStyle(PlaylistKind kind) = 0;

    // Every panel resolves its kind again; the search strip's icons do.
    virtual void marksChanged() = 0;
    virtual void browserKindChanged() = 0;
    // For the Mac's probe: the reader has read the key, which marks this many playlists as linked.
    virtual void noteRead(size_t linked) = 0;
};

class PlaylistKindsReader {
public:
    // Both outlive this.
    PlaylistKindsReader(Executor &executor, PlaylistKindsHost &host);

    void start();
    // Nothing is read, written or said from here on.
    void stop();

    // The key may have changed.
    void changed();
    void refresh();

    // What a panel shows, resolved: its kind and the style its settings take. role is its jl_bind role, shown the playlist it
    // shows, layout its jl_style. The key is read first if nothing has read it yet.
    KindPin resolve(KindRoleBind role, const std::optional<PlaylistRef> &shown, std::optional<DisplayStyle> layout);

    // A playlist just saved from a radio: its mark, of the radio family, into the key, the other marks kept. Written only when
    // the text changes. Never from inside a playlist callback.
    void markSavedRadio(const PlaylistRef &saved, std::string_view kind);

    // The kind of what the Browser shows: Radio while it holds one, else Search.
    PlaylistKind browserKind();
    // Some playlist's tracks changed, or a playlist, which may be the Browser, was made or removed. With Browsing on, one hop
    // later, browserKind is read and said if it isn't what it was. Reads nothing here, so a playlist callback may call it.
    void browserMayHaveChanged();

private:
    void readKey();

    Executor &m_executor;
    PlaylistKindsHost &m_host;
    KindsMap m_map;
    bool m_started = false;
    bool m_stopped = false;
    bool m_readThisTurn = false;
    std::optional<PlaylistKind> m_browserKind;  // as last read; none before, or once Browsing was off
    MainHop m_reread, m_tell, m_browserHop;
    LifeToken m_life;
};

JL_COMPONENT_END
