//
//  ShortcutHints.h
//  Watches ⌘ for a view: after it has been held alone for half a second, `changed(YES)`
//  fires so the owner can show its shortcut hints; `changed(NO)` fires when they must go.
//
//  Header-only, inline C++ functions: no Objective-C classes and no global state, because
//  several components include this in one process. Events are only observed (the local
//  monitor always returns the event untouched), so no shortcut is swallowed or delayed.
//
//  Usage (owner is the view that shows the hints):
//    id token = jl_install_shortcut_hints(self, ^(BOOL visible) { ... });   // main thread
//    jl_refresh_shortcut_hints(token);     // owner hid / unhid, or moved
//    jl_interrupt_shortcut_hints(token);   // a key the owner's own code swallowed
//    jl_remove_shortcut_hints(token);      // before the view goes away
//
//  jl_interrupt_shortcut_hints also posts a process-wide notification ("jl.shortcutHints.interrupt")
//  that every watcher treats as an interrupt, so a key one component swallowed hides all hints.
//
//  `visible` is YES only while ⌘ is held alone for 0.5 s or more, the owner's window is
//  key, the app is active, and the owner is not hidden. It never stays YES after any of
//  those stop being true.
//
#pragma once

#import <AppKit/AppKit.h>
#include <memory>
#include "ShortcutHintCore.h"

// Everything below is hidden from the component's exports in every build configuration
// (not only by the Release settings), so two components cannot clash in one process.
#pragma GCC visibility push(hidden)

namespace jlhints {

// Posted by jl_interrupt_shortcut_hints; observed (never re-posted) by every watcher.
inline NSNotificationName interruptNotificationName() { return @"jl.shortcutHints.interrupt"; }

struct State {
    Gate gate;
    __weak NSView *owner = nil;
    void (^changed)(BOOL) = nil;
    BOOL shown = NO;
    BOOL dead = NO;

    static double now() { return [NSProcessInfo processInfo].systemUptime; }

    BOOL wanted() const {
        // The cheap gate check first: most calls (every key press) end here.
        if (dead || !gate.visible(now())) return NO;
        NSView *view = owner;
        NSWindow *window = view.window;
        return view && window && window.isKeyWindow && NSApp.isActive &&
               !view.isHiddenOrHasHiddenAncestor;
    }

    // Tells the owner only when the answer changed.
    void evaluate() {
        if (dead) return;
        BOOL want = wanted();
        if (want == shown) return;
        shown = want;
        if (changed) changed(want);
    }

    // Reads the real modifiers: ⌘ already held when we start looking (⌘-Tab into the
    // app, ⌘` to this window) is never a "press", so it needs a release first.
    void resync() {
        gate.reset();
        NSEventModifierFlags f = NSEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        BOOL command = (f & NSEventModifierFlagCommand) != 0;
        BOOL others = (f & (NSEventModifierFlagOption | NSEventModifierFlagControl |
                            NSEventModifierFlagShift | NSEventModifierFlagFunction)) != 0;
        if (command || others) {
            gate.modifiersChanged(command, others, now());
            gate.interrupted();
        }
    }

    void interrupt() {
        gate.interrupted();
        evaluate();
    }
};

} // namespace jlhints

