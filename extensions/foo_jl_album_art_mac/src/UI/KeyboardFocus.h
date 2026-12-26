//
//  KeyboardFocus.h
//  foo_jl_album_art_mac
//
//  The panel's views take keyboard focus only from the keyboard (Tab, the
//  key-view loop), never from a click, which leaves the view that had focus
//  (the playlist) focused: Space, Up/Down and Return keep working there.
//

#pragma once

#import <AppKit/AppKit.h>

/// For acceptsFirstResponder: NSWindow asks that while the click is the current
/// event, before it moves focus.
static inline BOOL AlbumArtFocusIsFromKeyboard(void) {
    switch (NSApp.currentEvent.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseUp:
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDown:
        case NSEventTypeRightMouseUp:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeOtherMouseDown:
        case NSEventTypeOtherMouseUp:
        case NSEventTypeOtherMouseDragged:
        case NSEventTypePressure:
            return NO;
        default:
            return YES;
    }
}
