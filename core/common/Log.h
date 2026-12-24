#pragma once
#include "common/Base.h"
JL_BEGIN
struct Log { virtual ~Log() = default; virtual void line(std::string_view text) = 0; };   // any thread; the fb2k one adds the component's prefix
JL_END
