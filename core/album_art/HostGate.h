#pragma once

#include "common/ShutdownGate.h"

JL_COMPONENT_BEGIN(album_art)

// The process's gate. The art fetches hold their places through it, and the quit closes it. Never destroyed: exit() runs
// this image's static destructors too, and a worker that outlasted the wait still has to leave.
ShutdownGate& hostShutdownGate();

// Cheap enough to poll per track.
bool hostIsShuttingDown();

JL_COMPONENT_END
