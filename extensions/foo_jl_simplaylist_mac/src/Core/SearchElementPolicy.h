//
//  SearchElementPolicy.h
//  foo_simplaylist_mac
//
//  The jl_search element's pure rules:
//  - The layout name it answers to (unified-search design 2.1, U1-2). An exact, case-sensitive compare with jl_search,
//    the compare JLMatchesLayoutName makes for SimPlaylist's own names, and no aliases: an alias could never be dropped
//    later.
//  - When the results show, covering the Browser (U3-1 D6, D8): resultsShown, and the dismissed text it reads.
//  - Back to the results (S43): where Backspace in the Browser goes (backTarget), which Delete repeats are swallowed after
//    it (DeleteRepeats), and what makes a Show the one the Browser already holds (ShowKey).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/SearchElementPolicyTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>

inline constexpr const char *kSearchElementName = "jl_search";

inline bool searchElementMatches(const char *name) {
    return name != nullptr && std::strcmp(name, kSearchElementName) == 0;
}

// Whether the results show, and with an embedded Browser cover it (U3-1 D6, D8): the field holds text (normalized, as
// the sources get it), not the text whose results were dismissed, the focus is in the field or the results, and there is
// something to show (SearchSession's hasSomethingToShow: a row, a placeholder, or Show all with its count). Return
// dismisses its text at every outcome (shown, no matches, failed; Browsing's prompt isn't one), so the Browser shows
// what the Show put there; the next edit that changes the text brings the results back.
inline bool resultsShown(bool focusInFieldOrResults, std::string_view normalizedText, std::string_view dismissedText,
                         bool hasSomethingToShow) {
    return !normalizedText.empty() && normalizedText != dismissedText && focusInFieldOrResults && hasSomethingToShow;
}

// The dismissed text after an edit: kept while the text is still it (a trailing space), cleared once it differs, so
// typing the same text again later shows its results.
inline std::string dismissedAfterEdit(const std::string &dismissed, std::string_view normalizedText) {
    return normalizedText == dismissed ? dismissed : std::string();
}

// Where Back to the results goes (S43): nowhere while the Browser doesn't hold the element's Show; the row the Show came
// from, while no edit of the text came since and the results still hold it at its place with its id, and they show;
// else the field.
enum class BackTarget { None, Field, Row };

inline BackTarget backTarget(bool browserHoldsShow, bool showCameFromRow, bool editedSince, bool rowStillThere) {
    if (!browserHoldsShow) return BackTarget::None;
    return showCameFromRow && !editedSince && rowStillThere ? BackTarget::Row : BackTarget::Field;
}

// The key-downs after a Back: the held Backspace repeats, and the field it moved the focus to would take each repeat as a
// deletion. Those are swallowed until a key event that isn't a Delete key's repeat: a key-up, or a fresh key-down.
class DeleteRepeats {
public:
    void back() { m_swallowing = true; }
    bool swallowing() const { return m_swallowing; }
    // A key event before anything takes it: true when it is swallowed.
    bool swallows(bool isKeyDown, bool isDeleteKey, bool isRepeat) {
        m_swallowing = m_swallowing && isKeyDown && isDeleteKey && isRepeat;
        return m_swallowing;
    }

private:
    bool m_swallowing = false;
};

// What makes a Show's hits (S43): the Show asked for, not the verb that asked. While the Browser holds a Show with the
// same key, asking for it again writes nothing. Source, scope and generation are the session's: another session's key
// means nothing here.
struct ShowKey {
    enum class What {
        Results,    // Return in the field, Show all: the marked source's full result
        Rows,       // a track row's Show: its section's held rows
        Container,  // an album's, artist's, playlist's or mix's tracks
    };
    What what = What::Results;
    size_t source = 0;        // the session's
    int scope = 0;            // LocalScope, with Local split
    int engine = 0;           // search_engine
    uint64_t generation = 0;  // the source's search: the current text's, or for a row the one it came from; 0 for none
    uint32_t kind = 0;        // Rows, Container: the row's kind
    size_t count = 0;         // Rows: how many are held; a later page of the same search adds to them
    std::string id;           // Container: the row's id
    std::string text;         // Results, Rows: normalized
    // Results, Container, of Local's alone: what its resolve reads past the search. The corpus's id, as a rebuild a search
    // started takes over only after that search; and the library selection's sort pattern.
    uint64_t corpus = 0;
    std::string sort;

    bool operator==(const ShowKey &other) const {
        return what == other.what && source == other.source && scope == other.scope && engine == other.engine &&
               generation == other.generation && kind == other.kind && count == other.count && id == other.id &&
               text == other.text && corpus == other.corpus && sort == other.sort;
    }
};

// Whether the Show asked for is the last one made, by its key. A key with no search behind it is nothing's.
inline bool sameShow(const std::optional<ShowKey> &shown, const ShowKey &asked) {
    return asked.generation != 0 && shown && *shown == asked;
}
