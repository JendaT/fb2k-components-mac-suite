//
//  ScrobbleQueueFile.h
//  foo_jl_scrobble_mac
//
//  A service's queue of unsent plays on disk, in the format of all releases: an
//  NSKeyedArchiver archive of an array of ScrobbleTrack
//

#pragma once

#import <Foundation/Foundation.h>

#include "scrobble/QueueStore.h"

NS_ASSUME_NONNULL_BEGIN

class JL_HIDDEN ScrobbleQueueFile final : public jl::scrobble::QueueFile {
public:
    explicit ScrobbleQueueFile(NSString *path) : _path([path copy]) {}

    /// `name`.plist in foobar2000's folder, which is made if it isn't there
    static NSString *pathOf(NSString *name);

    /// Deletes a file that can't be read
    std::optional<std::vector<jl::scrobble::Track>> load() override;
    void save(const std::vector<jl::scrobble::Track> &pending) override;

private:
    NSString *_path;
};

NS_ASSUME_NONNULL_END
