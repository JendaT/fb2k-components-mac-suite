//
//  ArtStorePlatform.h
//  foo_simplaylist_mac
//
//  The Mac under core/simplaylist/ArtStore.h.
//

#pragma once

#import <Foundation/Foundation.h>

#include "Services.h"
#include "simplaylist/ArtStore.h"
#include "CoreNames.h"

#include <unistd.h>

namespace simplaylist::art {

// A profile is in Time Machine, and the store stays out of that.
inline JL_HIDDEN ArtStore::Platform artStorePlatform(std::shared_ptr<jl::Log> log) {
    const auto excludeFromBackups = [](const std::string &directory) {
        NSURL *url = [NSURL fileURLWithPath:@(directory.c_str()) isDirectory:YES];
        [url setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    };
    return {jl::makeFiles(), jl::makeExecutor(), jl::makeClock(), std::move(log), (uint64_t)getpid(), excludeFromBackups};
}

}  // namespace simplaylist::art
