//
//  TextIndex.cpp
//  foo_simplaylist_mac
//
//  See TextIndex.h.
//

#include "TextIndex.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

std::string TextIndex::joinFields(const std::vector<std::string_view> &fields) {
    size_t total = fields.empty() ? 0 : fields.size() - 1;
    for (std::string_view field : fields) total += field.size();
    std::string out;
    out.reserve(total);
    for (size_t i = 0; i < fields.size(); i++) {
        if (i > 0) out += '\n';
        for (char c : fields[i]) out += (c == '\n' || c == '\r') ? ' ' : c;
    }
    return out;
}

void TextIndex::clear() {
    m_bytes.clear();
    m_rows.clear();
    m_garbage = 0;
}

void TextIndex::reserve(size_t rows, size_t bytes) {
    m_rows.reserve(rows);
    m_bytes.reserve(bytes);
}

TextIndex::Row TextIndex::add(std::string_view text) {
    if (m_rows.size() >= (size_t)kNoRow || text.size() > UINT32_MAX) return kNoRow;
    m_rows.push_back(Span{(uint64_t)m_bytes.size(), (uint32_t)text.size()});
    m_bytes.append(text);
    return (Row)(m_rows.size() - 1);
}

void TextIndex::replace(Row row, std::string_view text) {
    if (row >= m_rows.size() || text.size() > UINT32_MAX) return;
    Span &span = m_rows[row];
    if (text.size() <= span.length) {
        m_bytes.replace((size_t)span.begin, text.size(), text);
        m_garbage += span.length - text.size();
        span.length = (uint32_t)text.size();
    } else {
        m_garbage += span.length;
        span = Span{(uint64_t)m_bytes.size(), (uint32_t)text.size()};
        m_bytes.append(text);
    }
    if (m_garbage > m_bytes.size() / 2) compact();
}

void TextIndex::compact() {
    std::string bytes;
    bytes.reserve(m_bytes.size() - m_garbage);
    for (Span &span : m_rows) {
        const uint64_t begin = bytes.size();
        bytes.append(m_bytes, (size_t)span.begin, span.length);
        span.begin = begin;
    }
    m_bytes.swap(bytes);
    m_garbage = 0;
}

std::string_view TextIndex::text(Row row) const {
    if (row >= m_rows.size()) return {};
    const Span &span = m_rows[row];
    return std::string_view(m_bytes).substr((size_t)span.begin, span.length);
}

bool TextIndex::search(const std::vector<std::string> &words, const std::vector<Row> *within, std::vector<Row> &out,
                       const std::function<bool()> &aborted) const {
    out.clear();
    std::vector<std::string_view> needles;
    for (const std::string &word : words) {
        if (!word.empty()) needles.push_back(word);
    }
    if (needles.empty()) return true;
    std::stable_sort(needles.begin(), needles.end(),
                     [](std::string_view a, std::string_view b) { return a.size() > b.size(); });

    const std::string_view bytes(m_bytes);
    const auto matches = [&](Row row) {
        const Span &span = m_rows[row];
        const std::string_view text = bytes.substr((size_t)span.begin, span.length);
        for (std::string_view needle : needles) {
            if (text.find(needle) == std::string_view::npos) return false;
        }
        return true;
    };
    const size_t count = within ? within->size() : m_rows.size();
    for (size_t i = 0; i < count; i++) {
        if (aborted && i % kAbortStride == 0 && i > 0 && aborted()) {
            out.clear();
            return false;
        }
        const Row row = within ? (*within)[i] : (Row)i;
        if (row < m_rows.size() && matches(row)) out.push_back(row);
    }
    if (aborted && aborted()) {
        out.clear();
        return false;
    }
    return true;
}

JL_COMPONENT_END
