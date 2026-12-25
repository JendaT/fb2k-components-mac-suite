#pragma once
#include "common/Observers.h"
JL_COMPONENT_BEGIN(queue_manager)

// Told of every change of the playback queue, on the main thread and before the call that made it returns. A rebuild of
// the queue is one for each step.
ObserverList<>& queueChanges();

JL_COMPONENT_END
