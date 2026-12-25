//
//  PlaylistFind.cpp
//  foo_simplaylist_mac
//
//  See PlaylistFind.h.
//

#include "PlaylistFind.h"

#include "simplaylist/LocalQuery.h"
#include "CoreNames.h"
#include "SearchFold.h"

#include <algorithm>
#include <utility>

namespace simplaylist::find {

namespace {

// "1,204": digits grouped by threes with commas.
std::string groupDigits(size_t value) {
    const std::string digits = std::to_string(value);
    std::string out;
    for (size_t i = 0; i < digits.size(); i++) {
        if (i > 0 && (digits.size() - i) % 3 == 0) out += ',';
        out += digits[i];
    }
    return out;
}

}  // namespace

std::vector<std::string> words(std::string_view typed) {
    std::vector<std::string> out;
    for (const std::string &token : LocalQuery::detail::tokens(LocalQuery::normalize(typed))) {
        for (std::string &piece : LocalQuery::detail::pieces(token)) out.push_back(std::move(piece));
    }
    return out;
}

std::vector<std::string> foldedWords(std::string_view typed) {
    std::vector<std::string> out;
    for (const std::string &word : words(typed)) {
        std::string folded = searchFold(word);
        if (!folded.empty()) out.push_back(std::move(folded));
    }
    return out;
}

void FindModel::setMatches(std::vector<uint32_t> matches) {
    m_matches = std::move(matches);
    if (m_matches.empty()) {
        m_at = 0;
        return;  // the anchor stays: matches that come back start from it
    }
    m_at = 0;
    if (m_anchor >= 0) {
        const auto at = std::lower_bound(m_matches.begin(), m_matches.end(), (uint32_t)m_anchor);
        if (at != m_matches.end()) m_at = (size_t)(at - m_matches.begin());
    }
    m_anchor = (int64_t)m_matches[m_at];
}

void FindModel::clear() {
    m_matches.clear();
    m_at = 0;
    m_anchor = -1;
}

bool FindModel::next() {
    if (m_matches.empty()) return false;
    m_at = (m_at + 1) % m_matches.size();
    m_anchor = (int64_t)m_matches[m_at];
    return true;
}

bool FindModel::previous() {
    if (m_matches.empty()) return false;
    m_at = (m_at + m_matches.size() - 1) % m_matches.size();
    m_anchor = (int64_t)m_matches[m_at];
    return true;
}

std::string statusText(bool hasWords, bool ready, bool failed, size_t position, size_t count) {
    if (!hasWords) return "";
    if (failed) return "Couldn't search";
    if (!ready) return "Searching\xE2\x80\xA6";
    if (count == 0) return "No matches";
    return groupDigits(position) + " of " + groupDigits(count);
}

void PlaylistFind::setText(std::string_view typed) {
    m_words = find::foldedWords(typed);
    search();
}

void PlaylistFind::setIndex(std::shared_ptr<const TextIndex> index) {
    m_failed = index == nullptr;
    m_index = std::move(index);
    m_lastWords.clear();
    m_lastRows.clear();
    search();
}

void PlaylistFind::reset() {
    m_index.reset();
    m_failed = false;
    m_words.clear();
    m_lastWords.clear();
    m_lastRows.clear();
    m_model.clear();
}

std::string PlaylistFind::statusText() const {
    return find::statusText(hasWords(), ready(), m_failed, m_model.position(), m_model.count());
}

void PlaylistFind::search() {
    if (m_words.empty()) {
        m_model.clear();
        m_lastWords.clear();
        m_lastRows.clear();
        return;
    }
    if (!m_index) {
        if (m_failed) m_model.setMatches({});
        return;  // the matches as they were until the index comes
    }
    const bool narrow = LocalQuery::narrows(m_lastWords, m_words);
    std::vector<TextIndex::Row> rows;
    m_index->search(m_words, narrow ? &m_lastRows : nullptr, rows);
    m_lastWords = m_words;
    m_lastRows = rows;
    m_model.setMatches(std::vector<uint32_t>(rows.begin(), rows.end()));
}

}  // namespace simplaylist::find
