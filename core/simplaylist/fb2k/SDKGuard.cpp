//
//  SDKGuard.cpp
//  foo_simplaylist_mac
//

#include "SDKGuard.h"

#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(simplaylist)

bool runGuarded(const char *what, const std::function<void()> &body) noexcept {
    bool aborted = false;
    const bool finished = jl::fb2kx::guarded((std::string("[SimPlaylist] ") + what + " failed").c_str(), [&] {
        try {
            body();
        } catch (const exception_aborted &e) {
            // guarded says nothing of an abort. Here none is asked for, so it's a failure like any other.
            aborted = true;
            FB2K_console_formatter() << "[SimPlaylist] " << what << " failed: " << e.what();
        }
    });
    return finished && !aborted;
}

JL_COMPONENT_END
