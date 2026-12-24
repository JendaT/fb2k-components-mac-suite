//
//  SearchSession.h
//  foo_simplaylist_mac
//
//  The source host's rules (unified-search design 3.2-3.5 and 5.5, U1-2, U3-1), on a clock the caller gives:
//  - Schedule. Each source searches live (debounce 0), after its debounce, or on Return only (enter-only). Typing
//    cancels every running search at once; a source in a state other than ready, or one that takes no query syntax
//    while syntax is typed, isn't searched. Return starts the enter-only sources and any still waiting out a debounce.
//    While syntax is typed a source that takes it waits at least its syntaxDebounceMs (S36: Local's 150 ms, the core's,
//    under either engine, since syntax always runs on the core). A bpm: alone (S48) is for Local only as syntax is, but
//    has no such wait: Local compares it itself.
//  - Generations. Each start gets a new number; a page or completion counts only for its source's current one.
//  - Deadlines. 0 means the default, 15 s for a search and 60 s for a resolve; the caps are 60 s and 300 s. Past 15 s a
//    search's line reads "still searching…"; past its deadline (over it, U3-1: the host's clock is whole milliseconds,
//    floored) expire() reports it for cancelling and it ends timed out.
//  - Rows. Each page's rows are copied (RowData), at most kRowsPerKind of a kind; rows past it are never copied.
//  - Fixed slots (U3's sections): Tracks 4 (mixes too), Albums 3, Artists 3, in delivery order. A row, once in a slot,
//    keeps it; later pages only fill empty slots. Playlists have no section in v1.
//  - Stale rows (U3-1 D21). A new text keeps a source's drawn rows, dimmed in their slots, until that source's first
//    page or end for the new text, so typing doesn't flash placeholders. They are inert: no focus, selection, verb or
//    drag, and Down skips them. A source that won't search the new text drops them at once.
//  - The layout: what the results show, line by line (layout()), with no drawn row ever moving for one text.
//  - The Enter target: the marked source, the first visible one until moved (moveMark) or set (markSource). A new text
//    marks the first again (S46), unless the user chose the source and the text is still the one it was chosen for, longer or shorter at its end.
//  - The texts each source's line shows (3.5).
//  And the order the sources are listed in (sourceBefore, S47), and searchOrigin(), the origin a search Show writes (5.5).
//
//  Its enums mirror jl_source_api.h's values, because that header includes the SDK: EntityKind is jl_entity_kind,
//  Status jl_source_status and SourceState jl_source_state. The host (Integration/SourceHost.mm, U1-3) static_asserts them.
//
//  Header-only, no SDK and no Foundation. Tested by Tests/SearchSessionTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "../../../../shared/JLPlayRouterCore.h"
#include "../../../../shared/jl_playlist_kinds.h"
#include "SourceRelations.h"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <strings.h>
#include <utility>
#include <vector>

