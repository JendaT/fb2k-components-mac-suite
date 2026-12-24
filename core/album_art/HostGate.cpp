#include "album_art/HostGate.h"

JL_COMPONENT_BEGIN(album_art)

ShutdownGate& hostShutdownGate() {
    static ShutdownGate* const gate = new ShutdownGate();
    return *gate;
}

bool hostIsShuttingDown() { return hostShutdownGate().isShuttingDown(); }

JL_COMPONENT_END
