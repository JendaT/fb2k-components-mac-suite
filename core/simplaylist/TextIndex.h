//
//  TextIndex.h
//  foo_simplaylist_mac
//
//  SimPlaylist's own search index, the "own" engine (unified-search design S30): one folded text per track, and a
//  search that keeps the rows whose text holds every word as a substring. Rows are the caller's: row i is the i-th
//  track it added, in its snapshot's order, which the hits keep.
//
//  - A track's text is joinFields() of its folded artist, album artist, album, title, composer, performer, genre and
//    date (multiple values joined the same way), each separated by a newline, which no word can hold. Folding
//    (lowercase, no diacritics) is the Integration side's; this compares bytes.
//  - search() scans every row, or only `within` (the last hits, when LocalQuery::narrows allows), longest word first,
//    and asks `aborted` every kAbortStride rows.
//  - replace() takes a track's new text after a tag edit; the old bytes stay until compaction, which runs when they are
//    over half the store.
//
//  Not thread-safe: the owner keeps it on one queue. No SDK and no Foundation. Tested by tests/TextIndexTests.cpp;
//  compiled as plain C++ by Scripts/check_sdk_free.sh.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class TextIndex {
public:
    using Row = uint32_t;
    static constexpr size_t kAbortStride = 4096;

    // The fields joined by newlines, any newline or carriage return inside a field made a space.
    static std::string joinFields(const std::vector<std::string_view> &fields);

    void clear();
    void reserve(size_t rows, size_t bytes);
    // The next row. Past UINT32_MAX - 1 rows it refuses: returns kNoRow and adds nothing.
    Row add(std::string_view text);
    // A row's new text; ignored for a row not added.
    void replace(Row row, std::string_view text);

    size_t size() const { return m_rows.size(); }
    size_t storedBytes() const { return m_bytes.size(); }
    std::string_view text(Row row) const;

    // The rows, ascending, whose text holds every non-empty word; none when no word is. within: search only these rows
    // (ascending, each below size(); others are skipped). aborted: true stops the search, which then returns false with
    // `out` cleared. `out` is replaced, never appended to.
    bool search(const std::vector<std::string> &words, const std::vector<Row> *within, std::vector<Row> &out,
                const std::function<bool()> &aborted = {}) const;

    static constexpr Row kNoRow = UINT32_MAX;

private:
    struct Span {
        uint64_t begin;
        uint32_t length;
    };
    void compact();

    std::string m_bytes;
    std::vector<Span> m_rows;
    size_t m_garbage = 0;
};

JL_COMPONENT_END