namespace SearchSession {

enum class EntityKind : uint32_t { Track = 0, Album, Artist, Playlist, Mix, Query };
inline constexpr size_t kKindCount = 6;
enum class Status : uint32_t { Ok = 0, Cancelled, Failed, QueryError, SignedOut, Offline, RateLimited, Timeout };
enum class SourceState : uint32_t { Ready = 0, SignedOut, Offline, NeedsSetup, Loading };
inline constexpr uint32_t kTotalUnknown = UINT32_MAX;

inline constexpr uint32_t kRowsPerKind = 10;  // jl_search_query::limit
inline constexpr int64_t kStillSearchingMs = 15000;

inline uint32_t searchDeadlineMs(uint32_t declared) {
    return declared == 0 ? 15000 : std::min<uint32_t>(declared, 60000);
}
inline uint32_t resolveDeadlineMs(uint32_t declared) {
    return declared == 0 ? 60000 : std::min<uint32_t>(declared, 300000);
}

enum class Section { Tracks = 0, Albums, Artists, None };
inline constexpr size_t kSectionCount = 3;

inline Section sectionFor(EntityKind kind) {
    switch (kind) {
        case EntityKind::Track:
        case EntityKind::Mix: return Section::Tracks;
        case EntityKind::Album: return Section::Albums;
        case EntityKind::Artist: return Section::Artists;
        case EntityKind::Playlist:
        case EntityKind::Query: return Section::None;
    }
    return Section::None;
}

inline size_t slotCount(Section section) {
    switch (section) {
        case Section::Tracks: return 4;
        case Section::Albums:
        case Section::Artists: return 3;
        case Section::None: return 0;
    }
    return 0;
}

inline constexpr uint32_t kindBit(EntityKind kind) { return 1u << (uint32_t)kind; }
// Every kind a search delivers: all but Query, Show All's container.
inline constexpr uint32_t kSearchKinds = kindBit(EntityKind::Track) | kindBit(EntityKind::Album) |
                                         kindBit(EntityKind::Artist) | kindBit(EntityKind::Playlist) |
                                         kindBit(EntityKind::Mix);

// The kinds a section holds.
inline uint32_t sectionKinds(Section section) {
    switch (section) {
        case Section::Tracks: return kindBit(EntityKind::Track) | kindBit(EntityKind::Mix);
        case Section::Albums: return kindBit(EntityKind::Album);
        case Section::Artists: return kindBit(EntityKind::Artist);
        case Section::None: return 0;
    }
    return 0;
}

inline const char *sectionTitle(Section section) {
    switch (section) {
        case Section::Tracks: return "Tracks";
        case Section::Albums: return "Albums";
        case Section::Artists: return "Artists";
        case Section::None: return "";
    }
    return "";
}

// instant: the search mode fills the Browser while typing (S43).
inline const char *emptyFieldText(bool instant = false) {
    return instant ? "Type to search your library and playlists. The Browser fills as you type."
                   : "Type to search your library and playlists. Return shows the results in the Browser.";
}

// "1,204": digits grouped by threes with commas.
inline std::string groupDigits(uint64_t value) {
    std::string digits = std::to_string(value);
    std::string out;
    for (size_t i = 0; i < digits.size(); i++) {
        if (i > 0 && (digits.size() - i) % 3 == 0) out += ',';
        out += digits[i];
    }
    return out;
}

inline const char *kindNoun(EntityKind kind, bool plural) {
    switch (kind) {
        case EntityKind::Track: return plural ? "tracks" : "track";
        case EntityKind::Album: return plural ? "albums" : "album";
        case EntityKind::Artist: return plural ? "artists" : "artist";
        case EntityKind::Playlist: return plural ? "playlists" : "playlist";
        case EntityKind::Mix: return plural ? "mixes" : "mix";
        case EntityKind::Query: return plural ? "results" : "result";
    }
    return plural ? "results" : "result";
}

struct Source {
    std::string name;            // the line's name: "Local" (the host's "Library" when that is the corpus), "TIDAL"
    uint32_t debounceMs = 0;     // debounce_ms()
    bool enterOnly = false;      // jl_cap_enter_only
    bool takesSyntax = false;    // jl_cap_query_syntax
    uint32_t searchDeadlineMs = 0;  // search_deadline_ms() as declared
    uint32_t syntaxDebounceMs = 0;  // the least debounce while syntax is typed (S36); 0 none
    uint32_t kinds = kSearchKinds;  // get_kinds() as kindBit()s: its sections are its kinds'
    // An unknown total means more than the rows (D24, the host's for Local, whose albums and artists come from its
    // first hits): the count prints its rows with "+" at any count, not only at kRowsPerKind (S31).
    bool unknownIsPartial = false;
    bool hasSettings = true;  // jl_cap_settings: without it nothing answers a line's button, so it has none (S47)
};

// A delivered row as the session keeps it: a copy of the jl_entity_view fields the results draw and act on (a view is
// borrowed for its call). No handle (the host keeps those beside the rows) and no artwork (design section 10).
struct RowData {
    EntityKind kind = EntityKind::Track;
    uint32_t flags = 0;     // jl_entity_explicit, jl_entity_unavailable
    std::string id;         // the provider's
    std::string location;   // a track's or playable mix's path; "" for a container
    uint32_t subsong = 0;
    std::string title;
    std::string subtitle;   // the artist
    std::string detail;     // album, year or "12 tracks"
    double duration = 0;    // seconds; 0 unknown
    std::string badge;      // "MAX", "HI-RES", "320"; "" none
    std::string badgeNote;  // the badge's tooltip; "" none
};

struct Start {
    size_t source;
    uint64_t generation;
};

struct SlotRef {
    EntityKind kind;
    uint32_t index;  // the index-th row of that kind the source delivered
    bool operator==(const SlotRef &other) const { return kind == other.kind && index == other.index; }
};

// The results' lines (layout()): a source's header (only when more than one source is visible), a section's title, a
// row, and Show all after the source's sections.
enum class ItemType { SourceHeader, SectionTitle, Row, ShowAll };

// A row's state, and Show all's:
// - Filled: the current text's row (Show all: with its count).
// - Stale: the previous text's row, dimmed and inert until the source's first page or end for the new text (D21).
// - Placeholder: an empty slot while the source waits or searches (Show all: the count not known yet).
// - Blank: an empty slot kept, drawn as nothing, so no row drawn below it moves.
enum class RowState { Filled, Stale, Placeholder, Blank };

struct LayoutItem {
    ItemType type = ItemType::Row;
    size_t source = 0;
    Section section = Section::None;    // a title's or row's
    uint32_t slot = 0;                  // a row's place in its section
    RowState state = RowState::Filled;  // a row's or Show all's
    SlotRef ref{EntityKind::Track, 0};  // a filled row's
    uint64_t generation = 0;            // a filled row's or Show all's search: another search's is another row
    uint32_t index = 0;                 // its line in the results: y = index × the row height
    std::string text;                   // a header's source name, a title's "Tracks", Show all's "Show all (1,204)"
};

// Whether the element may focus, select, act on or drag an item: a filled row, or Show all with its count. Stale rows,
// placeholders, blanks, headers and titles are inert; Down skips them.
inline bool usable(const LayoutItem &item) {
    return (item.type == ItemType::Row || item.type == ItemType::ShowAll) && item.state == RowState::Filled;
}

// The first usable item; nothing when none is.
inline std::optional<size_t> firstUsable(const std::vector<LayoutItem> &items) {
    for (size_t i = 0; i < items.size(); i++) {
        if (usable(items[i])) return i;
    }
    return std::nullopt;
}

// The next usable item after from (dir +1) or before it (dir -1); nothing past the ends.
inline std::optional<size_t> nextUsable(const std::vector<LayoutItem> &items, size_t from, int dir) {
    if (dir > 0) {
        for (size_t i = from + 1; i < items.size(); i++) {
            if (usable(items[i])) return i;
        }
    } else if (dir < 0) {
        for (size_t i = std::min(from, items.size()); i-- > 0;) {
            if (usable(items[i])) return i;
        }
    }
    return std::nullopt;
}

// What a source says of its tracks for the current text (trackTotal()).
struct TrackTotal {
    bool pending = false;           // not said yet: its search waits or runs, or it starts once the source is ready
    std::optional<uint64_t> exact;  // none while pending, or when the search ended without an exact total
};

// The mark as it stands (mark(), putBackMark()): S49's walk through the sources puts it back.
struct Mark {
    size_t source = 0;
    bool chosen = false;
    std::string text;  // the text it was chosen for
};

struct Line {
    bool visible = false;
    std::string text;    // the marked source's ends in " ↵", or in " · ↵ to show"
    std::string action;  // a button after the text: "Sign In…", "Set Up…"; empty for none, and without hasSettings
    bool marked = false;
};

// Why a source can't be asked now: the provider's own words, or its state's; empty for a ready one.
inline std::string notReadyText(const std::string &name, SourceState state, const std::string &reason) {
    if (state != SourceState::Ready && !reason.empty()) return reason;
    switch (state) {
        case SourceState::Ready: break;
        case SourceState::SignedOut: return name + " is signed out";
        case SourceState::Offline: return name + " is offline";
        case SourceState::NeedsSetup: return name + " needs setting up";
        case SourceState::Loading: return name + " is loading…";
    }
    return {};
}

class Session {
public:
    explicit Session(std::vector<Source> sources) : m_sources(std::move(sources)), m_slots(m_sources.size()) {
        m_runs.resize(m_sources.size());
    }

