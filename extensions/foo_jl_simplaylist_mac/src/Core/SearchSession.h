//
//  SearchSession.h
//  foo_simplaylist_mac
//
//  The source host's rules (unified-search design 3.2-3.5 and 5.5, U1-2), on a clock the caller gives:
//  - Schedule. Each source searches live (debounce 0), after its debounce, or on Return only (enter-only). Typing
//    cancels every running search at once; a source in a state other than ready, or one that takes no query syntax
//    while syntax is typed, isn't searched. Return starts the enter-only sources and any still waiting out a debounce.
//  - Generations. Each start gets a new number; a page or completion counts only for its source's current one.
//  - Deadlines. 0 means the default, 15 s for a search and 60 s for a resolve; the caps are 60 s and 300 s. Past 15 s a
//    search's line reads "still searching…"; at its deadline expire() reports it for cancelling and it ends timed out.
//  - Fixed slots (U3's sections): Tracks 4 (mixes too), Albums 3, Artists 3, in delivery order. A row, once in a slot,
//    keeps it; later pages only fill empty slots. Playlists have no section in v1.
//  - The Enter target: the marked source, the first visible one until moved (U3's up and down arrows).
//  - The texts each source's line shows (3.5).
//  - The Show cap (S22, D458): a Show takes the first 50,000 handles of the sorted result, and the strip says so.
//  And searchOrigin(), the origin a search Show writes (5.5).
//
//  Its enums mirror jl_source_api.h's values, because that header includes the SDK: EntityKind is jl_entity_kind,
//  Status jl_source_status and SourceState jl_source_state. The host (Integration/SourceHost.mm, U1-3) static_asserts them.
//
//  Header-only, no SDK and no Foundation. Tested by Tests/SearchSessionTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "../../../../shared/JLPlayRouterCore.h"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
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

inline const char *emptyFieldText() { return "Type to search. Return shows the results in the Browser."; }

// The Show cap (S22, D458): until W18b makes a 200k Show fast enough, a Show takes the first kShowCap handles in the
// sort's order (the sort runs on all of them).
inline constexpr size_t kShowCap = 50000;
inline size_t showCount(size_t hits) { return hits < kShowCap ? hits : kShowCap; }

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

