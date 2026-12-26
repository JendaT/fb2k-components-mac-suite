//
//  ColumnTexts.h
//
//  The texts of a panel's rows: one for each column, formatted with scripts compiled once for a set of columns, and the
//  queue's positions for a column that shows those. Main thread. May throw from the SDK: the caller guards.
//

#pragma once

#include "simplaylist/Columns.h"
#include "simplaylist/PlaylistEditHost.h"

#include <SDK/foobar2000.h>

#include <functional>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class ColumnTexts {
public:
    using Texts = std::vector<std::string>;
    // shown: the playlist the panel shows, which the queue's positions are for. roleOf: a playlist's role, none without
    // Browsing.
    ColumnTexts(std::function<std::optional<size_t>()> shown, std::function<PlaylistRole(size_t playlist)> roleOf)
        : m_shown(std::move(shown)), m_roleOf(std::move(roleOf)) {}

    void setColumns(const columns::Columns &shown);  // List's, compiled at once
    void setRowsColumns(columns::Columns shown);     // Rows', compiled at their first text
    void queueChanged() { m_queue.reset(); }

    // One text for each column. Nothing for a row that isn't there. queueStyle 0 puts a queue position in brackets.
    std::optional<Texts> list(size_t playlist, int64_t row, int64_t queueStyle);
    // For Rows: the title, the artist, then one for each of its columns as Rows draws it.
    std::optional<Texts> rows(size_t playlist, int64_t row, int64_t queueStyle);

    // The queue's positions in the shown playlist as they are now, by row: the first of a row queued twice, from 1.
    std::unordered_map<size_t, size_t> queuePositions() const;

private:
    using Script = titleformat_object::ptr;  // null: the queue position
    static Script scriptFor(const columns::Column &column);
    std::string textOf(const Script &script, size_t playlist, size_t row, int64_t queueStyle);

    const std::function<std::optional<size_t>()> m_shown;
    const std::function<PlaylistRole(size_t)> m_roleOf;
    std::vector<Script> m_listScripts, m_rowsScripts;
    columns::Columns m_rowsColumns = columns::defaultRowsColumns();
    std::optional<std::unordered_map<size_t, size_t>> m_queue;
};

JL_COMPONENT_END
