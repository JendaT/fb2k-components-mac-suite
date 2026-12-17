#pragma once
// jl_source_api.h -- search sources for SimPlaylist's jl_search element (unified search), v1.
//
// UNRELEASED LAYOUT (draft, SimPlaylist 2.1's U1-1). Until SimPlaylist 2.1 freezes v1 the layout may change with new
// GUIDs, the earlier ones recorded at the end (jl_beatgrid_api.h precedent). Providers outside SimPlaylist register in
// debug builds only until then. The design: docs/design/2026-11-17-unified-search.md, section 5.4 and S23.
//
// A component registers one jl_source_provider per source with FB2K_SERVICE_FACTORY (SDK service.h:759; a singleton
// made at the first instance_create, :680-685). The host (foo_jl_simplaylist) enumerates them on the main thread:
// for (auto p : jl_source_provider::enumerate()). Never fb2k::std_api_try_get: it fails unless exactly one factory
// exists (service.cpp:55-63). Never service_by_guid in shared code (static template data): hosts map get_guid().
//
// Threads
// - get_guid, get_name, get_capabilities, get_kinds, natural_context, search_deadline_ms, resolve_deadline_ms: any
//   thread, constant for the process, no I/O. get_name may change only between processes. debounce_ms: any thread, no
//   I/O; the host reads it at each keystroke, so it may follow a setting (Local's follows its search engine).
// - get_state, open_settings, search, resolve: main thread. search and resolve return at once; the work runs on the
//   provider's own threads, on queues of its own, never behind its browser UI's jobs.
// - jl_search_sink and jl_resolve_notify methods: called by the provider on the main thread, never from inside the
//   search()/resolve() call that started them (the first delivery is at least one hop later).
// - jl_source_task::cancel(): main thread, idempotent, returns at once.
// Completion
// - on_done / on_resolved: exactly once per task, last, also after cancel (jl_source_cancelled) or an error, unless
//   foobar2000 is quitting. After cancel() no on_page is delivered.
// - A new task may start while a cancelled one still unwinds: no abort state is shared between tasks.
// Deadlines: search_deadline_ms() and resolve_deadline_ms(), 0 = the host's default (15 s and 60 s). The host caps
//   them at 60 s and 300 s. Past its deadline the host cancels a task and drops its late deliveries.
// Data
// - Every pointer in jl_entity_view, jl_entity_ref and jl_search_query is borrowed for the call: copy what you keep.
//   Strings are UTF-8 and never null ("" = none). handle may be null; take a reference to keep it.
// - A track view's location is playable and its metadata already seeded, so no info read waits on the network.
//   A provider may seed every delivered row's metadata; it starts no thumbnail fetch at delivery.
// - The host asks for at most 10 rows per kind. Show All goes through resolve() with a jl_kind_query ref.
// - resolve() delivers handles in play order: track refs one to one, a container expanded, a query's result sorted.
//   A track that can't be resolved is skipped and counted in on_resolved's message.
// - resolve() of a jl_kind_query for the text of a search still running joins that search (never a second
//   subprocess); for the text of the last finished search it returns that result.
// Errors: no method throws or lets an Objective-C exception escape; hosts guard every call anyway.
// Quit: providers cancel their own work in their initquit::on_quit; hosts cancel their tasks in theirs. Either order.
//   Once a provider's on_quit begins it calls no sink: every main-queue hop checks a quitting flag. Host sinks stay
//   valid after the host quits and do nothing.
// Cost: a provider without jl_cap_enter_only must answer a keystroke without a subprocess. Debounce is the host's,
//   never sooner than debounce_ms() after the last keystroke.
// ABI: structs FROZEN per interface GUID (no adding, removing, reordering); enums and bit sets append-only, unknown
//   values read as the default. Anything more is jl_source_provider_v2 : jl_source_provider with its own GUID, found
//   with service_query_t (the search_filter_v2..v4 pattern, search_tools.h:23-56).
// Testing: shared/jl_source_contract.h checks a provider's recorded sink calls against the rules above, with no SDK.

#include <foobar2000/SDK/foobar2000.h>

#include <cstdint>

enum jl_entity_kind : uint32_t {
    jl_kind_track = 0, jl_kind_album, jl_kind_artist, jl_kind_playlist, jl_kind_mix,
    jl_kind_query,                       // a container whose id is the search text: Show All
};
static inline constexpr uint32_t jl_kind_bit(jl_entity_kind k) { return 1u << (uint32_t)k; }
static inline const char *jl_kind_name(jl_entity_kind k) {   // the text jl_pasteboard.h and origins use
    switch (k) {
        case jl_kind_track: return "track";       case jl_kind_album: return "album";
        case jl_kind_artist: return "artist";     case jl_kind_playlist: return "playlist";
        case jl_kind_mix: return "mix";           case jl_kind_query: return "query";
    }
    return "";
}

enum : uint32_t {                        // get_capabilities()
    jl_cap_resolve      = 1u << 0,       // resolve() expands containers (album, artist, playlist, query)
    jl_cap_enter_only   = 1u << 1,       // searched only on Return (SoundCloud: one yt-dlp per query)
    jl_cap_query_syntax = 1u << 2,       // takes foobar2000 query syntax as typed (Local)
    jl_cap_settings     = 1u << 3,       // open_settings() does something
};
enum jl_source_state : uint32_t { jl_state_ready = 0, jl_state_signed_out, jl_state_offline, jl_state_needs_setup,
                                  jl_state_loading };
