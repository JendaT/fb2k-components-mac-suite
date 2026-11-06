//
//  SDKGuard.h
//  foo_simplaylist_mac
//
//  One exception guard for entry points that reach the SDK.
//
//  SDK failures surface as C++ exceptions, which @catch (NSException *) cannot
//  intercept, so both handler kinds are needed. AppKit's and libdispatch's frames
//  are not exception-transparent: an exception escaping into them terminates the
//  host.
//
//  A C++ object captured in a block is const inside it. Anything the block writes
//  needs __block.
//

#pragma once

#include "../fb2k_sdk.h"

#include <exception>

namespace simplaylist {

// Logs and swallows NSException and C++ exceptions. Returns false if one was caught.
inline bool runGuarded(const char *what, void (NS_NOESCAPE ^block)(void)) {
    try {
    @try {
        block();
        return true;
    } @catch (NSException *exception) {
        FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: "
                                 << (exception.reason.UTF8String ?: "unknown");
    }
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: unknown exception";
    }
    return false;
}

// dispatch_async with the guard around the block. what must outlive the block: pass
// a string literal.
inline void dispatchAsyncGuarded(dispatch_queue_t queue, const char *what, dispatch_block_t block) {
    dispatch_async(queue, ^{
        runGuarded(what, block);
    });
}

}  // namespace simplaylist