// The token is a dictionary holding the watchers and a refresh block. Treat it as opaque.
inline id jl_install_shortcut_hints(NSView *owner, void (^changed)(BOOL visible)) {
    if (!owner) return nil;
    auto state = std::make_shared<jlhints::State>();
    state->owner = owner;
    state->changed = [changed copy];
    state->resync();

    NSMutableArray *observers = [NSMutableArray array];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    std::weak_ptr<jlhints::State> weak = state;

    auto onNotification = [weak](BOOL interrupt, BOOL resync) {
        return ^(NSNotification *) {
            auto s = weak.lock();
            if (!s) return;
            if (interrupt) s->gate.interrupted();
            if (resync) s->resync();
            s->evaluate();
        };
    };
    // A menu being tracked swallows the key events, so ⌘ may be released inside it:
    // hide at the start, read the real modifiers at the end.
    [observers addObject:[center addObserverForName:NSMenuDidBeginTrackingNotification object:nil queue:nil
                                         usingBlock:onNotification(YES, NO)]];
    [observers addObject:[center addObserverForName:NSMenuDidEndTrackingNotification object:nil queue:nil
                                         usingBlock:onNotification(NO, YES)]];
    // A key some other component's code consumed: hide, like our own interrupt (which does not post again).
    [observers addObject:[center addObserverForName:jlhints::interruptNotificationName() object:nil queue:nil
                                         usingBlock:onNotification(YES, NO)]];
    // Focus lost: hide now; ⌘ may be released elsewhere, so look again when focus returns.
    for (NSNotificationName name : { NSApplicationDidResignActiveNotification,
                                     NSWindowDidResignKeyNotification,
                                     NSWindowWillCloseNotification,
                                     NSWindowDidMiniaturizeNotification }) {
        [observers addObject:[center addObserverForName:name object:nil queue:nil
                                             usingBlock:onNotification(YES, NO)]];
    }
    for (NSNotificationName name : { NSApplicationDidBecomeActiveNotification,
                                     NSWindowDidBecomeKeyNotification }) {
        [observers addObject:[center addObserverForName:name object:nil queue:nil
                                             usingBlock:onNotification(NO, YES)]];
    }

    NSEventMask mask = NSEventMaskFlagsChanged | NSEventMaskKeyDown |
                       NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask
                                                       handler:^NSEvent *(NSEvent *event) {
        auto s = weak.lock();
        if (!s) return event;
        if (event.type == NSEventTypeFlagsChanged) {
            NSEventModifierFlags f = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
            BOOL command = (f & NSEventModifierFlagCommand) != 0;
            BOOL others = (f & (NSEventModifierFlagOption | NSEventModifierFlagControl |
                                NSEventModifierFlagShift | NSEventModifierFlagFunction)) != 0;
            s->gate.modifiersChanged(command, others, s->now());
            s->evaluate();
            if (s->gate.waiting(s->now())) {
                // Nothing else wakes us at the half-second mark.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)((jlhints::Gate::kDelay + 0.02) * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    if (auto again = weak.lock()) again->evaluate();
                });
            }
        } else {
            s->interrupt();       // key or click: the hints go until ⌘ is released
        }
        return event;             // never swallowed, never delayed
    }];

    NSMutableDictionary *token = [NSMutableDictionary dictionary];
    token[@"observers"] = observers;
    if (monitor) token[@"monitor"] = monitor;
    // Holds the state for as long as the token lives.
    token[@"refresh"] = [^{ state->evaluate(); } copy];
    token[@"interrupt"] = [^{ state->interrupt(); } copy];
    token[@"stop"] = [^{ state->dead = YES; state->changed = nil; } copy];
    return token;
}

// Owner hid, unhid or moved: re-check right now.
inline void jl_refresh_shortcut_hints(id token) {
    void (^block)(void) = ((NSDictionary *)token)[@"refresh"];
    if (block) block();
}

// A key the owner's own code consumed before this watcher could see it.
inline void jl_interrupt_shortcut_hints(id token) {
    void (^block)(void) = ((NSDictionary *)token)[@"interrupt"];
    if (block) block();
    // Every other watcher in the process (other components, other views) hides too.
    [NSNotificationCenter.defaultCenter postNotificationName:jlhints::interruptNotificationName() object:nil];
}

inline void jl_remove_shortcut_hints(id token) {
    NSDictionary *dict = token;
    if (![dict isKindOfClass:[NSDictionary class]]) return;
    void (^stop)(void) = dict[@"stop"];
    if (stop) stop();
    id monitor = dict[@"monitor"];
    if (monitor) [NSEvent removeMonitor:monitor];
    for (id o in (NSArray *)dict[@"observers"]) [NSNotificationCenter.defaultCenter removeObserver:o];
}

#pragma GCC visibility pop
