#pragma once
#include "common/Executor.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();
JL_END
