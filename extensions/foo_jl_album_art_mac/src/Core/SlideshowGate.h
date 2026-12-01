//
//  SlideshowGate.h
//  foo_jl_album_art_mac
//
//  When the Hero view's slideshow timer may run. Every input must allow it:
//  - enabled: the Slideshow setting is on;
//  - imageCount >= 2: there is something to step to;
//  - inWindow, and not hidden (hiddenOrHasHiddenAncestor: a JL Shell page
//    switch or an overlay hides the page);
//  - windowVisible: the window isn't fully occluded or minimised;
//  - the pointer isn't over the cover (the reader is looking at it);
//  - the footer is idle (no remote search on screen);
//  - no menu is open, and no sheet (the lightbox) is attached.
//  The view re-evaluates whenever one of them changes, starts the timer with
//  the full interval when the gate opens, and stops it when it closes.
//
//  Pure C++17. Tested by Tests/SlideshowGateTests.mm (the full truth table).
//

#pragma once

#include <cstddef>

namespace albumart_hero {

struct SlideshowInputs {
    bool enabled = false;
    size_t imageCount = 0;
    bool inWindow = false;
    bool hidden = false;
    bool windowVisible = false;
    bool pointerOverCover = false;
    bool footerIdle = true;
    bool menuOpen = false;
    bool sheetAttached = false;
};

inline bool slideshowShouldRun(const SlideshowInputs& in) {
    return in.enabled && in.imageCount >= 2 && in.inWindow && !in.hidden && in.windowVisible &&
           !in.pointerOverCover && in.footerIdle && !in.menuOpen && !in.sheetAttached;
}

}  // namespace albumart_hero
