//
//  TraktorHost.h
//  foo_plorg
//
//  What TraktorRemote needs of the computer besides its files. Any thread, but
//  for watching and number().
//

#pragma once

#include "plorg/MirrorController.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct TraktorHost {
    virtual ~TraktorHost() = default;

    // Main thread. The calls come on it too: Traktor was opened or closed,
    // maybe; a disk was connected.
    virtual void startWatching(std::function<void()> traktorChanged, std::function<void()> diskConnected) = 0;
    virtual void stopWatching() = 0;
    virtual std::string number(size_t n) = 0;  // in the user's format

    // Asks the system now: when Traktor was opened, in seconds since 1970, 0 if
    // that is unknown. Nothing: it isn't running. If the system can't tell, it
    // counts as running, since then nothing may be written.
    virtual std::optional<int64_t> traktorOpenedAt() = 0;

    // The start disk, and all disks as MirrorHost gives them. But their names
    // are those that Traktor writes as VOLUME in its collection: they are
    // compared with it and written into it. On the Mac that is the name people
    // see; elsewhere it may not be.
    virtual std::string bootVolume() = 0;
    virtual std::vector<MirrorVolume> volumes() = 0;
    virtual std::string linkTarget(const std::string &folder) = 0;  // as MirrorHost's
    virtual bool acceptsXml(std::string_view xml) = 0;  // the system's parser reads it to its end
    virtual void pause(Millis time) = 0;              // of a worker thread
};

JL_COMPONENT_END
