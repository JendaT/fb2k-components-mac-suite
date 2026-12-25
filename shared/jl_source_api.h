#pragma once
// jl_source_api.h -- search sources for SimPlaylist's jl_search element (unified search), v1.
//
// FROZEN v1 (SimPlaylist 2.1's U3-3): the GUIDs, structs, methods and enum values here don't change again (see ABI).
// For providers: docs/design/2026-12-22-source-api.md. The design: docs/design/2026-11-17-unified-search.md.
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
//   provider's own threads, on queues of its own, never behind its browser UI's jobs. Both return a task, never null: a
//   search that can't start still returns one and ends it with on_done a hop later.
// - jl_search_sink and jl_resolve_notify methods: called by the provider on the main thread, never from inside the
//   search()/resolve() call that started them (the first delivery is at least one hop later), nor from inside cancel().
// - jl_source_task::cancel(): main thread, idempotent, returns at once.
// Completion
// - on_done / on_resolved: exactly once per task, last, also after cancel (jl_source_cancelled) or an error, unless
//   foobar2000 is quitting. After cancel() no on_page is delivered.
// - Send on_done with the last page, or right after it. The source's own rows can move up when it ends: at once nobody
//   sees it, later they jump.
// - A new task may start while a cancelled one still unwinds: no abort state is shared between tasks.
// Deadlines: search_deadline_ms() and resolve_deadline_ms(), 0 = the host's default (15 s and 60 s). The host caps
//   them at 60 s and 300 s. Past its deadline the host cancels a task and drops its late deliveries.
// Data
// - Every pointer in jl_entity_view, jl_entity_ref and jl_search_query is borrowed for the call: copy what you keep.
//   Strings are UTF-8 and never null ("" = none). handle may be null; take a reference to keep it.
// - A track view's location is playable and its metadata already seeded, so no info read waits on the network.
//   A provider may seed every delivered row's metadata; it starts no thumbnail fetch at delivery.
// - The host asks for at most 10 rows per kind. Show All goes through resolve() with a jl_kind_query ref.
// - on_page's total: the kind's whole count when it is exact, else jl_total_unknown; the kind's last page's stands. An
//   unknown total shows as the rows, with "+" once they reach the limit ("10+ tracks"). A count known to be too low is
//   unknown, not a total.
// - resolve() delivers handles in play order: track refs, and mix refs with a location, one to one; a container
//   expanded; a query's result in the source's own order. A track that can't be resolved is skipped and counted in
//   on_resolved's message, with jl_source_ok: with any other status the host drops the tracks. A resolved track keeps
//   its row's location and subsong.
// - resolve() of a jl_kind_query gives the source's whole result for the text, up to a cap of its own, never just the
//   rows search() was asked for (jl_search_query::limit). For any text, searched before or not.
//   Where a search costs a subprocess, fetch the whole result in search() and deliver limit rows of it. resolve() of
//   the same text then joins that search while it runs, or takes its result once it ended jl_source_ok. After a search
//   that failed or was cancelled, resolve() searches again.
// - Return may call search() with jl_query_enter and then resolve() of the same text in one turn, or search() alone
//   (the user's Return was for another source), or resolve() alone. They are two tasks: cancelling one leaves the other
//   running, and shared work stops when both are cancelled.
// - A jl_kind_mix with a location is one playable track (a Mixcloud show), and natural_context(jl_kind_mix) says
//   whether it plays alone. With location "" it is a container. A source's mixes are all one or all the other.
// Errors: no method throws or lets an Objective-C exception escape; hosts guard every call anyway.
// Quit: providers cancel their own work in their initquit::on_quit; hosts cancel their tasks in theirs. Either order.
//   Once a provider's on_quit begins it calls no sink: every main-queue hop checks a quitting flag. Host sinks stay
//   valid after the host quits and do nothing.
// Cost: a provider without jl_cap_enter_only must answer a keystroke without a subprocess. Debounce is the host's,
//   never sooner than debounce_ms() after the last keystroke.
// ABI: structs FROZEN per interface GUID (no adding, removing, reordering); enums and bit sets append-only. A value you
//   don't know: a status is a failure, a state is ready, a context is list, a kind's page or ref is skipped, a flag
//   bit is ignored. Anything more is jl_source_provider_v2 : jl_source_provider with its own GUID, found
//   with service_query_t (the search_filter_v2..v4 pattern, search_tools.h:23-56).
// Testing: shared/jl_source_contract.h checks a provider's recorded sink calls against the rules above, with no SDK.

#include <foobar2000/SDK/foobar2000.h>

#include <cstddef>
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
    jl_cap_resolve      = 1u << 0,       // resolve() works. Without it only rows with a handle play, show or queue
    jl_cap_enter_only   = 1u << 1,       // search() only on Return (SoundCloud: one yt-dlp per query)
    jl_cap_query_syntax = 1u << 2,       // takes foobar2000 query syntax as typed (Local)
    jl_cap_settings     = 1u << 3,       // open_settings() does something; set it if a state or status can be
                                         // signed_out or needs_setup, whose button calls it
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
    const char *location;                // tracks and playable mixes: fb2k path, metadata seeded; else ""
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

// The frozen layout, on both of foobar2000's Mac architectures (LP64).
static_assert(sizeof(jl_entity_view) == 104 && offsetof(jl_entity_view, badge_note) == 80 &&
              offsetof(jl_entity_view, handle) == 96);
static_assert(sizeof(jl_entity_ref) == 32 && sizeof(jl_search_query) == 24);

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
    virtual uint32_t get_kinds() = 0;                    // jl_kind_bit mask search() can return; never jl_kind_query
    virtual jl_context natural_context(jl_entity_kind kind) = 0;
    virtual uint32_t debounce_ms() = 0;
    virtual uint32_t search_deadline_ms() = 0;           // 0 = the host's default, 15 s; capped at 60 s
    virtual uint32_t resolve_deadline_ms() = 0;          // 0 = the host's default, 60 s; capped at 300 s
    virtual jl_source_state get_state(pfc::string_base &reason) = 0;   // cheap; read at each keystroke
    virtual void open_settings() = 0;
    virtual jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) = 0;
    virtual jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) = 0;
    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_source_provider);
};

// Layout 1, frozen. No earlier layouts.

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
