//
//  PanelDecorations.cpp
//  foo_simplaylist_mac
//

#include "PanelDecorations.h"

#include "IndexRuns.h"
#include "OpenPathMarks.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

void PanelDecorations::prepareRows(const LayoutModel &layout, IndexRange rows) {
    if (rows == m_prepared) return;
    const std::optional<size_t> playlist = m_host.playlist();
    if (!playlist) return;

    std::vector<IndexRange> places;
    for (size_t row = rows.begin; row < rows.end; row++) {
        if (row >= m_prepared.begin && row < m_prepared.end) continue;
        const auto at = static_cast<int64_t>(row);
        if (layout.isRowGroupHeader(at)) {
            prepareGroup(layout, layout.groupIndexForRow(at), *playlist);
        } else if (const int64_t place = layout.playlistIndexForRow(at); place >= 0) {
            appendToRuns(places, static_cast<size_t>(place));
        }
    }
    m_prepared = rows;
    if (!places.empty()) m_host.asks.prepareTracks(places, *playlist);
}

void PanelDecorations::prepareGroups(const LayoutModel &layout, IndexRange groups) {
    const std::optional<size_t> playlist = m_host.playlist();
    if (!playlist) return;
    const size_t end = std::min(groups.end, layout.groupStarts().size());
    for (size_t group = groups.begin; group < end; group++) prepareGroup(layout, static_cast<int64_t>(group), *playlist);
}

// An estimated group has no members to ask a provider about, and no badge to show.
void PanelDecorations::prepareGroup(const LayoutModel &layout, int64_t group, size_t playlist) {
    if (!layout.isGroupDetected(group)) return;
    if (const auto places = layout.playlistIndexRangeForGroup(group)) {
        SPL_NOTE_GROUP_PREPARE(group);
        m_host.asks.prepareGroup(group, m_host.header(group), *places, playlist);
    }
}

JL_COMPONENT_END
