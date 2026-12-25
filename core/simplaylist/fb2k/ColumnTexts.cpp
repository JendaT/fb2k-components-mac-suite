//
//  ColumnTexts.cpp
//

#include "ColumnTexts.h"

#include "TitleFormatHelper.h"
#include "common/Text.h"
#include "simplaylist/OpenPathMarks.h"

#include <algorithm>
#include <iterator>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// Rows' text block. The brackets leave a missing artist empty rather than "?".
constexpr const char *kRowsPatterns[] = {"%title%", "[%artist%]"};

bool isRow(size_t playlist, int64_t row) {
    return row >= 0 && (size_t)row < playlist_manager::get()->playlist_get_item_count(playlist);
}

}  // namespace

ColumnTexts::Script ColumnTexts::scriptFor(const columns::Column &column) {
    if (column.kind() == columns::Kind::QueuePosition) return {};
    return TitleFormatHelper::compile(column.pattern().c_str());
}

void ColumnTexts::setColumns(const columns::Columns &shown) {
    m_listScripts.clear();
    m_listScripts.reserve(shown.size());
    for (const columns::ColumnPtr &column : shown) m_listScripts.push_back(scriptFor(*column));
    m_queue.reset();
}

void ColumnTexts::setRowsColumns(columns::Columns shown) {
    m_rowsColumns = std::move(shown);
    m_rowsScripts.clear();
}

std::string ColumnTexts::textOf(const Script &script, size_t playlist, size_t row, int64_t queueStyle) {
    if (script.is_valid()) {
        // Tags of a damaged file. The row shows nothing there, unless a Latin-1 copyright sign is all that's wrong.
        return jl::text::decodeLikeNSString(TitleFormatHelper::formatWithPlaylistContext(playlist, row, script)).value_or(std::string());
    }
    if (!m_queue) m_queue = queuePositions();
    const auto found = m_queue->find(row);
    if (found == m_queue->end()) return {};
    const std::string position = std::to_string(found->second);
    return queueStyle == 0 ? "[" + position + "]" : position;
}

std::optional<ColumnTexts::Texts> ColumnTexts::list(size_t playlist, int64_t row, int64_t queueStyle) {
    if (!isRow(playlist, row)) return std::nullopt;
    Texts texts;
    texts.reserve(m_listScripts.size());
    for (const Script &script : m_listScripts) texts.push_back(textOf(script, playlist, (size_t)row, queueStyle));
    return texts;
}

std::optional<ColumnTexts::Texts> ColumnTexts::rows(size_t playlist, int64_t row, int64_t queueStyle) {
    if (!isRow(playlist, row)) return std::nullopt;
    const size_t first = std::size(kRowsPatterns);
    if (m_rowsScripts.empty()) {
        for (const char *pattern : kRowsPatterns) m_rowsScripts.push_back(TitleFormatHelper::compile(pattern));
        for (const columns::ColumnPtr &column : m_rowsColumns) m_rowsScripts.push_back(scriptFor(*column));
    }
    Texts texts;
    texts.reserve(m_rowsScripts.size());
    for (size_t i = 0; i < m_rowsScripts.size(); i++) {
        std::string text = textOf(m_rowsScripts[i], playlist, (size_t)row, queueStyle);
        // The queue's position is shown as it is.
        if (i >= first && m_rowsScripts[i].is_valid()) {
            if (std::optional<std::string> shown = m_rowsColumns[i - first]->rowsDisplayValue(text)) text = std::move(*shown);
        }
        texts.push_back(std::move(text));
    }
    return texts;
}

std::unordered_map<size_t, size_t> ColumnTexts::queuePositions() const {
    std::unordered_map<size_t, size_t> positions;
    const std::optional<size_t> playlist = m_shown();
    if (!playlist) return positions;
    const auto manager = playlist_manager::get();
    if (manager->queue_get_count() == 0) return positions;
    pfc::list_t<t_playback_queue_item> queue;
    manager->queue_get_contents(queue);

    // In the Browser and Now Playing, Q queues the tracks themselves, so such an entry names every row with its track. The
    // role is asked only where the queue has one.
    std::unordered_map<const metadb_handle *, size_t> byTrack;
    bool anyByTrack = false;
    for (size_t i = 0; i < queue.get_count(); i++) {
        const t_playback_queue_item &item = queue[i];
        if (item.m_playlist == *playlist) {
            positions.emplace(item.m_item, i + 1);
        } else if (item.m_playlist == SIZE_MAX) {
            anyByTrack = true;
            if (item.m_handle.is_valid()) byTrack.emplace(item.m_handle.get_ptr(), i + 1);
        }
    }
    if (!anyByTrack || m_roleOf(*playlist) == PlaylistRole::None || byTrack.empty()) return positions;

    size_t matched = 0;
    manager->playlist_enum_items(*playlist, [&](size_t row, const metadb_handle_ptr &track, bool) {
        const auto found = byTrack.find(track.get_ptr());
        if (found == byTrack.end()) return true;
        const auto [at, added] = positions.emplace(row, found->second);
        if (!added) at->second = std::min(at->second, found->second);
        matched++;
        return true;
    }, pfc::bit_array_true());
    SPL_MARK(queue_map, (int32_t)byTrack.size(), (int32_t)matched, (int32_t)*playlist);
    return positions;
}

JL_COMPONENT_END
