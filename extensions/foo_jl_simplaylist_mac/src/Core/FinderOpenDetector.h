//
//  FinderOpenDetector.h
//  foo_simplaylist_mac
//
//  Recognises the host replacing a playlist from outside: a clear to zero
//  items, then an add at base 0 on the same playlist. Pure C++, unit tested in
//  Tests/FinderOpenDetectorTests.cpp.
//
//  Undo and redo raise those same events, whatever edit they undo, so redo
//  availability rules them out: an undo leaves redo available after it, and a
//  redo had it available before. A replacement read as an undo is the safe way
//  to be wrong, as it only keeps the host's replacement. See docs/DEVLOG.md.
//
//  Not thread safe. The caller feeds it from playlist callbacks and main-queue
//  blocks, all on the main thread.
//

#pragma once

#include <cstddef>

namespace simplaylist {

class FinderOpenDetector {
public:
    // A playlist is about to be emptied, with this redo state before the change.
    void noteRemoving(size_t playlist, bool redoAvailable) {
        removingNoted_ = true;
        removingPlaylist_ = playlist;
        removingRedo_ = redoAvailable;
    }

    // A playlist was emptied. Ignored while suppressed, so the override's own
    // restore or clear can't start a new detection. Without a note for this
    // playlist the redo state before is unknown, which counts as available.
    void noteCleared(size_t playlist) {
        const bool noted = removingNoted_ && removingPlaylist_ == playlist;
        removingNoted_ = false;
        if (suppressed_) return;
        armed_ = true;
        playlist_ = playlist;
        redoBefore_ = !noted || removingRedo_;
    }

    // Items were added, with this redo state after the change. True once, for a
    // non-empty add at base 0 on the cleared playlist, with redo unavailable both
    // before and after. Any add on that playlist uses up the clear; an add on
    // another playlist is unrelated and leaves it armed.
    bool noteAdded(size_t playlist, size_t base, size_t count, bool redoAvailable) {
        if (!armed_ || playlist != playlist_) return false;
        armed_ = false;
        return !suppressed_ && base == 0 && count > 0 && !redoBefore_ && !redoAvailable;
    }

    // Forget a clear whose add didn't follow in time.
    void disarm() { armed_ = false; }

    void setSuppressed(bool suppressed) { suppressed_ = suppressed; }

private:
    bool armed_ = false;
    bool suppressed_ = false;
    size_t playlist_ = 0;
    bool redoBefore_ = true;
    bool removingNoted_ = false;
    size_t removingPlaylist_ = 0;
    bool removingRedo_ = true;
};

}  // namespace simplaylist