// What the strip says after a capped Show: "Showing the first 50,000 of 61,204"; empty when nothing was cut.
inline std::string showCapText(size_t hits) {
    if (hits <= kShowCap) return std::string();
    return "Showing the first " + groupDigits(kShowCap) + " of " + groupDigits(hits);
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

struct Line {
    bool visible = false;
    std::string text;    // the marked source's ends in " ↵"
    std::string action;  // a button after the text: "Sign In…", "Set Up…"; empty for none
    bool marked = false;
};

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
    }

    // The field's text changed (normalized; syntax: LocalQuery::needsCore). Returns the sources whose running search
    // the host cancels now. The same text again changes nothing.
    std::vector<size_t> typed(int64_t now, std::string text, bool syntax) {
        std::vector<size_t> cancel;
        if (text == m_text && syntax == m_syntax) return cancel;
        m_text = std::move(text);
        m_syntax = syntax;
        for (size_t i = 0; i < m_runs.size(); i++) {
            Run &run = m_runs[i];
            if (run.hidden) continue;
            if (run.phase == Phase::Searching) cancel.push_back(i);
            schedule(i, now);
        }
        return cancel;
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
                continue;
            }
            run.phase = Phase::Searching;
            run.startedAt = now;
            run.generation = ++m_lastGeneration;
            starts.push_back(Start{i, run.generation});
        }
        return starts;
    }

    // Searches past their deadline: the host cancels each; it ends timed out, and its late deliveries are dropped.
    std::vector<size_t> expire(int64_t now) {
        std::vector<size_t> expired;
        for (size_t i = 0; i < m_runs.size(); i++) {
            Run &run = m_runs[i];
            if (run.phase != Phase::Searching) continue;
            if (now - run.startedAt < (int64_t)searchDeadlineMs(m_sources[i].searchDeadlineMs)) continue;
            run.phase = Phase::Done;
            run.status = Status::Timeout;
            run.generation = 0;
            expired.push_back(i);
        }
        return expired;
    }

    // When due(), expire() or a line's text next changes on its own, for the host's timer; nothing when none will.
    std::optional<int64_t> nextWake() const {
        std::optional<int64_t> wake;
        const auto consider = [&wake](int64_t at) {
            if (!wake || at < *wake) wake = at;
        };
        for (size_t i = 0; i < m_runs.size(); i++) {
            const Run &run = m_runs[i];
            if (run.hidden) continue;
            if (run.phase == Phase::Waiting) consider(run.dueAt);
            if (run.phase == Phase::Searching) {
                const int64_t deadline = run.startedAt + (int64_t)searchDeadlineMs(m_sources[i].searchDeadlineMs);
                const int64_t still = run.startedAt + kStillSearchingMs;
                if (still < deadline) consider(still);
                consider(deadline);
            }
        }
        return wake;
    }

    // Whether a delivery for this generation counts: the source's current one, while it searches.
    bool current(size_t source, uint64_t generation) const {
        return source < m_runs.size() && generation != 0 && m_runs[source].generation == generation &&
               m_runs[source].phase == Phase::Searching;
    }

    // on_page: true when it was the current generation's and changed what the source has (U1-4's flood: a provider
    // that sends past the limit costs the element no redraw). Rows fill the kind's count up to kRowsPerKind, the limit
    // the host asked for; rows past it are dropped. In delivery order they fill the section's empty slots.
    bool page(size_t source, uint64_t generation, EntityKind kind, uint32_t count, uint32_t total) {
        if (!current(source, generation) || (size_t)kind >= kKindCount) return false;
        Run &run = m_runs[source];
        const size_t k = (size_t)kind;
        const uint32_t first = run.rows[k];
        const uint32_t taken = first < kRowsPerKind ? std::min(count, kRowsPerKind - first) : 0;
        const bool changed = taken > 0 || run.totals[k] != total;
        run.rows[k] = first + taken;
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
        return true;
    }

    // A section's filled slots, in order.
    const std::vector<SlotRef> &slots(size_t source, Section section) const {
        static const std::vector<SlotRef> kNone;
        if (source >= m_slots.size() || section == Section::None) return kNone;
        return m_slots[source][(size_t)section];
    }
    // Placeholders a section shows: its empty slots while the source waits or searches; none once it is done.
    size_t placeholders(size_t source, Section section) const {
        if (source >= m_runs.size() || section == Section::None) return 0;
        const Phase phase = m_runs[source].phase;
        if (phase != Phase::Waiting && phase != Phase::Searching) return 0;
        return slotCount(section) - slots(source, section).size();
    }

    // Whether the source's search ended with no rows of any kind: Return then shows nothing ("No matches in <name>").
    bool knownEmpty(size_t source) const {
        if (source >= m_runs.size()) return false;
        const Run &run = m_runs[source];
        if (run.phase != Phase::Done || run.status != Status::Ok) return false;
        for (size_t k = 0; k < kKindCount; k++) {
            if (run.rows[k] > 0 || (run.totals[k] != 0 && run.totals[k] != kTotalUnknown)) return false;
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
    // Up (-1) or down (+1) to the next visible source; stays at the ends.
    void moveMark(int delta) {
        const std::optional<size_t> from = marked();
        if (!from || delta == 0) return;
        size_t at = *from;
        while (true) {
            if (delta < 0 && at == 0) return;
            if (delta > 0 && at + 1 >= m_runs.size()) return;
            at = delta < 0 ? at - 1 : at + 1;
            if (visible(at)) {
                m_mark = at;
                return;
            }
        }
    }

    Line line(size_t source, int64_t now) const {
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
            const std::string counts = countsText(run);
            if (!counts.empty()) {
                out.text = name + " — " + counts;
            } else if (run.phase == Phase::Searching && now - run.startedAt >= kStillSearchingMs) {
                out.text = name + " — still searching…";
            } else {
                out.text = name + " — searching…";
            }
        } else if (run.phase == Phase::Done) {
            doneText(run, name, out);
        } else {
            out.text = name;
        }
        out.marked = marked() == source;
        if (out.marked) out.text += " ↵";
        return out;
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
        uint64_t generation = 0;
        Status status = Status::Ok;
        std::string message;
        std::array<uint32_t, kKindCount> rows{};
        std::array<uint32_t, kKindCount> totals{};

        void resetResults() {
            generation = 0;
            status = Status::Ok;
            message.clear();
            rows = {};
            totals = {};
        }
    };

    bool visible(size_t source) const { return !m_text.empty() && !m_runs[source].hidden; }

    // The source's results emptied, and its search set up for the current text: waiting out its debounce, waiting for
    // Return, or not at all (no text, not ready, syntax it doesn't take).
    void schedule(size_t source, int64_t now) {
        Run &run = m_runs[source];
        run.resetResults();
        m_slots[source] = {};
        run.phase = Phase::Idle;
        run.awaitingReturn = false;
        if (m_text.empty() || run.state != SourceState::Ready) return;
        if (m_syntax && !m_sources[source].takesSyntax) return;
        if (m_sources[source].enterOnly) {
            run.awaitingReturn = true;
            return;
        }
        run.phase = Phase::Waiting;
        run.dueAt = now + (int64_t)m_sources[source].debounceMs;
    }

    static void stateText(SourceState state, const std::string &reason, const std::string &name, Line &out) {
        switch (state) {
            case SourceState::Ready: break;
            case SourceState::SignedOut:
                out.text = reason.empty() ? "Sign in to search " + name : reason;
                out.action = "Sign In…";
                break;
            case SourceState::Offline: out.text = reason.empty() ? name + " is offline" : reason; break;
            case SourceState::NeedsSetup:
                out.text = reason.empty() ? name + " needs setting up" : reason;
                out.action = "Set Up…";
                break;
            case SourceState::Loading: out.text = reason.empty() ? name + " is loading…" : reason; break;
        }
    }

    // "1,204 tracks, 12 albums": each kind with rows, by its total, or by its rows ("10+" at the limit) when the total
    // is unknown. Empty when no kind has any.
    static std::string countsText(const Run &run) {
        std::string out;
        for (size_t k = 0; k < kKindCount; k++) {
            const uint32_t total = run.totals[k];
            const uint32_t rows = run.rows[k];
            std::string count;
            uint64_t n = 0;
            if (total != kTotalUnknown && total > 0) {
                n = total;
                count = groupDigits(n);
            } else if (total == kTotalUnknown && rows > 0) {
                n = rows;
                count = groupDigits(n) + (rows >= kRowsPerKind ? "+" : "");
            } else {
                continue;
            }
            if (!out.empty()) out += ", ";
            out += count + " " + kindNoun((EntityKind)k, n != 1 || count.back() == '+');
        }
        return out;
    }

    static void doneText(const Run &run, const std::string &name, Line &out) {
        switch (run.status) {
            case Status::Ok: {
                const std::string counts = countsText(run);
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
    size_t m_mark = 0;
    uint64_t m_lastGeneration = 0;
};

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
