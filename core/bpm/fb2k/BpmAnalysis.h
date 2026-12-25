//
//  BpmAnalysis.h
//  core/bpm/fb2k
//
//  "Analyze BPM": asks TIDAL first for tracks it can match exactly, decodes
//  and analyses the rest, then opens the review window. Nothing is written
//  until the user confirms there.
//

#pragma once

#include <SDK/foobar2000.h>

#include "common/Base.h"

JL_COMPONENT_BEGIN(bpm)

// Main thread. Shows foobar2000's progress dialog while it runs.
void startAnalysis(metadb_handle_list_cref items);

JL_COMPONENT_END