    size_t sourceCount() const { return m_sources.size(); }
    const std::string &text() const { return m_text; }

    // The host read a source's get_state(): a source not ready isn't searched, and its line says why. The reason, when
    // there is one, is the line's text (Local's "Library is loading…", "No Media Library folders"). A source that turns
    // ready searches the text already typed, as if it had just been typed.
    void setState(int64_t now, size_t source, SourceState state, std::string reason = {}) {
        if (source >= m_runs.size()) return;
        Run &run = m_runs[source];
        const bool turnedReady = run.state != SourceState::Ready && state == SourceState::Ready;
        run.state = state;
        run.reason = std::move(reason);
        if (turnedReady && !run.hidden && run.phase != Phase::Searching) schedule(source, now);
    }

    // The source's debounce_ms() as read at this keystroke (the host reads it before each typed(); Local's follows its
    // engine setting). It applies from the next typed() on.
    void setDebounce(size_t source, uint32_t debounceMs) {
        if (source < m_sources.size()) m_sources[source].debounceMs = debounceMs;
    }

    // A provider threw: its line is hidden for the session and it is never searched again.
    void hide(size_t source) {
        if (source >= m_runs.size()) return;
        m_runs[source].hidden = true;
        m_runs[source].phase = Phase::Idle;
        m_runs[source].generation = 0;
        m_runs[source].stale = {};
    }

    // The field's text changed (normalized). syntax: LocalQuery::localOnly, no source without takesSyntax searches it;
    // onCore: LocalQuery::needsCore, the least debounce holds. Returns the sources whose running search the host cancels
    // now. The same text again changes nothing.
    std::vector<size_t> typed(int64_t now, std::string text, bool syntax, bool onCore) {
        std::vector<size_t> cancel;
        if (text == m_text && syntax == m_syntax && onCore == m_onCore) return cancel;
        if (text != m_text && !(m_markChosen && refines(m_markText, text))) {
            m_mark = 0;
            m_markChosen = false;
        }
        m_text = std::move(text);
        m_syntax = syntax;
        m_onCore = onCore;
        for (size_t i = 0; i < m_runs.size(); i++) {
            Run &run = m_runs[i];
            if (run.hidden) continue;
            if (run.phase == Phase::Searching) cancel.push_back(i);
            schedule(i, now);
        }
        return cancel;
    }

    std::vector<size_t> typed(int64_t now, std::string text, bool syntax) {
        return typed(now, std::move(text), syntax, syntax);
    }

    // Return in the field: enter-only sources waiting for it, and sources still in their debounce, become due now.
    // Returns the Enter target, or nothing with no text.
    std::optional<size_t> returnPressed(int64_t now) {
        if (m_text.empty()) return std::nullopt;
        for (size_t i = 0; i < m_runs.size(); i++) {
            Run &run = m_runs[i];
            if (run.hidden) continue;
            if (run.awaitingReturn) {
                run.awaitingReturn = false;
                run.phase = Phase::Waiting;
                run.dueAt = now;
            } else if (run.phase == Phase::Waiting) {
                run.dueAt = std::min(run.dueAt, now);
            }
        }
        return marked();
    }

    // The sources to start now, each with a new generation, in source order.
    std::vector<Start> due(int64_t now) {
        std::vector<Start> starts;
        for (size_t i = 0; i < m_runs.size(); i++) {
            Run &run = m_runs[i];
            if (run.hidden || run.phase != Phase::Waiting || run.dueAt > now) continue;
            if (run.state != SourceState::Ready) {
                run.phase = Phase::Idle;
                run.stale = {};  // no page or end will come for this text
                continue;
            }
            run.phase = Phase::Searching;
            run.startedAt = now;
            run.generation = run.searchGeneration = ++m_lastGeneration;
            starts.push_back(Start{i, run.generation});
        }
        return starts;
    }

