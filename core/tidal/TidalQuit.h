//
//  TidalQuit.h
//
//  Process-wide "foobar2000 is quitting" flag. Header-only and SDK-free.
//  TidalInit::on_quit sets it first; every main-queue hop of the search and
//  resolve services checks it and drops its delivery, so no completion lands
//  in a component that is being torn down.
//

#pragma once

#include "common/Base.h"
#include <atomic>

JL_COMPONENT_BEGIN(tidal)

inline std::atomic<bool> &quittingFlag() {
    static std::atomic<bool> flag{false};
    return flag;
}

inline bool isQuitting() {
    return quittingFlag().load();
}

inline void setQuitting() {
    quittingFlag().store(true);
}

JL_COMPONENT_END
