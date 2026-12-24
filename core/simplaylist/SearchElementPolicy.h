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
//  - The search mode (S43, K2): Preview, or Instant, which fills the Browser as the user types. When Instant applies
//    (instantApplies, with the hit ceiling), and its settle's state (InstantSettle).
//
//  Header-only, no SDK and no Foundation. Tested by tests/SearchElementPolicyTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)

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
        Tag,        // a year's, genre's or BPM's tracks (S48)
    };
    What what = What::Results;
    size_t source = 0;        // the session's
    int scope = 0;            // LocalScope, with Local split
    int engine = 0;           // search_engine
    uint64_t generation = 0;  // the source's search: the current text's, or for a row the one it came from; 0 for none
    uint32_t kind = 0;        // Rows, Container: the row's kind; Tag: the TagValues::Kind
    size_t count = 0;         // Rows: how many are held; a later page of the same search adds to them
    std::string id;           // Container: the row's id; Tag: its key
    std::string text;         // Results, Rows: normalized
    // Results, Container, Tag, of Local's alone: what its resolve reads past the search. The corpus's id, as a rebuild a
    // search started takes over only after that search; and the library selection's sort pattern.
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

// search_mode (S43, K2): Preview shows the results over the Browser and only Return writes; Instant fills the Browser a
// short pause after the last edit. Any value but 1 is Preview.
enum class SearchMode { Preview = 0, Instant = 1 };

inline SearchMode searchModeOf(int64_t value) { return value == 1 ? SearchMode::Instant : SearchMode::Preview; }

// The most tracks a settle writes. On main a Show and the panel's refresh take about 0.26 us a track (S43), so this many
// take about 4 ms; drawing the panel and committing it take about 8 ms more at any count. What is left of a pass's 16 ms
// is for other components' playlist callbacks.
inline constexpr uint64_t kInstantMaxHits = 15000;
inline constexpr int64_t kInstantShowDelayMs = 300;  // from the last edit to the settle
inline constexpr size_t kInstantMinChars = 2;        // of the trimmed text, as composed characters

// What the marked source's track total says to a settle. Over: more than the ceiling, or the search ended with no exact
// total. Pending: the search hasn't said yet.
enum class InstantHits { Pending, Under, Over };

inline InstantHits instantHits(bool pending, std::optional<uint64_t> exactTotal) {
    if (exactTotal) return *exactTotal <= kInstantMaxHits ? InstantHits::Under : InstantHits::Over;
    return pending ? InstantHits::Pending : InstantHits::Over;
}

struct InstantConditions {
    SearchMode mode = SearchMode::Preview;
    bool browsingOn = false;
    bool elementVisible = false;  // the element itself on screen: its text on a hidden page fills nothing
    bool browserVisible = false;  // a Browser panel the user can see, the embedded one included
    bool localMarked = false;     // the Enter target is Local, or with the split Library or Elsewhere
    bool rowsFocused = false;     // the focus is in the result rows
    InstantHits hits = InstantHits::Pending;
};

// Whether the element could fill the Browser for this source, its hits aside.
inline bool instantPossible(const InstantConditions &now) {
    return now.mode == SearchMode::Instant && now.browsingOn && now.elementVisible && now.browserVisible && now.localMarked;
}
// Whether it does: the results never cover, and an edit schedules a settle. Otherwise the element behaves as Preview, as
// it does while the focus is in the result rows: selecting a row marks its source, and results that went because that one
// is under the ceiling would go from under the user's keys and the second press of a double-click.
inline bool instantApplies(const InstantConditions &now) {
    return instantPossible(now) && !now.rowsFocused && now.hits != InstantHits::Over;
}
// Whether only the ceiling keeps it from doing so: Preview for this text, and the marked line says Return shows it.
inline bool instantOverCeiling(const InstantConditions &now) {
    return instantPossible(now) && now.hits == InstantHits::Over;
}
// Whether the results stay off the Browser. While a search hasn't said its count, the last one that did decides (last,
// Pending for none), so typing on over or under the ceiling doesn't cover and uncover at each key. Over the ceiling,
// results that don't cover yet come once the typing paused (kInstantShowDelayMs after the last edit), when a settle would
// have come: a text's first letters often match most of a library, and would bring them up for a key or two.
inline bool instantUncovered(const InstantConditions &now, InstantHits last, bool covered, bool paused) {
    if (!instantPossible(now) || now.rowsFocused) return false;
    const InstantHits hits = now.hits == InstantHits::Pending ? last : now.hits;
    return hits != InstantHits::Over || (!covered && !paused);
}

// The settle: an edit schedules it, its timer makes it due, due it waits for the marked source's count, then it runs (a
// resolve) and lands. One at a time: scheduling replaces it, and cancel() ends it in any phase, after which its timer and
// its outcome find their token old. It keeps the Browser-input sequence it was scheduled at: an input since then cancels a
// pending settle, and drops a running one's write.
class InstantSettle {
public:
    enum class Phase { None, Scheduled, Due, Running };

    Phase phase() const { return m_phase; }
    bool pending() const { return m_phase == Phase::Scheduled || m_phase == Phase::Due; }
    uint64_t input() const { return m_input; }
    // Whether Down waits for it: the focus goes to the Browser when it lands.
    bool toBrowser() const { return m_toBrowser; }

    // The token its timer brings back.
    uint64_t schedule(uint64_t inputNow) {
        m_phase = Phase::Scheduled;
        m_input = inputNow;
        m_toBrowser = false;
        return ++m_token;
    }
    // The timer: whether this settle is now due.
    bool timer(uint64_t token) {
        if (m_phase != Phase::Scheduled || token != m_token) return false;
        m_phase = Phase::Due;
        return true;
    }
    // Down in the field: a scheduled one is due now, and the focus waits for it or for a running one. False with none.
    bool down() {
        if (m_phase == Phase::None) return false;
        if (m_phase == Phase::Scheduled) m_phase = Phase::Due;
        m_toBrowser = true;
        return true;
    }
    // The resolve starts: the token its outcome brings back.
    uint64_t run() {
        m_phase = Phase::Running;
        return m_token;
    }
    // Its outcome: nothing for one cancelled meanwhile, else whether the focus goes to the Browser. It is over then.
    std::optional<bool> landed(uint64_t token) {
        if (m_phase != Phase::Running || token != m_token) return std::nullopt;
        const bool toBrowser = m_toBrowser;
        cancel();
        return toBrowser;
    }
    void cancel() {
        m_phase = Phase::None;
        m_toBrowser = false;
        ++m_token;
    }

private:
    Phase m_phase = Phase::None;
    uint64_t m_token = 0;
    uint64_t m_input = 0;
    bool m_toBrowser = false;
};

JL_COMPONENT_END
