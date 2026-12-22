#pragma once
// jl_source_contract.h -- checks a jl_source_provider's recorded calls against jl_source_api.h's rules, v1.
//
// Pure C++20, header-only, no SDK, no Foundation: a provider's unit test includes it without foobar2000. The body sits
// in "#pragma GCC visibility push(hidden)" and in namespace jl_source_contract::v1 (inline), with no mutable inline or
// static state (the shared-header hygiene of JLPlayRouterCore.h). It adds no .cpp or .mm to shared/: Cloud Streamer
// compiles every top-level shared/*.{cpp,mm}.
//
// Checks v1 of jl_source_api.h, frozen at SimPlaylist 2.1's U3-3. For providers: docs/design/2026-12-22-source-api.md.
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

#include <cstddef>
#include <cstdint>
#include <vector>

#pragma GCC visibility push(hidden)

namespace jl_source_contract {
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

}  // inline namespace v1
}  // namespace jl_source_contract

#pragma GCC visibility pop
