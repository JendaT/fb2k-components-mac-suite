//
//  PanelSelection.h
//  foo_simplaylist_mac
//
//  A panel's selection holder of the host (ui_selection_holder), which the Selection Properties and the like follow, and
//  what it's told when: SelectionHolderPolicy.h over this panel and the bound ones.
//
//  Main thread.
//

#pragma once

#include "simplaylist/SelectionHolderPolicy.h"

#include <SDK/foobar2000.h>

#include <functional>
#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

class PanelSelection final : SelectionHolderPort {
public:
    struct Host {
        bool bound = false;             // shows a playlist of its own, whichever one is active
        std::function<bool()> focused;  // its list has the keyboard
        // The host's number of the playlist shown while that's the one the panel is to show. None when it shows nothing,
        // or another one for a moment before it opens again.
        std::function<std::optional<size_t>()> playlist;
    };
    // Counted among the bound panels, or those on the active playlist, until leave.
    explicit PanelSelection(Host host);
    ~PanelSelection() { leave(); }
    PanelSelection(const PanelSelection &) = delete;
    PanelSelection &operator=(const PanelSelection &) = delete;

    // Keeps the holder, whose going the host hears, until this goes.
    void leave();
    void follow(SelectionMoment moment);

private:
    void trackPlaylistSelection() override;
    void trackPlaylistSelectionAnew() override;
    void setOwnSelection() override;
    void letGoOfTracking() override;
    SelectionScene scene() const;
    bool acquire();

    const Host m_host;
    ui_selection_holder::ptr m_holder;  // acquired at its first use
    bool m_tracks = false;              // m_holder was told to track
    // A tracking holder was given up and the new one hasn't been told to track yet.
    bool m_letGo = false;
};

JL_COMPONENT_END
