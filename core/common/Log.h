#pragma once
#include "common/Base.h"
JL_BEGIN
struct Log {                                                       // any thread; the fb2k one adds the component's prefix
    virtual ~Log() = default;
    virtual void line(std::string_view text) = 0;
    virtual void error(std::string_view text) { line(text); }      // marked as an error where the console has such a mark
};
JL_END
