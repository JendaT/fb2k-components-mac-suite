//
//  CoreNames.h
//  foo_jl_queue_manager
//
//  The component's own names for what lies in core/queue_manager.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(queue_manager)
namespace queue_ops {}
namespace stop_after_queue {}
JL_COMPONENT_END

namespace queue_ops = jl::queue_manager::queue_ops;
namespace stop_after_queue = jl::queue_manager::stop_after_queue;
namespace queue_config { using namespace jl::queue_manager; }
namespace queue_format { using namespace jl::queue_manager; }
namespace queue_persist { using namespace jl::queue_manager; }
namespace queue_reorder { using namespace jl::queue_manager; }
namespace queue_stop { using namespace jl::queue_manager; }
