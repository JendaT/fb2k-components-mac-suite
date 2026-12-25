//
//  FinderOpenPlan.cpp
//  foo_simplaylist_mac
//

#include "FinderOpenPlan.h"

#include "ConfigDefaults.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

FinderOpenResult append(FinderOpenHost &host) {
    // Requires undo to restore previous content
    if (!host.undoAvailable()) {
        host.say("Finder-open override (append): no undo available, leaving replacement as-is");
        return {FinderOpenEnd::NoUndo};
    }
    // Respect the add lock (as every drop handler does) before mutating
    if (!host.replacedAllows(LockFilter::Add)) {
        host.say("Finder-open override (append): playlist is locked for add, leaving replacement as-is");
        return {FinderOpenEnd::Locked};
    }
    // The replacement is still in place if this fails (for example a locked
    // playlist), so appending would leave the tracks in it twice.
    if (!host.undo()) {
        host.say("Finder-open override (append): undo failed, leaving replacement as-is");
        return {FinderOpenEnd::UndoFailed};
    }
    host.appendToReplaced();
    return {FinderOpenEnd::Acted};
}

FinderOpenResult send(FinderOpenHost &host) {
    const bool undoAvailable = host.undoAvailable();
    // With no undo, only a clear takes the tracks out of the active playlist.
    // If its lock refuses that, adding to the target would leave them in both.
    // Checked before the target is looked up, which may create it.
    if (!undoAvailable && !host.replacedAllows(LockFilter::Remove)) {
        host.say("Finder-open override (send to playlist): no undo available and playlist is locked for removal, "
                 "leaving replacement as-is");
        return {FinderOpenEnd::Locked};
    }

    std::string name = host.targetName();
    if (name.empty()) name = simplaylist_config::kDefaultFinderOpenTargetPlaylist;

    // Find or create target playlist BEFORE touching the active playlist,
    // so a missing or add-locked target does not cost the restore.
    if (!host.openTarget(name)) {
        host.say("Finder-open override: could not find or create target playlist \"" + name + "\"");
        return {FinderOpenEnd::NoTarget};
    }
    // Respect the add lock (as every drop handler does) before mutating
    if (!host.targetAllows(LockFilter::Add)) {
        host.say("Finder-open override: target playlist \"" + name + "\" is locked for add, leaving replacement as-is");
        return {FinderOpenEnd::Locked, true};
    }

    // Restore active playlist's previous content if possible
    if (undoAvailable) {
        // On failure the replacement stays, so adding to the target
        // would leave the tracks in both playlists.
        if (!host.undo()) {
            host.say("Finder-open override (send to playlist): undo failed, leaving replacement as-is");
            return {FinderOpenEnd::UndoFailed};
        }
    } else {
        // No undo: clear the active playlist (user's previous content is lost).
        host.say("Finder-open override (send to playlist): no undo available, clearing active playlist");
        host.clear();
    }
    host.appendToTarget();
    return {undoAvailable ? FinderOpenEnd::Acted : FinderOpenEnd::Cleared};
}

}  // namespace

FinderOpenResult applyFinderOpenOverride(FinderOpenHost &host, int64_t behavior) {
    // The event is a turn of main old and undo history is about to be spent. Go on only if the replacement is still there,
    // or an edit or a second replacement of the same size would be what gets undone.
    if (!host.replacementInPlace()) {
        host.say("Finder-open override: the playlist changed before the override could run, leaving it as-is");
        return {FinderOpenEnd::Changed};
    }
    if (behavior == 1) return append(host);
    if (behavior == 2) return send(host);
    return {};
}

JL_COMPONENT_END
