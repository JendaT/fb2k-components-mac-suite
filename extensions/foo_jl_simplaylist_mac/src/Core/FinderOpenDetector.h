//
//  FinderOpenDetector.h
//  foo_simplaylist_mac
//
//  Recognises the host replacing a playlist from outside: a clear to zero
//  items, then an add at base 0 on the same playlist. Pure C++, unit tested in
//  Tests/FinderOpenDetectorTests.cpp.
//
//  Not thread safe. The caller feeds it from playlist callbacks and main-queue
//  blocks, all on the main thread.
//

#pragma once

#include <cstddef>

namespace simplaylist {

class FinderOpenDetector {
public:
    // A playlist was emptied. Ignored while suppressed, so the override's own
    // restore or clear can't start a new detection.
    void noteCleared(size_t playlist) {
        if (suppressed_) return;
        armed_ = true;
        playlist_ = playlist;
    }

    // Items were added. True once, for a non-empty add at base 0 on the cleared
    // playlist. Any add on that playlist uses up the clear; an add on another
    // playlist is unrelated and leaves it armed.
    bool noteAdded(size_t playlist, size_t base, size_t count) {
        if (!armed_ || playlist != playlist_) return false;
        armed_ = false;
        return !suppressed_ && base == 0 && count > 0;
    }

    // Forget a clear whose add didn't follow in time.
    void disarm() { armed_ = false; }

    void setSuppressed(bool suppressed) { suppressed_ = suppressed; }

private:
    bool armed_ = false;
    bool suppressed_ = false;
    size_t playlist_ = 0;
};

}  // namespace simplaylist
