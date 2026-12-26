//
//  IntakeActivityHub.h
//  foo_jl_intake
//
//  The setup flow's two hooks into the session's activity model
//  (core's IntakeActivityHub, fb2k/IntakeStatusProvider). Main thread.
//

#pragma once

#include "../Core/IntakeNames.h"
#include "intake/fb2k/IntakeStatusProvider.h"

namespace intake JL_HIDDEN {

inline void activityBegin(const std::string &key, ActivityKind kind, size_t count, const std::string &firstLabel) {
    activityHub().begin(key, kind, count, firstLabel);
}

inline void activityEnd(const std::string &key, const ActivityResult &result,
                        std::optional<size_t> count = std::nullopt) {
    activityHub().end(key, result, count);
}

} // namespace intake
