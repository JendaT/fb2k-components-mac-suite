#pragma once

#include "common/Executor.h"

JL_COMPONENT_BEGIN(album_art)

// Each platform's own files define it. Made at the first use and never destroyed: a callback may come while the process exits.
Executor& hostExecutor();

JL_COMPONENT_END
