//
//  SearchProbeFake.h
//  foo_simplaylist_mac
//
//  The probe's fake search sources (unified-search design 5.5, U1-4): three jl_source_provider services, "Fake A",
//  "Fake B" and "Fake C", that answer by a script the search_host trial sets, so the trial can drive the real source
//  host (SourceHost.h) through what a provider may do: pages at set times, an error, signed out, a hang, a throw, a
//  flood past the limit, and a racy provider whose queued page still goes out after cancel.
//
//  In the chain only in an armed probe launch with SPL_PROBE_FAKE_SOURCE=1 (probe_sandbox.sh launch --fake-source),
//  registered at dlopen by the probe's constructor, so a classic launch lists none. A probe build only: nothing of it
//  is in a Release build.
//
//  Every delivery is on main, a hop after the call that started it at the earliest (jl_source_api.h). Main throughout.
//

#pragma once

#if SIMPLAYLIST_PROBE

#include <cstddef>
#include <cstdint>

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
};

struct Script {
    Mode mode = Mode::Pages;
    uint32_t pages = 1;
    uint32_t rows = 0;          // per page
    uint32_t total = 0;         // each page's total; jl_total_unknown (UINT32_MAX) for unknown
    int64_t firstDelayMs = 0;   // 0 still means a hop later
    int64_t gapMs = 0;
};

// What the host reads once, when it lists the providers: set before the first session opens.
struct Identity {
    bool enterOnly = false;     // jl_cap_enter_only
    bool single = false;        // natural_context: single
    uint32_t searchDeadlineMs = 0;  // 0: the host's default, 15 s
};

struct Stats {
    uint64_t searches = 0;          // search() calls, a throwing one included
    uint64_t cancels = 0;           // cancel() calls that found the task running
    uint64_t pages = 0;
    uint64_t pagesAfterCancel = 0;  // Late's, on purpose
    uint64_t dones = 0;
    uint64_t open = 0;              // tasks started and not yet done
    uint64_t lastCancelNs = 0;      // CLOCK_UPTIME_RAW
};

// SPL_PROBE_FAKE_SOURCE=1 and an armed probe: the three enter the chain. From the probe's constructor, at dlopen.
void registerFromEnvironment();
bool registered();

const char *name(size_t slot);  // "Fake A", "Fake B", "Fake C"
void setIdentity(size_t slot, const Identity &identity);
void setScript(size_t slot, const Script &script);
Stats stats(size_t slot);
void resetStats();

// The probe's on_quit: no delivery from then on.
void quit();

}  // namespace simplaylist::search::probe_fake

#endif  // SIMPLAYLIST_PROBE
