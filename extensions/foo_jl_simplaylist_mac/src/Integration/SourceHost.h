//
//  SourceHost.h
//  foo_simplaylist_mac
//
//  SimPlaylist's host for search sources: core/simplaylist/SearchHost.h, whose rules and words these are, over the
//  jl_source_provider services of shared/jl_source_api.h, the play router (PlayRouterService.h) and Local's corpus
//  (LocalSearch.h). Every provider's Objective-C exception hides it as a C++ one does.
//
//  SimPlaylist's own types only in its signatures (D218). Main thread throughout.
//

#pragma once

#include "simplaylist/SearchHost.h"
#include "../Core/CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace simplaylist::search {

using jl::simplaylist::search::TrackSource;  // DetectionCore.h has another

// The process's one, never destroyed, and what most ask of it.
JL_HIDDEN SearchHost *searchHost();
JL_HIDDEN std::shared_ptr<HostSession> openSearchSession(std::function<void()> changed);
JL_HIDDEN std::optional<TrackSource> sourceOfTrack(const std::string &location, uint32_t subsong,
                                                   const std::vector<SourceRelations::Relation> &asked);

// on_quit, right after the shutdown gate closes: every session's tasks cancelled, then Local's (LocalSearch.h). Main.
void stopSearchForQuit();

#if SIMPLAYLIST_PROBE
// The probe's # search_idle line: whether the providers were enumerated, and how many. Main.
bool providersEnumerated();
size_t providerCount();

// The search_host trial's view (U1-4). Main throughout.
std::string providerName(size_t provider);
bool providerHidden(size_t provider);  // threw: hidden for the process
size_t providerThrowLogs(size_t provider);  // its "threw" console lines

// Every search the host starts while recording is on, one record each, with the provider's calls on it.
struct HostProbeTask {
    size_t provider = 0;
    size_t source = 0;        // the session's source it searched for (two sources may share a provider)
    uint64_t startNs = 0;     // the host called search() (CLOCK_UPTIME_RAW, as the probe's nowNs)
    uint64_t trackPageNs = 0; // the first on_page of the track kind; 0 none
    uint64_t cancelNs = 0;    // the host called cancel(); 0 never
    uint64_t doneNs = 0;      // the first on_done; 0 none
    uint32_t doneStatus = 0;  // its jl_source_status
    uint32_t dones = 0;       // on_done calls
    uint32_t pages = 0;       // on_page calls
    uint32_t pagesAfterCancel = 0;  // on_page calls after the host's cancel()
    uint32_t pagesChanged = 0;      // the session took and changed something (SearchSession::page)
    uint32_t pagesChangedAfterCancel = 0;  // never, if the host drops a cancelled task's deliveries
    uint32_t rows = 0;        // rows offered, all kinds
    // Each kind's last page's total, by jl_entity_kind; UINT32_MAX (jl_total_unknown) unknown or no page of the kind.
    uint32_t totals[SearchSession::kKindCount] = {UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX};
    bool doneTaken = false;   // the session took the on_done
};
void hostProbeRecord(bool on);  // on clears what was recorded
const std::vector<HostProbeTask> &hostProbeTasks();
// A provider's recorded calls checked by shared/jl_source_contract.h (kinds as declared, the host's limit): each broken
// rule's name and count, in the header's rule order.
std::vector<std::pair<std::string, size_t>> hostProbeViolations(size_t provider);

// A provider as the host has read it (U3-2): its kinds and capabilities from when it listed the providers, its debounce
// from the last query (0 before one). single is its natural context for a track, asked now as the host asks it at each verb.
struct HostProbeProvider {
    uint32_t kinds = 0;
    bool enterOnly = false;
    bool resolve = false;
    bool single = false;
    uint32_t debounceMs = 0;
};
HostProbeProvider hostProbeProvider(size_t provider);
#endif

}  // namespace simplaylist::search
