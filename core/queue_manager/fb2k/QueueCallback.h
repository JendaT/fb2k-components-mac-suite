#pragma once
#include "common/Observers.h"
JL_COMPONENT_BEGIN(queue_manager)

// Told of every change of the playback queue, on the main thread and before the call that made it returns. A rebuild of
// the queue is one for each step.
ObserverList<>& queueChanges();

// Told once, when foobar2000 quits: what a panel holds of foobar2000's has to go before foobar2000 shuts down, and the
// panel may stay until exit().
ObserverList<>& queueQuit();

JL_COMPONENT_END