    // Searches past their deadline: the host cancels each; it ends timed out, and its late deliveries are dropped.
    // Past means over it: the host's clock is whole milliseconds, floored, so a start stamped up to 1 ms before it
    // happened would make "at the deadline" up to 1 ms early in real time (U3-1 P2's host trial: 14999.77 ms).
    std::vector<size_t> expire(int64_t now) {
        std::vector<size_t> expired;
        for (size_t i = 0; i < m_runs.size(); i++) {
            Run &run = m_runs[i];
            if (run.phase != Phase::Searching) continue;
            if (now - run.startedAt <= (int64_t)searchDeadlineMs(m_sources[i].searchDeadlineMs)) continue;
            run.phase = Phase::Done;
            run.status = Status::Timeout;
            run.generation = 0;
            ended(i);
            expired.push_back(i);
        }
        return expired;
    }

    // When due(), expire() or a line's text next changes on its own, for the host's timer; nothing when none will. Never
    // before now: the "still searching…" moment only while it is ahead (once passed, the line reads so and nothing more
    // comes of it), and a due or deadline time already passed is now, for the due() or expire() the host's next pass makes
    // (U3-1 P3 review: a past time armed a 0 ms timer that re-armed itself until the deadline).
    std::optional<int64_t> nextWake(int64_t now) const {
        std::optional<int64_t> wake;
        const auto consider = [&wake, now](int64_t at) {
            at = std::max(at, now);
            if (!wake || at < *wake) wake = at;
        };
        for (size_t i = 0; i < m_runs.size(); i++) {
            const Run &run = m_runs[i];
            if (run.hidden) continue;
            if (run.phase == Phase::Waiting) consider(run.dueAt);
            if (run.phase == Phase::Searching) {
                const int64_t deadline = run.startedAt + (int64_t)searchDeadlineMs(m_sources[i].searchDeadlineMs);
                const int64_t still = run.startedAt + kStillSearchingMs;
                if (still < deadline && still > now) consider(still);
                consider(deadline + 1);  // expire()'s first millisecond past it
            }
        }
        return wake;
    }

    // Whether a delivery for this generation counts: the source's current one, while it searches.
    bool current(size_t source, uint64_t generation) const {
        return source < m_runs.size() && generation != 0 && m_runs[source].generation == generation &&
               m_runs[source].phase == Phase::Searching;
    }

    // How many rows of a kind a page of this generation would take now: 0 unless it is current, and kRowsPerKind in
    // all. The host copies no more views than this, so a provider's flood costs no copies (U1-4).
    uint32_t room(size_t source, uint64_t generation, EntityKind kind) const {
        if (!current(source, generation) || (size_t)kind >= kKindCount) return 0;
        const size_t held = m_runs[source].held[(size_t)kind].size();
        return held < kRowsPerKind ? kRowsPerKind - (uint32_t)held : 0;
    }

    // on_page, with the page's rows (count of them at rows; rows may be null with count 0): true when it was the
    // current generation's and changed what the source has (U1-4's flood: a provider that sends past the limit costs
    // the element no redraw). The rows taken are copied, up to kRowsPerKind of the kind, the limit the host asked for;
    // rows past it are dropped. In delivery order they fill the section's empty slots. The first page for a text ends
    // the source's stale rows.
    bool page(size_t source, uint64_t generation, EntityKind kind, const RowData *rows, size_t count, uint32_t total) {
        if (!current(source, generation) || (size_t)kind >= kKindCount) return false;
        Run &run = m_runs[source];
        const size_t k = (size_t)kind;
        std::vector<RowData> &held = run.held[k];
        const uint32_t first = (uint32_t)held.size();
        const uint32_t taken =
            rows && first < kRowsPerKind ? (uint32_t)std::min<size_t>(count, kRowsPerKind - first) : 0;
        const bool changed = taken > 0 || run.totals[k] != total || run.hasStale();
        run.stale = {};
        run.rowsGeneration = generation;
        for (uint32_t i = 0; i < taken; i++) {
            held.push_back(rows[i]);
            held.back().kind = kind;
        }
        run.totals[k] = total;
        const Section section = sectionFor(kind);
        if (section != Section::None) {
            std::vector<SlotRef> &slots = m_slots[source][(size_t)section];
            for (uint32_t i = 0; i < taken && slots.size() < slotCount(section); i++) {
                slots.push_back(SlotRef{kind, first + i});
            }
        }
        return changed;
    }

    // on_done: true when taken.
    bool done(size_t source, uint64_t generation, Status status, std::string message = {}) {
        if (!current(source, generation)) return false;
        Run &run = m_runs[source];
        run.phase = Phase::Done;
        run.status = status;
        run.message = std::move(message);
        run.generation = 0;
        ended(source);
        return true;
    }

    // A row the source holds for the current text, by its kind and delivery index; null when there is none.
    const RowData *row(size_t source, SlotRef ref) const {
        if (source >= m_runs.size() || (size_t)ref.kind >= kKindCount) return nullptr;
        const std::vector<RowData> &held = m_runs[source].held[(size_t)ref.kind];
        return ref.index < held.size() ? &held[ref.index] : nullptr;
    }
    // Every row of a kind the source holds for the current text, in delivery order (at most kRowsPerKind).
    const std::vector<RowData> &heldRows(size_t source, EntityKind kind) const {
        static const std::vector<RowData> kNone;
        if (source >= m_runs.size() || (size_t)kind >= kKindCount) return kNone;
        return m_runs[source].held[(size_t)kind];
    }
    // The search whose rows the source holds; 0 before the first page for its text. The host keeps the rows' handles
    // while this is theirs.
    uint64_t rowsGeneration(size_t source) const {
        return source < m_runs.size() ? m_runs[source].rowsGeneration : 0;
    }
    // The source's search of the current text, running or ended; 0 before it starts. A new text, a source turned ready and
    // the same text typed again each search anew, under a new generation (S43's Show key).
    uint64_t searchGeneration(size_t source) const {
        return source < m_runs.size() ? m_runs[source].searchGeneration : 0;
    }
    // A filled or stale item's row: the current text's, or the previous text's it stands for. Null for anything else,
    // and for a filled item of an earlier layout whose search has since been replaced.
    const RowData *rowOf(const LayoutItem &item) const {
        if (item.type != ItemType::Row || item.source >= m_runs.size()) return nullptr;
        const Run &run = m_runs[item.source];
        if (item.state == RowState::Filled) {
            return item.generation == run.rowsGeneration ? row(item.source, item.ref) : nullptr;
        }
        if (item.state == RowState::Stale && item.section != Section::None) {
            const std::vector<RowData> &stale = run.stale[(size_t)item.section];
            return item.slot < stale.size() ? &stale[item.slot] : nullptr;
        }
        return nullptr;
    }

