//
//  PanelDecorations.h
//  foo_simplaylist_mac
//
//  Which rows and groups of a panel are prepared for their decorations (fb2k/RowDecorators.h), and what the panel's
//  changes do to those. A draw prepares what it is about to look up.
//
//  Main thread. No SDK. Tested by tests/PanelDecorationsTests.cpp.
//

#pragma once

#include "LayoutModel.h"
#include "PlaylistHost.h"

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Who is asked. RowDecorators has what each does.
class DecorationAsks {
public:
    virtual ~DecorationAsks() = default;
    virtual void prepareTracks(const std::vector<IndexRange> &places, size_t playlist) = 0;
    virtual void prepareGroup(int64_t group, const std::string &header, IndexRange places, size_t playlist) = 0;
    virtual void mappingChanged() = 0;
    virtual void groupsChanged() = 0;
};

class PanelDecorations {
public:
    struct Host {
        DecorationAsks &asks;                             // outlives this
        std::function<std::optional<size_t>()> playlist;  // the host's number for the playlist on screen now
        std::function<std::string(int64_t group)> header;  // as it's shown
    };
    explicit PanelDecorations(Host host) : m_host(std::move(host)) {}

    // The rows of a draw. Only those that weren't in the last one's cost anything.
    void prepareRows(const LayoutModel &layout, IndexRange rows);
    // The same for groups whose headers aren't rows: Grid's captions and open header, and List's headers under the cover.
    // Those asked about before cost a lookup each, so no range is kept.
    void prepareGroups(const LayoutModel &layout, IndexRange groups);

    // The next draw prepares all its rows again: the providers or some tracks' tags changed, or there are other rows.
    void prepareAgain() { m_prepared = {}; }
    // Other groups are about to land, not the same ones under new settings: a badge goes by its group's number.
    void groupsChanged() { m_host.asks.groupsChanged(); }
    // Positions may name other tracks: an open, and with other rows an edit.
    void rowsMayHaveMoved() { m_host.asks.mappingChanged(); }
    void editFinished() {
        m_host.asks.mappingChanged();
        prepareAgain();
    }

private:
    void prepareGroup(const LayoutModel &layout, int64_t group, size_t playlist);

    const Host m_host;
    IndexRange m_prepared;
};

JL_COMPONENT_END
