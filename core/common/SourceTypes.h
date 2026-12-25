#pragma once
#include "common/Base.h"

// The value types of shared/jl_source_api.h, which gives them their global names again and adds the services: rows,
// links, states and errors of a search source, for code that has no SDK. And the rules a source's calls have to keep
// (shared/jl_source_contract.h), for the sources' tests.
//
// FROZEN v1: the structs cross from one component to another by value or by pointer, and the installed ones may be
// older or newer. No field is added, removed or moved; the enums only grow at their end. What each means is in
// shared/jl_source_api.h.
//
// All of it is inline: a component that isn't on the core yet has no core library to link.

class metadb_handle;                      // the SDK's; core only carries the pointer

JL_BEGIN
enum jl_entity_kind : std::uint32_t {
    jl_kind_track = 0, jl_kind_album, jl_kind_artist, jl_kind_playlist, jl_kind_mix,
    jl_kind_query,                       // a container whose id is the search text: Show All
};
inline constexpr std::uint32_t jl_kind_bit(jl_entity_kind k) { return 1u << static_cast<std::uint32_t>(k); }
inline const char *jl_kind_name(jl_entity_kind k) {   // the text drag entities and origins use
    switch (k) {
        case jl_kind_track: return "track";       case jl_kind_album: return "album";
        case jl_kind_artist: return "artist";     case jl_kind_playlist: return "playlist";
        case jl_kind_mix: return "mix";           case jl_kind_query: return "query";
    }
    return "";
}

enum : std::uint32_t {                   // jl_source_provider::get_capabilities()
    jl_cap_resolve      = 1u << 0,       // resolve() works. Without it only rows with a handle play, show or queue
    jl_cap_enter_only   = 1u << 1,       // search() only on Return (SoundCloud: one yt-dlp per query)
    jl_cap_query_syntax = 1u << 2,       // takes foobar2000 query syntax as typed (Local)
    jl_cap_settings     = 1u << 3,       // open_settings() does something; set it if a state or status can be
                                         // signed_out or needs_setup, whose button calls it
};
enum jl_source_state : std::uint32_t { jl_state_ready = 0, jl_state_signed_out, jl_state_offline, jl_state_needs_setup,
                                       jl_state_loading };
enum jl_context : std::uint32_t { jl_context_list = 0, jl_context_single };       // router::Context
// jl_source_* rather than jl_status_*: jl_status_api.h already has jl_status_failed, and one file may include both.
enum jl_source_status : std::uint32_t { jl_source_ok = 0, jl_source_cancelled, jl_source_failed, jl_source_query_error,
                                        jl_source_signed_out, jl_source_offline, jl_source_rate_limited,
                                        jl_source_timeout };
enum : std::uint32_t { jl_entity_explicit = 1u << 0, jl_entity_unavailable = 1u << 1 };   // jl_entity_view::flags
enum : std::uint32_t { jl_query_enter = 1u << 0 };                                        // jl_search_query::flags
inline constexpr std::uint32_t jl_total_unknown = UINT32_MAX;

struct jl_entity_view {                  // FROZEN v1; borrowed
    jl_entity_kind kind; std::uint32_t flags;
    const char *id;                      // provider id, stable across sessions
    const char *location;                // tracks and playable mixes: fb2k path, metadata seeded; else ""
    std::uint32_t subsong;
    const char *title, *subtitle, *detail;   // subtitle: artist; detail: album, year or "12 tracks"
    double duration;                     // seconds, 0 unknown
    const char *isrc, *badge, *badge_note, *artwork;  // badge "MAX", "HI-RES", "320"; badge_note: the badge's tooltip,
                                                      // "" = none; artwork: https URL or provider key
    metadb_handle *handle;               // local tracks; null otherwise
};
struct jl_entity_ref { jl_entity_kind kind; const char *id; const char *location; std::uint32_t subsong; };  // FROZEN v1
struct jl_search_query {                 // FROZEN v1
    const char *text;                    // trimmed, non-empty
    std::uint32_t kinds;                 // subset of get_kinds()
    std::uint32_t limit;                 // rows wanted per kind across this task's pages; 0 = totals only
    std::uint32_t flags;                 // jl_query_enter when the user pressed Return
};

// The frozen layout, the same on 64-bit Macs and 64-bit Windows.
static_assert(sizeof(jl_entity_view) == 104 && offsetof(jl_entity_view, badge_note) == 80 &&
              offsetof(jl_entity_view, handle) == 96);
static_assert(sizeof(jl_entity_ref) == 32 && sizeof(jl_search_query) == 24);

// Append-only (shared/jl_source_api_v2.h). A provider answers false for a value it doesn't know.
enum jl_relation : std::uint32_t {
    jl_relation_radio = 0,   // tracks like this one, the track itself first when the source gives it
    jl_relation_album,       // the album the track is on
    jl_relation_artist       // the track's main artist
};
JL_END

