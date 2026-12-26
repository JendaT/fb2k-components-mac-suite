//
//  GroupDetectionService.mm
//  foo_simplaylist_mac
//
//  See GroupDetectionService.h.
//

#include "GroupDetectionService.h"

#import "PlaylistCallbacks.h"
#include "HostServices.h"
#include "../Core/BackgroundBuildClock.h"
#include "../Core/ShutdownGate.h"
#if SIMPLAYLIST_PROBE
#include "../Core/OpenPathTimers.h"
#import "OpenPathProbe.h"
#endif

namespace simplaylist {

namespace {

LayoutDetection::Host processHost() {
    std::function<void(const Cancelled &)> beforeRead;
#if SIMPLAYLIST_PROBE
    beforeRead = [](const Cancelled &cancelled) {
        if (SPL_PROBE_ARMED()) spl_probe::holdDetectionWorker(cancelled);
    };
#endif
    return {hostExecutor(), hostQuitGate(), backgroundBuildActivity(), buildClockSeconds,
            [] { SimPlaylistCallbackManager::instance().flushPendingNow(); }, std::move(beforeRead)};
}

}  // namespace

GroupDetectionService::GroupDetectionService() : LayoutDetection(processHost()) {}

}  // namespace simplaylist
