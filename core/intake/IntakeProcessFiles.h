//
//  IntakeProcessFiles.h
//  foo_jl_intake
//
//  The names of the files a ProcessService lets a child write to, and which
//  of them are left over from a process that is gone.
//
//  Thread-safety: pure functions.
//

#pragma once

#include <cstdint>
#include <string>
#include <string_view>

#include "common/Path.h"
#include "intake/IntakeProcessTypes.h"

JL_COMPONENT_BEGIN(intake)

struct OutputFileNames {
    std::string out;
    std::string err;  // empty: stderr goes to the null device
};

// The names for `spec` (OutputTarget::Files), in its output directory: the
// caller's own, else "intake-<pid>-<seq>-<ms>.out" and ".err". `pid` is this
// process's, `seq` never repeats in it, `ms` is the time since 1970. False
// when a name of the caller's is no plain file name or both are the same.
bool outputFileNames(const ProcessSpec &spec, std::int64_t pid, std::uint64_t seq, std::int64_t ms, OutputFileNames &out,
                     path::Style style = path::kNative);

// The pid in "intake-<pid>-<seq>-<ms>.out" or ".err", or 0 when `name` is
// not one or its pid is above INT32_MAX.
std::int64_t outputFileOwner(std::string_view name);

JL_COMPONENT_END
