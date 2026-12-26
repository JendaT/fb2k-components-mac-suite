//
//  StopAfterQueue.h
//  foo_jl_queue_manager
//
//  "Stop After Queue" feature: settings access shared by the Playback
//  menu command, the Queue Manager context menu and the preferences page,
//  plus the SDK glue that feeds StopAfterQueuePolicy.
//  All functions must be called from the main thread.
//

#pragma once

#include "common/Base.h"
#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(queue_manager)
namespace stop_after_queue {

bool isEnabled();
// Turning the feature off also cancels a stop it already armed
void setEnabled(bool enabled);

// "Only once": the feature turns itself off after stopping playback once
bool isOnlyOnce();
void setOnlyOnce(bool onlyOnce);

// Called for every playback queue change (from playback_queue_callback)
void onQueueChanged(playback_queue_callback::t_change_origin origin);

// Release held track handles; queue changes count no more. Call from initquit::on_quit
void shutdown();

} // namespace stop_after_queue
JL_COMPONENT_END
