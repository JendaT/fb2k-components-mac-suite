//
//  PlaylistFind.h
//  foo_simplaylist_mac
//
//  Cmd+F in a panel (H4, unified-search design S37): find in the panel's playlist and jump to the matches, with nothing
//  hidden, so the view's selection, its rows and its indices stay as they are.
//
//  - The words: the own engine's (S30, S31). LocalQuery's tokens (a double-quoted run stays inside its token, spaces
//    kept), each split at its double quotes, folded by searchFold. No query syntax and no prefixes: every token is a
//    word. A track matches when its own-index text (TextIndex.h's eight fields, joined and folded) holds every word.
//  - FindModel: the matches, ascending playlist indices, and the current one. New matches put the current at the first
//    match at or after the old current's index, wrapping to the first, so typing more keeps it where it can and a first
//    search starts at the playlist's first match. Next and previous wrap.
//  - PlaylistFind: an index over the panel's playlist (row i is its track i) and the words. A text whose words hold the
//    last search's (LocalQuery::narrows) searches the last hits alone. A new index (the playlist edited, another one
//    shown) searches the words again, the current kept by FindModel's rule.
//
//  No SDK and no Foundation (folding goes through SearchFold.h, CoreFoundation in its .mm). Not thread-safe: main only.
//  Tested by Tests/PlaylistFindTests.mm; compiled as plain C++ by Scripts/check_sdk_free.sh.
//

#pragma once

#include "simplaylist/TextIndex.h"
#include "CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace simplaylist::find {

// The typed text's words before folding: LocalQuery's tokens of the normalized text, each split at its double quotes,
// empty pieces dropped.
std::vector<std::string> words(std::string_view typed);

// The same, folded as the own index folds (searchFold); a word that folds to nothing is dropped.
std::vector<std::string> foldedWords(std::string_view typed);

class FindModel {
public:
    // matches: ascending playlist indices, no repeats. The current: the first at or after the old current's index, else
    // the first; none when there are no matches.
    void setMatches(std::vector<uint32_t> matches);
    // No matches and no current: the next matches start at the first.
    void clear();
    // The next or the previous match, wrapping. False, with nothing changed, when there are none.
    bool next();
    bool previous();

    long current() const { return m_matches.empty() ? -1 : (long)m_matches[m_at]; }
    size_t position() const { return m_matches.empty() ? 0 : m_at + 1; }  // 1-based, 0 for none
    size_t count() const { return m_matches.size(); }
    const std::vector<uint32_t> &matches() const { return m_matches; }

private:
    std::vector<uint32_t> m_matches;
    size_t m_at = 0;
    long m_anchor = -1;  // the current's playlist index, which the next matches start from; -1 for the first
};

// What the find bar says: "" with no words, "Searching…" until the index is in, "Couldn't search" when it failed,
// "No matches", or "3 of 1,204".
std::string statusText(bool hasWords, bool ready, bool failed, size_t position, size_t count);

class PlaylistFind {
public:
    // The typed text. Its words are searched now if the index is in, otherwise when it comes. No words: no matches.
    void setText(std::string_view typed);
    // The index over the panel's playlist, row i its track i: the words searched again on it. nullptr: the build failed,
    // no matches.
    void setIndex(std::shared_ptr<const TextIndex> index);
    // The find closed: index, words and matches gone.
    void reset();

    bool ready() const { return m_index != nullptr; }
    bool failed() const { return m_failed; }
    bool hasWords() const { return !m_words.empty(); }
    const std::vector<std::string> &foldedWords() const { return m_words; }
    FindModel &model() { return m_model; }
    const FindModel &model() const { return m_model; }
    std::string statusText() const;

private:
    void search();

    std::shared_ptr<const TextIndex> m_index;
    bool m_failed = false;
    std::vector<std::string> m_words;
    // The last search on this index: its words and rows, which a longer text may search alone.
    std::vector<std::string> m_lastWords;
    std::vector<TextIndex::Row> m_lastRows;
    FindModel m_model;
};

}  // namespace simplaylist::find
