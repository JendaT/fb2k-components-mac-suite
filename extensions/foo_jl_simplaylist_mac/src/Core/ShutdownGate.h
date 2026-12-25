//
//  ShutdownGate.h
//  foo_simplaylist_mac
//
//  The process's shutdown gate, which keeps worker threads out of the host while it shuts down: see
//  core/common/ShutdownGate.h for the gate, its entries and GateHeld. on_quit closes it.
//
//  Free of the foobar2000 SDK, so it can be tested standalone.
//

#pragma once

#include "common/ShutdownGate.h"
#include "simplaylist/QuitGate.h"
#include "CoreNames.h"

#if SIMPLAYLIST_PROBE
#include "ProbeMainTime.h"
#endif

namespace simplaylist {

#if SIMPLAYLIST_PROBE
// Unified-search U3-2 P1: main's wait for the gate's mutex, when a worker held it, is timed (ProbeMainTime.h).
struct TimedGateLock {
    using Mutex = std::mutex;
    struct Lock {
        explicit Lock(std::mutex &m) : timed(m, probe_time::state().gate) {}
        probe_time::TimedLock timed;
    };
};
using ShutdownGate = jl::BasicShutdownGate<TimedGateLock>;
#else
using ShutdownGate = jl::ShutdownGate;
#endif

template <typename T>
using GateHeld = jl::GateHeld<T, ShutdownGate>;

// The process's gate. Never destroyed: exit() runs this image's static destructors
// too, and a worker that outlasted the wait still has to leave.
inline ShutdownGate &hostShutdownGate() {
    static ShutdownGate *gate = new ShutdownGate();
    return *gate;
}

// The same, for core's classes. Never destroyed either.
inline QuitGate &hostQuitGate() {
    static QuitGate *gate = new QuitGateOf<ShutdownGate>(hostShutdownGate());
    return *gate;
}

// Cheap enough to poll per track.
inline bool hostIsShuttingDown() {
    return hostShutdownGate().isShuttingDown();
}

}  // namespace simplaylist
