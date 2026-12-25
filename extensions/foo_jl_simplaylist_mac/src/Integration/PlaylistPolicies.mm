//
//  PlaylistPolicies.mm
//  foo_simplaylist_mac
//

#include "PlaylistPolicies.h"

#include "../fb2k_sdk.h"
#include "../Core/OpenPathTimers.h"
#include "HostServices.h"
#include "PlayRouterService.h"
#include "simplaylist/fb2k/FinderOpenPolicy.h"
#include "simplaylist/fb2k/LibrarySelectionSort.h"
#include "simplaylist/fb2k/PlayingPlaylistGuard.h"
#include "../Core/CoreNames.h"

namespace {

using jl::simplaylist::FinderOpenPolicy;
using jl::simplaylist::FinderOpenResult;
using jl::simplaylist::LibrarySelectionSort;
using jl::simplaylist::PlayingPlaylistGuard;

// Browsing is a cached flag, so with it off (every install: Browsing is built but hidden, D250) no role is read.
jl_router::Role roleWithBrowsingOn(t_size playlist) {
    return simplaylist::browsingOn() ? simplaylist::roleOfIndex(playlist) : jl_router::Role::None;
}

// What the guard and the sort say comes from a library viewer's refill or a timer, never a list operation.
void aside(const std::function<void()> &run) {
    SPL_CONSOLE_ASIDE();
    run();
}

class Trace : public jl::simplaylist::FinderOpenTrace {
    void roleSkipped([[maybe_unused]] int role, [[maybe_unused]] t_size playlist) override {
        SPL_MARK(finder_role_skip, (int32_t)role, (int32_t)playlist);
    }
    void cleared([[maybe_unused]] bool armed, [[maybe_unused]] t_size playlist) override {
        SPL_MARK(finder_arm, armed ? 1 : 0, (int32_t)playlist);
    }
    void added([[maybe_unused]] bool detected, [[maybe_unused]] t_size start, [[maybe_unused]] t_size count) override {
        SPL_MARK(finder_detect, detected ? 1 : 0, (int32_t)start, (int32_t)count);
    }
    void finished([[maybe_unused]] const FinderOpenResult &result, [[maybe_unused]] int64_t behavior) override {
        using End = jl::simplaylist::FinderOpenEnd;
        if (result.end == End::None) return;
        if (result.end == End::Locked) {
            SPL_MARK(finder_exit, (int32_t)result.end, (int32_t)behavior, result.targetLocked ? 1 : 0);
        } else {
            SPL_MARK(finder_exit, (int32_t)result.end, (int32_t)behavior);
        }
    }
};

#if SIMPLAYLIST_PROBE
using End = jl::simplaylist::FinderOpenEnd;
static_assert((int)End::Acted == spl_probe::finder_acted && (int)End::Changed == spl_probe::finder_changed &&
              (int)End::NoUndo == spl_probe::finder_no_undo && (int)End::Locked == spl_probe::finder_locked &&
              (int)End::UndoFailed == spl_probe::finder_undo_failed && (int)End::NoTarget == spl_probe::finder_no_target &&
              (int)End::Cleared == spl_probe::finder_cleared && (int)End::Failed == spl_probe::finder_failed);
#endif

// Pointers, so that exit() destroys none that is still registered with the host.
FinderOpenPolicy *g_finderOpen = nullptr;
PlayingPlaylistGuard *g_playingGuard = nullptr;
LibrarySelectionSort *g_librarySort = nullptr;

template <class Policy>
void stop(Policy *&policy) {
    delete policy;
    policy = nullptr;
}

}  // namespace

namespace simplaylist {

void startFinderOpenPolicy() {
    static auto *trace = new Trace();
    if (g_finderOpen) return;
    g_finderOpen = new FinderOpenPolicy(hostExecutor(), hostSettings(),
                                        [](t_size playlist) { return (int)roleWithBrowsingOn(playlist); }, *trace);
}

void stopFinderOpenPolicy() {
    stop(g_finderOpen);
}

void startPlayingPlaylistGuard() {
    if (g_playingGuard) return;
    g_playingGuard = new PlayingPlaylistGuard(
        hostExecutor(), hostSettings(),
        [](t_size playlist) { return roleWithBrowsingOn(playlist) == jl_router::Role::NowPlaying; }, aside);
}

void stopPlayingPlaylistGuard() {
    stop(g_playingGuard);
}

void startLibrarySelectionSort() {
    if (!g_librarySort) g_librarySort = new LibrarySelectionSort(hostExecutor(), hostSettings(), aside);
}

void stopLibrarySelectionSort() {
    stop(g_librarySort);
}

void sortLibrarySelection() {
    if (g_librarySort) g_librarySort->sort();
}

}  // namespace simplaylist
