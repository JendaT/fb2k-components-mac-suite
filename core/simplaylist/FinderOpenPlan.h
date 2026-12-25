//
//  FinderOpenPlan.h
//  foo_simplaylist_mac
//
//  What the preference makes of the host replacing the active playlist when files are opened from outside
//  (FinderOpenDetector.h recognises that):
//    0 = default: do nothing, leave the replacement as-is.
//    1 = append to current: undo the replacement (restoring previous content) and
//        append the imported items to the end of the active playlist.
//    2 = send to named playlist: undo the replacement and add the imported items
//        to a configured target playlist (created on demand).
//  Every check comes before the first change it guards, so that no way out leaves the tracks in two playlists or in none.
//
//  Unit tested in tests/FinderOpenPlanTests.cpp.
//

#pragma once

#include "PlaylistActionPlan.h"

#include <cstdint>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// The replaced playlist and the target, as the plan asks for them.
class FinderOpenHost {
public:
    virtual ~FinderOpenHost() = default;
    // Whether the replaced playlist is still the active one and holds just what was added.
    virtual bool replacementInPlace() = 0;
    virtual bool undoAvailable() = 0;
    virtual bool replacedAllows(LockFilter filter) = 0;
    virtual bool undo() = 0;  // the replaced playlist's content before the replacement; false if it stays
    virtual void clear() = 0;
    virtual void appendToReplaced() = 0;

    virtual std::string targetName() = 0;
    virtual bool openTarget(const std::string &name) = 0;  // finds it or makes it
    virtual bool targetAllows(LockFilter filter) = 0;
    virtual void appendToTarget() = 0;

    virtual void say(const std::string &text) = 0;
};

// How it ended. The numbers are the probe's record.
enum class FinderOpenEnd {
    None = 0,        // a preference that asks for nothing
    Acted = 1,       // undone, and the tracks added at the end of the active playlist or the target
    Changed = 2,     // by then the playlist wasn't active, was gone or held other tracks: left as it is
    NoUndo = 3,      // append with no undo point: the replacement left as it is
    Locked = 4,      // a lock refused it: add on the active playlist or the target, or remove with no undo point
    UndoFailed = 5,  // the undo said no: the replacement left as it is
    NoTarget = 6,    // send: the target playlist couldn't be found or made
    Cleared = 7,     // send with no undo point: the active playlist cleared, the tracks added to the target
    Failed = 8,      // it threw
};
struct FinderOpenResult {
    FinderOpenEnd end = FinderOpenEnd::None;
    bool targetLocked = false;  // Locked: by the target's lock
};

FinderOpenResult applyFinderOpenOverride(FinderOpenHost &host, int64_t behavior);

JL_COMPONENT_END