    // A section's filled slots, in order.
    const std::vector<SlotRef> &slots(size_t source, Section section) const {
        static const std::vector<SlotRef> kNone;
        if (source >= m_slots.size() || section == Section::None) return kNone;
        return m_slots[source][(size_t)section];
    }
    // Placeholders a section shows: its slots neither filled nor stale while the source waits or searches; none once
    // it is done.
    size_t placeholders(size_t source, Section section) const {
        if (source >= m_runs.size() || section == Section::None) return 0;
        const Run &run = m_runs[source];
        if (run.phase != Phase::Waiting && run.phase != Phase::Searching) return 0;
        const size_t taken = std::max(slots(source, section).size(), run.stale[(size_t)section].size());
        return slotCount(section) - std::min(taken, slotCount(section));
    }

    // Whether the source's search ended with no rows of any kind: Return then shows nothing ("No matches in <name>").
    bool knownEmpty(size_t source) const {
        if (source >= m_runs.size()) return false;
        const Run &run = m_runs[source];
        if (run.phase != Phase::Done || run.status != Status::Ok) return false;
        for (size_t k = 0; k < kKindCount; k++) {
            if (!run.held[k].empty() || (run.totals[k] != 0 && run.totals[k] != kTotalUnknown)) return false;
        }
        return true;
    }
    std::string noMatchesText(size_t source) const {
        return source < m_sources.size() ? "No matches in " + m_sources[source].name : std::string();
    }

    // The Enter target: the marked source while it is visible, else the first visible one.
    std::optional<size_t> marked() const {
        if (m_text.empty()) return std::nullopt;
        if (m_mark < m_runs.size() && visible(m_mark)) return m_mark;
        for (size_t i = 0; i < m_runs.size(); i++) {
            if (visible(i)) return i;
        }
        return std::nullopt;
    }
    // Whether one text is the other with more at its end: the same search typed on or taken back, not a new one (S46).
    static bool refines(const std::string &from, const std::string &to) {
        if (from.empty() || to.empty()) return false;
        const size_t common = std::min(from.size(), to.size());
        return from.compare(0, common, to, 0, common) == 0;
    }
    // The Enter target set directly: chosen, by a click on a source's line or header; not chosen, by the focus on one of
    // its rows, which the next text forgets (S46). A source not visible is ignored.
    void markSource(size_t source, bool chosen = true) {
        if (source >= m_runs.size() || !visible(source)) return;
        m_mark = source;
        m_markChosen = chosen;
        m_markText = m_text;
    }
    Mark mark() const { return Mark{m_mark, m_markChosen, m_markText}; }
    void putBackMark(Mark mark) {
        m_mark = mark.source;
        m_markChosen = mark.chosen;
        m_markText = std::move(mark.text);
    }
    // Up (-1) or down (+1) to the next visible source, chosen; stays at the ends. Whether it moved.
    bool moveMark(int delta) {
        const std::optional<size_t> from = marked();
        if (!from || delta == 0) return false;
        size_t at = *from;
        while (true) {
            if (delta < 0 && at == 0) return false;
            if (delta > 0 && at + 1 >= m_runs.size()) return false;
            at = delta < 0 ? at - 1 : at + 1;
            if (visible(at)) {
                m_mark = at;
                m_markChosen = true;
                m_markText = m_text;
                return true;
            }
        }
    }

    // The source's track total for the current text (S43's ceiling). Exact as soon as a page says it, and 0 for a search
    // that ended well with none. A total of 0 while it runs may be no page yet, so it is pending, as is an unknown one,
    // which a later page may still settle. A search that failed before a page said it has none.
    TrackTotal trackTotal(size_t source) const {
        TrackTotal out;
        if (source >= m_runs.size() || !visible(source)) return out;
        const Run &run = m_runs[source];
        const size_t k = (size_t)EntityKind::Track;
        const bool known = run.totals[k] != kTotalUnknown;
        switch (run.phase) {
            case Phase::Waiting:
                out.pending = true;
                break;
            case Phase::Searching:
                if (known && run.totals[k] > 0) {
                    out.exact = run.totals[k];
                } else {
                    out.pending = true;
                }
                break;
            case Phase::Done:
                if (known && (run.totals[k] > 0 || run.status == Status::Ok)) out.exact = run.totals[k];
                break;
            case Phase::Idle:
                out.pending = run.state != SourceState::Ready;
                break;
        }
        return out;
    }