// Checks a source's recorded calls against the rules in shared/jl_source_api.h.
//
// Use: the test's fake host records one Event per call, in order, and asks violations() what broke.
// - Start:    the host called search() or resolve(); insideCall is true for anything recorded until it
//   returns, and during the task's cancel().
// - Page:     the provider called on_page (kind, count).
// - Done:     the provider called on_done (status); Resolved: on_resolved (status).
// - Cancel:   the host called the task's cancel().
// - Quit:     the provider's initquit::on_quit began (task is ignored).
// onMain is whether the call came on the main thread. Start is this header's addition to the design's event list:
// without it a task that never delivers anything couldn't be caught missing its completion.
//
// The rules (Rule below), each reported at the event that breaks it:
// - one completion (Done or Resolved) per started task, unless Quit came first; it comes last for its task;
// - no Page after the task's Cancel;
// - no provider call after Quit;
// - every call on main;
// - no provider call inside the call that started its task;
// - rows per kind, summed over a task's pages, within Rules::limit;
// - every page's kind within Rules::kinds (a jl_kind_bit mask).
JL_COMPONENT_BEGIN(source_contract)
inline namespace v1 {

enum class EventType : uint8_t { Start, Page, Done, Resolved, Cancel, Quit };

struct Event {
    EventType type = EventType::Start;
    uint32_t task = 0;           // the host's id for the task; Quit ignores it
    uint32_t kind = 0;           // Page: the jl_entity_kind value
    uint32_t count = 0;          // Page: rows in this page
    uint32_t status = 0;         // Done, Resolved: the jl_source_status value
    bool onMain = true;
    bool insideCall = false;     // recorded while the starting search() or resolve(), or a cancel(), hadn't returned
};

struct Rules {
    uint32_t kinds = 0;          // jl_kind_bit mask the provider declares (get_kinds())
    uint32_t limit = 10;         // jl_search_query::limit the host asked for
};

enum class Rule : uint8_t {
    MissingCompletion,           // a started task ended the log with no Done or Resolved, and no Quit came first
    ExtraCompletion,             // a second Done or Resolved for one task
    AfterCompletion,             // a Page after the task's completion
    PageAfterCancel,             // a Page after the task's Cancel
    AfterQuit,                   // a provider call after Quit
    OffMain,                     // a call off the main thread
    InsideCall,                  // a provider call inside the starting search() or resolve()
    OverLimit,                   // a kind's rows over Rules::limit across the task's pages
    KindNotDeclared,             // a Page of a kind outside Rules::kinds
};

struct Violation {
    Rule rule;
    size_t index;                // the breaking event's place in the log; the log's size for MissingCompletion
    uint32_t task;
};

inline const char *ruleName(Rule rule) {
    switch (rule) {
        case Rule::MissingCompletion: return "missing completion";
        case Rule::ExtraCompletion: return "extra completion";
        case Rule::AfterCompletion: return "page after completion";
        case Rule::PageAfterCancel: return "page after cancel";
        case Rule::AfterQuit: return "call after quit";
        case Rule::OffMain: return "off main";
        case Rule::InsideCall: return "inside the starting call";
        case Rule::OverLimit: return "rows over the limit";
        case Rule::KindNotDeclared: return "kind not declared";
    }
    return "";
}

namespace detail {

struct TaskState {
    uint32_t task = 0;
    bool started = false;
    bool completed = false;
    bool cancelled = false;
    uint32_t rows[32] = {};      // rows so far, by kind value (a declared kind fits a 32-bit mask)
};

inline TaskState &stateFor(std::vector<TaskState> &states, uint32_t task) {
    for (TaskState &state : states) {
        if (state.task == task) return state;
    }
    states.push_back(TaskState{});
    states.back().task = task;
    return states.back();
}

inline bool isProviderCall(EventType type) {
    return type == EventType::Page || type == EventType::Done || type == EventType::Resolved;
}

}  // namespace detail

inline std::vector<Violation> violations(const std::vector<Event> &events, const Rules &rules) {
    std::vector<Violation> out;
    std::vector<detail::TaskState> states;
    bool quit = false;
    for (size_t i = 0; i < events.size(); ++i) {
        const Event &event = events[i];
        if (!event.onMain) out.push_back({Rule::OffMain, i, event.task});
        if (event.type == EventType::Quit) {
            quit = true;
            continue;
        }
        const bool providerCall = detail::isProviderCall(event.type);
        if (providerCall && quit) out.push_back({Rule::AfterQuit, i, event.task});
        if (providerCall && event.insideCall) out.push_back({Rule::InsideCall, i, event.task});
        detail::TaskState &state = detail::stateFor(states, event.task);
        switch (event.type) {
            case EventType::Start:
                state.started = true;
                break;
            case EventType::Cancel:
                state.cancelled = true;
                break;
            case EventType::Page: {
                if (state.completed) out.push_back({Rule::AfterCompletion, i, event.task});
                if (state.cancelled) out.push_back({Rule::PageAfterCancel, i, event.task});
                if (event.kind >= 32 || (rules.kinds & (1u << event.kind)) == 0) {
                    out.push_back({Rule::KindNotDeclared, i, event.task});
                    break;
                }
                const uint64_t before = state.rows[event.kind];
                const uint64_t after = before + event.count;
                state.rows[event.kind] = after > UINT32_MAX ? UINT32_MAX : (uint32_t)after;
                if (after > rules.limit && before <= rules.limit) out.push_back({Rule::OverLimit, i, event.task});
                break;
            }
            case EventType::Done:
            case EventType::Resolved:
                if (state.completed) out.push_back({Rule::ExtraCompletion, i, event.task});
                state.completed = true;
                break;
            case EventType::Quit:
                break;
        }
    }
    for (const detail::TaskState &state : states) {
        if (state.started && !state.completed && !quit) {
            out.push_back({Rule::MissingCompletion, events.size(), state.task});
        }
    }
    return out;
}

}
JL_COMPONENT_END
