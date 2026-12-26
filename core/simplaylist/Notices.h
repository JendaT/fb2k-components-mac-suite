//
//  Notices.h
//
//  What the component's parts tell each other across windows: the settings, a column layout, the covers, Browsing. One hub
//  for the component, which its Main makes and hands on (fb2k/PanelParts.h). What each notice means:
//
//    Settings, Redraw  a setting changed. They mean the same: who hears one reads the settings again, compares and pays
//                      for what differs (SimPlaylistSettings.h).
//    Columns           a set's layout changed, or the group column's width, or the columns there are to choose from.
//                      columns says whose; Both also after an edit of the columns themselves. A panel reads List's again
//                      on a notice about List whatever it draws, or its next save would put an old one back. A repair
//                      isn't told, or two panels could answer each other without end.
//    Art               an answer came, image or not, for cover (ArtStore.h's artStoreKey), at some size. With no cover all
//                      that is known has been forgotten.
//    Browsing          Browsing was applied, at the start and at each change.
//    BrowserKind       the Browser came to hold a radio, or holds none any more.
//    BrowserBack       Back put an earlier screen into the Browser (BrowserHistory.h), after the write and the selection. A
//                      search element drops its running Show and takes the screen's own up again.
//
//  Main thread. Told before post returns, in the order they came to listen; who comes while one is told hears the next.
//  Who posts gives itself as from, and lets what comes from itself pass.
//
//  A platform with notices of its own takes over the way out with setRelay: post then hands them to it, and it gives each
//  one, its own included, to deliver once.
//
//  No SDK. Tested by tests/NoticesTests.cpp.
//

#pragma once

#include "common/Base.h"
#include "common/Observers.h"

#include <array>
#include <cstddef>
#include <functional>
#include <string>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

struct Notice {
    enum class Kind { Settings, Redraw, Columns, Art, Browsing, BrowserKind, BrowserBack };
    enum class Columns { Both, List, Rows };

    Kind kind = Kind::Settings;
    Columns columns = Columns::Both;
    std::string cover;
    const void *from = nullptr;

    bool about(Columns set) const { return columns == Columns::Both || columns == set; }
    bool operator==(const Notice &) const = default;
};

class Notices {
public:
    using Heard = ObserverList<const Notice &>;
    using Token = Heard::Token;

    [[nodiscard]] Token observe(Notice::Kind kind, std::function<void(const Notice &)> told) {
        return m_heard[(size_t)kind].add(std::move(told));
    }
    void post(const Notice &notice) {
        if (m_relay) {
            m_relay(notice);
        } else {
            deliver(notice);
        }
    }
    void deliver(const Notice &notice) { m_heard[(size_t)notice.kind].notify(notice); }
    void setRelay(std::function<void(const Notice &)> relay) { m_relay = std::move(relay); }

private:
    std::array<Heard, (size_t)Notice::Kind::BrowserBack + 1> m_heard;
    std::function<void(const Notice &)> m_relay;
};

JL_COMPONENT_END