    // toShow: the marked source's line says Return shows its tracks, when it has any (S43: Instant, over its ceiling).
    Line line(size_t source, int64_t now, bool toShow = false) const {
        Line out;
        if (source >= m_runs.size() || !visible(source)) return out;
        const Run &run = m_runs[source];
        const std::string &name = m_sources[source].name;
        out.visible = true;
        if (run.state != SourceState::Ready) {
            stateText(run.state, run.reason, name, out);
        } else if (m_syntax && !m_sources[source].takesSyntax) {
            out.text = "Query syntax searches Local only";
        } else if (run.awaitingReturn) {
            out.text = "Press Return to search " + name;
        } else if (run.phase == Phase::Waiting || run.phase == Phase::Searching) {
            const std::string counts = countsText(run, m_sources[source].unknownIsPartial);
            if (!counts.empty()) {
                out.text = name + " — " + counts;
            } else if (run.phase == Phase::Searching && now - run.startedAt >= kStillSearchingMs) {
                out.text = name + " — still searching…";
            } else {
                out.text = name + " — searching…";
            }
        } else if (run.phase == Phase::Done) {
            doneText(run, name, m_sources[source].unknownIsPartial, out);
        } else {
            out.text = name;
        }
        if (!m_sources[source].hasSettings) out.action.clear();
        out.marked = marked() == source;
        if (out.marked) out.text += toShow && run.totals[(size_t)EntityKind::Track] != 0 ? " · ↵ to show" : " ↵";
        return out;
    }

    // What the results show, one item a line, index the line (design 3.2, U3-1). For each visible source, in order:
    // - its name, when more than one source is visible (H7's Library and Elsewhere);
    // - the sections of the kinds it declares, Tracks (mixes too), Albums, Artists, each a title and its slots:
    //   - while the source waits or searches, every slot: filled, stale, or a placeholder;
    //   - once it ended, its filled slots only, and a section with none is left out; unless at its end a later source
    //     showed rows of this text, when every slot stays, unfilled ones blank, so none of those rows moves;
    //   - before it searches (Return awaited, not ready, syntax it doesn't take), nothing;
    // - Show all, for a source that declares tracks, or mixes and no tracks (S47): "Show all (N)" with N the total of that
    //   kind, or its rows with "+" at the limit when the total is unknown; while the source waits or searches with no
    //   count yet, a placeholder; once it ended with none, left out, or blank where its slots stay.
    std::vector<LayoutItem> layout() const {
        std::vector<LayoutItem> items;
        size_t shown = 0;
        for (size_t i = 0; i < m_runs.size(); i++) {
            if (visible(i)) shown++;
        }
        const auto add = [&items](LayoutItem item) {
            item.index = (uint32_t)items.size();
            items.push_back(std::move(item));
        };
        for (size_t i = 0; i < m_runs.size(); i++) {
            if (!visible(i)) continue;
            const Run &run = m_runs[i];
            if (shown > 1) {
                LayoutItem header;
                header.type = ItemType::SourceHeader;
                header.source = i;
                header.text = m_sources[i].name;
                add(std::move(header));
            }
            const bool open = run.phase == Phase::Waiting || run.phase == Phase::Searching;
            const bool keep = run.phase == Phase::Done && run.keepSlots;
            for (Section section : {Section::Tracks, Section::Albums, Section::Artists}) {
                if (!declares(i, section)) continue;
                const std::vector<SlotRef> &fresh = m_slots[i][(size_t)section];
                const std::vector<RowData> &stale = run.stale[(size_t)section];
                const size_t count = open || keep ? slotCount(section) : run.phase == Phase::Done ? fresh.size() : 0;
                if (count == 0) continue;
                LayoutItem title;
                title.type = ItemType::SectionTitle;
                title.source = i;
                title.section = section;
                title.text = sectionTitle(section);
                add(std::move(title));
                for (uint32_t slot = 0; slot < count; slot++) {
                    LayoutItem row;
                    row.source = i;
                    row.section = section;
                    row.slot = slot;
                    if (slot < fresh.size()) {
                        row.state = RowState::Filled;
                        row.ref = fresh[slot];
                        row.generation = run.rowsGeneration;
                    } else if (slot < stale.size()) {
                        row.state = RowState::Stale;
                    } else {
                        row.state = open ? RowState::Placeholder : RowState::Blank;
                    }
                    add(std::move(row));
                }
            }
            const std::optional<EntityKind> counted = showAllKind(m_sources[i].kinds);
            if (!counted) continue;
            LayoutItem all;
            all.type = ItemType::ShowAll;
            all.source = i;
            const std::string count = showAllCount(run, *counted, m_sources[i].unknownIsPartial);
            if (!count.empty()) {
                all.state = RowState::Filled;
                all.generation = run.rowsGeneration;
                all.text = "Show all (" + count + ")";
            } else if (open) {
                all.state = RowState::Placeholder;
            } else if (keep) {
                all.state = RowState::Blank;
            } else {
                continue;
            }
            add(std::move(all));
        }
        return items;
    }

    // Whether the results have anything to show: a row (filled, stale or a placeholder) or Show all with its count.
    // With nothing, the results don't cover the Browser (U3-1 D6).
    bool hasSomethingToShow() const {
        for (const LayoutItem &item : layout()) {
            if (item.type == ItemType::Row && item.state != RowState::Blank) return true;
            if (item.type == ItemType::ShowAll && item.state == RowState::Filled) return true;
        }
        return false;
    }