enum jl_context : uint32_t { jl_context_list = 0, jl_context_single };       // jl_router::Context
// jl_source_* rather than jl_status_*: jl_status_api.h already has jl_status_failed, and one file may include both.
enum jl_source_status : uint32_t { jl_source_ok = 0, jl_source_cancelled, jl_source_failed, jl_source_query_error,
                                   jl_source_signed_out, jl_source_offline, jl_source_rate_limited, jl_source_timeout };
enum : uint32_t { jl_entity_explicit = 1u << 0, jl_entity_unavailable = 1u << 1 };   // jl_entity_view::flags
enum : uint32_t { jl_query_enter = 1u << 0 };                                        // jl_search_query::flags
inline constexpr uint32_t jl_total_unknown = UINT32_MAX;

struct jl_entity_view {                  // FROZEN v1; borrowed
    jl_entity_kind kind; uint32_t flags;
    const char *id;                      // provider id, stable across sessions
    const char *location;                // tracks: playable fb2k path, metadata seeded; containers: ""
    uint32_t subsong;
    const char *title, *subtitle, *detail;   // subtitle: artist; detail: album, year or "12 tracks"
    double duration;                     // seconds, 0 unknown
    const char *isrc, *badge, *badge_note, *artwork;  // badge "MAX", "HI-RES", "320"; badge_note: the badge's tooltip,
                                                      // "" = none; artwork: https URL or provider key
    metadb_handle *handle;               // local tracks; null otherwise
};
struct jl_entity_ref { jl_entity_kind kind; const char *id; const char *location; uint32_t subsong; };  // FROZEN v1
struct jl_search_query {                 // FROZEN v1
    const char *text;                    // trimmed, non-empty
    uint32_t kinds;                      // subset of get_kinds()
    uint32_t limit;                      // rows wanted per kind across this task's pages; 0 = totals only
    uint32_t flags;                      // jl_query_enter when the user pressed Return
};

class NOVTABLE jl_source_task : public service_base {          // provider-implemented
public:
    virtual void cancel() = 0;
    FB2K_MAKE_SERVICE_INTERFACE(jl_source_task, service_base);
};
class NOVTABLE jl_search_sink : public service_base {           // host-implemented
public:
    // Rows of one kind, after that kind's earlier pages; count may be 0 with a total.
    virtual void on_page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) = 0;
    virtual void on_done(jl_source_status status, const char *message) = 0;   // exactly once, last; message user-facing
    FB2K_MAKE_SERVICE_INTERFACE(jl_search_sink, service_base);
};
class NOVTABLE jl_resolve_notify : public service_base {        // host-implemented
public:
    virtual void on_resolved(jl_source_status status, metadb_handle_list_cref tracks, const char *message) = 0;  // once
    FB2K_MAKE_SERVICE_INTERFACE(jl_resolve_notify, service_base);
};
class NOVTABLE jl_source_provider : public service_base {
public:
    virtual GUID get_guid() = 0;                         // the source, forever: pasteboard src, origin entity
    virtual void get_name(pfc::string_base &out) = 0;    // "Local", "TIDAL", "SoundCloud"
    virtual uint32_t get_capabilities() = 0;
    virtual uint32_t get_kinds() = 0;                    // jl_kind_bit mask search() can return
    virtual jl_context natural_context(jl_entity_kind kind) = 0;
    virtual uint32_t debounce_ms() = 0;
    virtual uint32_t search_deadline_ms() = 0;           // 0 = the host's default, 15 s; capped at 60 s
    virtual uint32_t resolve_deadline_ms() = 0;          // 0 = the host's default, 60 s; capped at 300 s
    virtual jl_source_state get_state(pfc::string_base &reason) = 0;   // cheap; read before each query
    virtual void open_settings() = 0;
    virtual jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) = 0;
    virtual jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) = 0;
    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_source_provider);
};

// Layout 1 (this draft, U1-1). No earlier layouts.

// {E4A3EE36-EAB6-40E6-87C6-A1D57DB1ADC3}
inline const GUID jl_source_task::class_guid =
    { 0xe4a3ee36, 0xeab6, 0x40e6, { 0x87, 0xc6, 0xa1, 0xd5, 0x7d, 0xb1, 0xad, 0xc3 } };

// {6DDFFC6C-221C-4EAB-9BA3-FDD05DC1CB36}
inline const GUID jl_search_sink::class_guid =
    { 0x6ddffc6c, 0x221c, 0x4eab, { 0x9b, 0xa3, 0xfd, 0xd0, 0x5d, 0xc1, 0xcb, 0x36 } };

// {D8C6DC2E-B4B8-4B69-8C1E-A29B14BAC30E}
inline const GUID jl_resolve_notify::class_guid =
    { 0xd8c6dc2e, 0xb4b8, 0x4b69, { 0x8c, 0x1e, 0xa2, 0x9b, 0x14, 0xba, 0xc3, 0x0e } };

// {B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A}
inline const GUID jl_source_provider::class_guid =
    { 0xb6e66eaa, 0xfcb1, 0x4f35, { 0xa2, 0x13, 0xaa, 0x11, 0xef, 0x80, 0xfa, 0x2a } };
