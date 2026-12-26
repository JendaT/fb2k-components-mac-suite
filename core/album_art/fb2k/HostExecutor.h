#pragma once

#include "common/Executor.h"

JL_COMPONENT_BEGIN(album_art)

// Each platform's own files define it. Made at the first use and never destroyed: a callback may come while the process exits.
Executor& hostExecutor();

// Runs an art fetch on a worker, side by side with others. What the host left there to be released later goes before the
// task does, and with it its place in the gate: nothing of the host may be released during the exit.
void postFetch(Task fetch);

JL_COMPONENT_END
