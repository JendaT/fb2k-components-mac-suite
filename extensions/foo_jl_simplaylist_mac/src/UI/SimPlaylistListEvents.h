//
//  SimPlaylistListEvents.h
//  foo_simplaylist_mac
//
//  A list's keys and wheel as core takes them, and the end of a drag that promised files. SDK-free, as the view is.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistDragItem.h"
#include "Bridge.h"
#include "simplaylist/WheelRoute.h"
#include "../Core/CoreNames.h"

#include <optional>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// NSEventPhase, one phase at a time as a scroll event has it, as ListInput takes it.
inline WheelPhase wheelPhaseOf(NSEventPhase phase) {
    if (phase & NSEventPhaseMayBegin) return WheelPhase::MayBegin;
    if (phase & NSEventPhaseBegan) return WheelPhase::Began;
    if (phase & (NSEventPhaseChanged | NSEventPhaseStationary)) return WheelPhase::Changed;
    if (phase & NSEventPhaseEnded) return WheelPhase::Ended;
    if (phase & NSEventPhaseCancelled) return WheelPhase::Cancelled;
    return WheelPhase::None;
}

// AppKit's deltas are above 0 towards the start, a WheelInput's towards the end.
inline jl::WheelInput wheelInput(NSEvent *event) {
    return {.dx = -event.scrollingDeltaX, .dy = -event.scrollingDeltaY,
            .precise = static_cast<bool>(event.hasPreciseScrollingDeltas),
            .momentum = event.momentumPhase != NSEventPhaseNone,
            .modifiers = jl::modifiers(event.modifierFlags)};
}

// The key as ListInput takes it: a letter is the one without modifiers, as Option's and Control's type others, a dead key
// none, and Command's with a Cyrillic layout a Latin one. A line feed is no Return here.
inline std::optional<jl::KeyInput> listKey(NSEvent *event) {
    NSString *plain = event.charactersIgnoringModifiers;
    const unichar first = plain.length > 0 ? [plain characterAtIndex:0] : 0;
    if (first == '\n') return {};
    const bool named = first <= ' ' || first == NSDeleteCharacter || (first >= 0xF700 && first <= 0xF8FF);  // AppKit's function keys
    if (named) return jl::key(event);
    return jl::KeyInput{.key = jl::Key::Character, .text = jl::str(plain), .modifiers = jl::modifiers(event.modifierFlags),
                        .repeat = static_cast<bool>(event.isARepeat)};
}

// Command alone with [ (S52): the character, or where that key types something else, a Czech or German one's letter, the key
// at its place on a US keyboard. Never a key at that place that types another ASCII character, whose own shortcut it is.
inline bool isBrowserBackKey(NSEvent *event) {
    constexpr unsigned short kLeftBracket = 33;
    if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) != NSEventModifierFlagCommand) return false;
    NSString *plain = event.charactersIgnoringModifiers;
    if (plain.length > 0 && [plain characterAtIndex:0] < 0x80) return [plain characterAtIndex:0] == '[';
    return event.keyCode == kLeftBracket;
}

// As listKey, for a key before the menu bar gets it: Back's has its character (ListKeys), whatever it types.
inline std::optional<jl::KeyInput> shortcutKey(NSEvent *event) {
    if (!isBrowserBackKey(event)) return listKey(event);
    return jl::KeyInput{.key = jl::Key::Character, .text = "[", .modifiers = jl::ModPrimary, .repeat = static_cast<bool>(event.isARepeat)};
}

// Whether a mouse-down at this point would hit one of this app's windows, out of every app's, which the
// window server answers. So no volume comes into it, and the drag image doesn't count, as it lets the mouse through.
inline BOOL isOverThisAppsWindow(NSPoint screenPoint) {
    return [NSApp windowWithWindowNumber:[NSWindow windowNumberAtPoint:screenPoint belowWindowWithWindowNumber:0]] != nil;
}

// Goes round until dragPromiseRetractWait says it's time. Anything else on the pasteboard since is another
// drag's, and not ours to clear.
inline void retractDragPromisesAfterGrace(NSPasteboard *pasteboard, NSInteger written, SimPlaylistDragReads *reads, double endedAt) {
    if (pasteboard.changeCount != written) return;
    const double wait = dragPromiseRetractWait([NSProcessInfo processInfo].systemUptime, endedAt, reads.lastReadAt);
    if (wait <= 0) {
        [pasteboard clearContents];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        retractDragPromisesAfterGrace(pasteboard, written, reads, endedAt);
    });
}

// AppKit reads in every promise nobody has read before it posts its will-terminate, on main, so a quit
// would pay the stat a promise put off, and the resolver's wait, per track, with no flag or gate that could
// stop it. So they go once nobody can want them: at once if nothing was dropped, or if the drop was inside
// this app, as its views read what they want during the drop, and otherwise after the grace, which each read
// starts again, up to a limit. A quit before then still pays. A wrong "inside" costs a slow reader its URLs,
// so the session's end point and the cursor both have to say so: no real drag has shown which of them the end
// point is.
inline void retractDragPromises(NSDraggingSession *session, NSPoint endPoint, NSDragOperation operation, SimPlaylistDragReads *reads) {
    NSPasteboard *pasteboard = session.draggingPasteboard;
    const NSInteger written = pasteboard.changeCount;
    const bool noReaderLeft = operation == NSDragOperationNone ||
                              (isOverThisAppsWindow(endPoint) && isOverThisAppsWindow(session.draggingLocation));
    if (!noReaderLeft) {
        retractDragPromisesAfterGrace(pasteboard, written, reads, [NSProcessInfo processInfo].systemUptime);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (pasteboard.changeCount == written) [pasteboard clearContents];
    });
}

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