    // Whether an item the element focuses, from an earlier layout, is still there and usable: false once its row turned
    // stale (a new text), its slot holds another search's row, or its source is no longer shown. The element then sends
    // focus to the field, text kept (D21).
    bool stillUsable(const LayoutItem &focused) const {
        if (!usable(focused)) return false;
        for (const LayoutItem &item : layout()) {
            if (item.type != focused.type || item.source != focused.source) continue;
            if (item.type == ItemType::Row && (item.section != focused.section || item.slot != focused.slot)) continue;
            return usable(item) && item.generation == focused.generation;
        }
        return false;
    }

private:
    enum class Phase { Idle, Waiting, Searching, Done };

    struct Run {
        SourceState state = SourceState::Ready;
        std::string reason;
        bool hidden = false;
        Phase phase = Phase::Idle;
        bool awaitingReturn = false;
        int64_t dueAt = 0;
        int64_t startedAt = 0;
        uint64_t generation = 0;        // the running search's; 0 while none runs
        uint64_t searchGeneration = 0;  // the current text's search, kept past its end
        Status status = Status::Ok;
        std::string message;
        std::array<std::vector<RowData>, kKindCount> held;  // the current text's rows by kind, in delivery order
        std::array<uint32_t, kKindCount> totals{};
        uint64_t rowsGeneration = 0;  // the search whose rows and totals these are; 0 before its first page
        std::array<std::vector<RowData>, kSectionCount> stale;  // the previous text's drawn rows, by section, slot order
        bool keepSlots = false;  // at its end a later source showed rows: every slot stays

        bool hasStale() const {
            for (const std::vector<RowData> &rows : stale) {
                if (!rows.empty()) return true;
            }
            return false;
        }

        void resetResults() {
            generation = 0;
            searchGeneration = 0;
            status = Status::Ok;
            message.clear();
            held = {};
            totals = {};
            rowsGeneration = 0;
            keepSlots = false;
        }
    };

    bool visible(size_t source) const { return !m_text.empty() && !m_runs[source].hidden; }

    bool declares(size_t source, Section section) const {
        return (m_sources[source].kinds & sectionKinds(section)) != 0;
    }

    // Whether a visible source after this one shows rows of the current text now: rows a collapse here would move.
    // (Stale rows don't count: they are about to be replaced.)
    bool laterRowsShown(size_t source) const {
        for (size_t j = source + 1; j < m_runs.size(); j++) {
            if (!visible(j)) continue;
            for (Section section : {Section::Tracks, Section::Albums, Section::Artists}) {
                if (declares(j, section) && !m_slots[j][(size_t)section].empty()) return true;
            }
        }
        return false;
    }

    // The source's search for this text ended (done or timed out): its stale rows go, and whether its slots stay is
    // settled now, once, so a later source's rows never move afterwards.
    void ended(size_t source) {
        Run &run = m_runs[source];
        run.stale = {};
        run.keepSlots = laterRowsShown(source);
    }

    // The source's results emptied, and its search set up for the current text: waiting out its debounce, waiting for
    // Return, or not at all (no text, not ready, syntax it doesn't take). Its drawn rows stay as stale rows when it
    // will search the new text; a source that got no page since the last text keeps the stale rows it had.
    void schedule(size_t source, int64_t now) {
        Run &run = m_runs[source];
        std::array<std::vector<SlotRef>, kSectionCount> &slots = m_slots[source];
        bool drawn = false;
        for (const std::vector<SlotRef> &section : slots) drawn = drawn || !section.empty();
        if (drawn) {
            for (size_t s = 0; s < kSectionCount; s++) {
                std::vector<RowData> rows;
                rows.reserve(slots[s].size());
                for (const SlotRef &ref : slots[s]) rows.push_back(std::move(run.held[(size_t)ref.kind][ref.index]));
                run.stale[s] = std::move(rows);
            }
        }
        run.resetResults();
        slots = {};
        run.phase = Phase::Idle;
        run.awaitingReturn = false;
        if (m_text.empty() || run.state != SourceState::Ready || (m_syntax && !m_sources[source].takesSyntax)) {
            run.stale = {};
            return;
        }
        if (m_sources[source].enterOnly) {
            run.awaitingReturn = true;
            run.stale = {};
            return;
        }
        run.phase = Phase::Waiting;
        uint32_t debounce = m_sources[source].debounceMs;
        if (m_onCore) debounce = std::max(debounce, m_sources[source].syntaxDebounceMs);
        run.dueAt = now + (int64_t)debounce;
    }

    // The kind Show all counts, of a source's kinds: tracks, else mixes (S47); none with neither, and no Show all.
    static std::optional<EntityKind> showAllKind(uint32_t kinds) {
        for (EntityKind kind : {EntityKind::Track, EntityKind::Mix}) {
            if ((kinds & kindBit(kind)) != 0) return kind;
        }
        return std::nullopt;
    }

    // Show all's count: the kind's total, or with it unknown its rows, "+" at the limit (S31) or, for a source whose
    // unknown total is partial (D24), at any count; empty for none.
    static std::string showAllCount(const Run &run, EntityKind kind, bool partial) {
        const size_t k = (size_t)kind;
        const uint32_t total = run.totals[k];
        const uint32_t rows = (uint32_t)run.held[k].size();
        if (total != kTotalUnknown) return total > 0 ? groupDigits(total) : std::string();
        if (rows == 0) return std::string();
        return groupDigits(rows) + (partial || rows >= kRowsPerKind ? "+" : "");
    }

    static void stateText(SourceState state, const std::string &reason, const std::string &name, Line &out) {
        switch (state) {
            case SourceState::Ready: break;
            case SourceState::SignedOut:
                out.text = reason.empty() ? "Sign in to search " + name : reason;
                out.action = "Sign In…";
                break;
            case SourceState::NeedsSetup: out.action = "Set Up…"; [[fallthrough]];
            case SourceState::Offline:
            case SourceState::Loading: out.text = notReadyText(name, state, reason); break;
        }
    }

