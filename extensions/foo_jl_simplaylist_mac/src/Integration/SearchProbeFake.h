//
//  SearchProbeFake.h
//  foo_simplaylist_mac
//
//  The probe's fake search sources (unified-search design 5.5, U1-4): three jl_source_provider services, "Fake A",
//  "Fake B" and "Fake C", that answer by a script the search_host trial sets, so the trial can drive the real source
//  host (SourceHost.h) through what a provider may do: pages at set times, an error, signed out, a hang, a throw, a
//  flood past the limit, and a racy provider whose queued page still goes out after cancel. From U3-2 they can also stand
//  for a remote service: albums, Single, Enter-only, a debounce, rows with real sandbox tracks behind them and resolve().
//  Each is a jl_source_provider_v2 (S50): the radio, album and artist of its rows' tracks, once a trial gave them.
//
//  In the chain only in an armed probe launch with SPL_PROBE_FAKE_SOURCE set to a spec (probe_sandbox.sh launch
//  --fake-source <spec>), registered at dlopen by the probe's constructor, so a classic launch lists none. The spec sets
//  who the three are for the whole process, as the host reads it once (U3-2, F5):
//  - 1:      three plain track sources, no resolve (the search_host trial);
//  - stream: Fake A, tracks and albums, list, resolves; Fake B, tracks, Enter-only, resolves; Fake C, tracks, Single,
//            resolves, a 400 ms debounce (the --search-stream launch).
//  Any other text registers none. A probe build only: nothing of it is in a Release build.
//
//  Every delivery is on main, a hop after the call that started it at the earliest (jl_source_api.h). Main throughout.
//

#pragma once

#if SIMPLAYLIST_PROBE

#include "../../../../shared/jl_source_api_v2.h"

#include <cstddef>
#include <cstdint>
#include <string>

namespace simplaylist::search::probe_fake {

inline constexpr size_t kSlots = 3;

enum class Mode : uint32_t {
    Pages,      // `pages` pages of `rows` track rows, the first firstDelayMs after search(), then one every gapMs; then
                // on_done(ok) a hop after the last
    Hang,       // nothing until cancel()
    Error,      // on_done(failed, "Fake failed") firstDelayMs after search()
    SignedOut,  // get_state says signed out
    Late,       // as Pages; at cancel() the next page still goes out before on_done(cancelled): the host must drop it
    ThrowCpp,   // search() throws a C++ exception
    ThrowObjc,  // search() raises an Objective-C exception
    ErrorAfter, // as Pages, then on_done(failed, "Fake failed") a hop after the last page instead of ok
};

struct Script {
    Mode mode = Mode::Pages;
    uint32_t pages = 1;
    uint32_t rows = 0;          // track rows per page
    uint32_t total = 0;         // each track page's total; jl_total_unknown (UINT32_MAX) for unknown
    int64_t firstDelayMs = 0;   // 0 still means a hop later
    int64_t gapMs = 0;
    uint32_t albumRows = 0;     // album rows per page, an on_page of their own after the tracks'; their total is all of them
};

// What the host reads once, when it lists the providers: set before the first session opens.
struct Identity {
    bool enterOnly = false;     // jl_cap_enter_only
    bool single = false;        // natural_context: single
    uint32_t searchDeadlineMs = 0;  // 0: the host's default, 15 s
    uint32_t kinds = jl_kind_bit(jl_kind_track);  // get_kinds
    bool resolve = false;       // jl_cap_resolve
    uint32_t debounceMs = 0;
};

struct Stats {
    uint64_t searches = 0;          // search() calls, a throwing one included
    uint64_t cancels = 0;           // cancel() calls that found the task running
    uint64_t pages = 0;
    uint64_t pagesAfterCancel = 0;  // Late's, on purpose
    uint64_t dones = 0;
    uint64_t open = 0;              // tasks started and not yet done
    uint64_t lastCancelNs = 0;      // CLOCK_UPTIME_RAW
    uint64_t resolves = 0;          // resolve() calls, and what they asked for
    uint64_t trackRefs = 0;
    uint64_t albumRefs = 0;
    uint64_t queryRefs = 0;
    uint64_t relatedAsks = 0;       // related() calls, and those answered yes
    uint64_t relatedYes = 0;
    uint64_t relatedRefs = 0;       // resolve()'s of an id related() gave
};

// SPL_PROBE_FAKE_SOURCE with a spec, and an armed probe: the three enter the chain. From the probe's constructor, at
// dlopen.
void registerFromEnvironment();
bool registered();
bool streaming();  // the spec was "stream"

const char *name(size_t slot);  // "Fake A", "Fake B", "Fake C"
GUID guid(size_t slot);
void setIdentity(size_t slot, const Identity &identity);
void setScript(size_t slot, const Script &script);

// The tracks behind a slot's rows: row n of a search is track n mod their count, its path and subsong the row's location.
// The rows carry no handle, as a remote source's don't, so every verb goes through resolve(). With none (the search_host
// trial) a row has no location.
void setTracks(size_t slot, metadb_handle_list_cref tracks);
// What a slot's album row n resolves to, and the id that row has.
void setAlbumTracks(size_t slot, uint32_t album, metadb_handle_list_cref tracks);
std::string albumId(size_t slot, uint32_t album);

// What stands in that relation to every track of the slot (setTracks): related() says yes from then on, and resolve()
// gives these, delayMs after it was asked. With a message resolve() fails with it and status instead. clearRelated: no to
// every relation again.
void setRelated(size_t slot, jl_relation relation, metadb_handle_list_cref tracks, const char *message = "",
                jl_source_status status = jl_source_failed, int64_t delayMs = 0);
void clearRelated(size_t slot);
// In every id related() gives, and in nothing else: an origin that has it broke jl_source_api_v2.h's rule.
extern const char *const kRelatedId;

Stats stats(size_t slot);
void resetStats();

// The probe's on_quit: no delivery from then on, and no track held.
void quit();

}  // namespace simplaylist::search::probe_fake

#endif  // SIMPLAYLIST_PROBE
