#pragma once
#include "common/Executor.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();                          // call it on the main thread, which has to run a message loop
JL_END
