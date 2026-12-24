#pragma once
#include "common/Services.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();
std::shared_ptr<Files> makeFiles();
JL_END
