//
//  SDKGuard.h
//  foo_simplaylist_mac
//
//  core/simplaylist/fb2k/SDKGuard.h for blocks, and for what goes to a dispatch queue: AppKit's and libdispatch's frames
//  are not exception-transparent. HostServices.mm has the catch of an NSException.
//
//  A C++ object captured in a block is const inside it. Anything the block writes
//  needs __block.
//

#pragma once

#include "../fb2k_sdk.h"
#include "simplaylist/fb2k/SDKGuard.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

// Logs and swallows NSException and C++ exceptions. Returns false if one was caught.
inline bool runGuarded(const char *what, void (NS_NOESCAPE ^block)(void)) {
    return jl::simplaylist::runGuarded(what, [&] { block(); });
}

// dispatch_async with the guard around the block. what must outlive the block: pass
// a string literal.
inline void dispatchAsyncGuarded(dispatch_queue_t queue, const char *what, dispatch_block_t block) {
    dispatch_async(queue, ^{
        runGuarded(what, block);
    });
}

}  // namespace simplaylist