    // "1,204 tracks, 12 albums": each kind with rows, by its total, or by its rows ("10+" at the limit) when the total
    // is unknown; with partial (D24) an unknown total's rows always carry the "+" ("7+ albums"). Empty when no kind has
    // any.
    static std::string countsText(const Run &run, bool partial) {
        std::string out;
        for (size_t k = 0; k < kKindCount; k++) {
            const uint32_t total = run.totals[k];
            const uint32_t rows = (uint32_t)run.held[k].size();
            std::string count;
            uint64_t n = 0;
            if (total != kTotalUnknown && total > 0) {
                n = total;
                count = groupDigits(n);
            } else if (total == kTotalUnknown && rows > 0) {
                n = rows;
                count = groupDigits(n) + (partial || rows >= kRowsPerKind ? "+" : "");
            } else {
                continue;
            }
            if (!out.empty()) out += ", ";
            out += count + " " + kindNoun((EntityKind)k, n != 1 || count.back() == '+');
        }
        return out;
    }

    static void doneText(const Run &run, const std::string &name, bool partial, Line &out) {
        switch (run.status) {
            case Status::Ok: {
                const std::string counts = countsText(run, partial);
                out.text = name + " — " + (counts.empty() ? std::string("no matches") : counts);
                break;
            }
            case Status::Cancelled: out.text = name + " — stopped"; break;
            case Status::Failed:
            case Status::QueryError:
                out.text = name + " — " + (run.message.empty() ? std::string("couldn't search") : run.message);
                break;
            case Status::SignedOut:
                out.text = "Sign in to search " + name;
                out.action = "Sign In…";
                break;
            case Status::Offline: out.text = name + " is offline"; break;
            case Status::RateLimited: out.text = name + " is busy"; break;
            case Status::Timeout: out.text = name + " isn't answering"; break;
        }
    }

    std::vector<Source> m_sources;
    std::vector<Run> m_runs;
    std::vector<std::array<std::vector<SlotRef>, kSectionCount>> m_slots;
    std::string m_text;
    bool m_syntax = false;
    bool m_onCore = false;
    size_t m_mark = 0;
    bool m_markChosen = false;  // by the user, so it stays while the text is refined (S46)
    std::string m_markText;     // the text it was chosen for: what later ones are held against
    uint64_t m_lastGeneration = 0;
};

// The sources with a fixed place (design 3.2, S47), in their order: TIDAL, Mixcloud, SoundCloud. Their providers' GUIDs, in
// the text form the host makes of every provider's (SourceHost.mm's textOfGuid: braces, upper-case hex).
inline constexpr std::array<std::string_view, 3> kKnownSources = {
    "{2C702F34-34C1-4E83-8391-435BC7E8F823}",
    "{79169E64-91CB-4CA8-8AEC-A5D4A4F38650}",
    "{8F6D815D-A9BD-4225-B86E-B36497FB8DB6}",
};

// The jl.playlist.kinds mark of a playlist saved from a list with this entity (S50, R12): TIDAL's radio alone has one. Empty
// for anything else: a kind says whose the list is by a word of the contract's, and a provider's display name isn't one.
inline std::string_view savedRadioKind(std::string_view entity) {
    if (!SourceRelations::isRadioEntity(entity)) return {};
    return SourceRelations::entityParts(entity).guid == kKnownSources[0] ? jl_kinds::kKindRadioTidal : std::string_view();
}

// Whether source a is listed before source b, each by its GUID text and name: Local (localGuid) first, then the known
// ones in their order, then the others by name, letter case aside. A strict weak order; equal names stay as they came
// with a stable sort.
inline bool sourceBefore(const std::string &guidA, const std::string &nameA, const std::string &guidB,
                         const std::string &nameB, const std::string &localGuid) {
    const auto rank = [&localGuid](const std::string &guid) -> size_t {
        if (guid == localGuid) return 0;
        const auto known = std::find(kKnownSources.begin(), kKnownSources.end(), guid);
        return 1 + (size_t)(known - kKnownSources.begin());
    };
    const size_t a = rank(guidA), b = rank(guidB);
    if (a != b) return a < b;
    return strcasecmp(nameA.c_str(), nameB.c_str()) < 0;
}

// The origin a search Show writes (5.5): source the component's file name, kind "search", label the text as typed
// (trimmed and collapsed by the caller; the router cuts it), query the query run, entity the provider's GUID text, or
// "<guid>/<kind>/<id>" for a container Show (U3). The query is left out when the origin would pass
// jl_router::kMaxOriginBytes with it.
inline jl_router::Origin searchOrigin(std::string componentFile, std::string label, std::string query,
                                      std::string providerGuid, std::string_view containerKind = {},
                                      std::string_view containerId = {}) {
    jl_router::Origin origin;
    origin.source = std::move(componentFile);
    origin.kind = "search";
    origin.label = std::move(label);
    origin.query = std::move(query);
    origin.entity = std::move(providerGuid);
    if (!containerKind.empty()) {
        origin.entity += '/';
        origin.entity += containerKind;
        origin.entity += '/';
        origin.entity += containerId;
    }
    if (!origin.query.empty() && !jl_router::encodeOrigin(origin)) {
        jl_router::Origin without = origin;
        without.query.clear();
        if (jl_router::encodeOrigin(without)) origin = std::move(without);
    }
    return origin;
}

}  // namespace SearchSession
