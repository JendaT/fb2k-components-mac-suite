//
//  SearchPageShortcut.h
//  foo_simplaylist_mac
//
//  Cmd+Shift+F, "go to the search field" (unified-search design S37, H5): one NSEvent local key monitor for the app. It
//  takes the key in a window that holds a SimPlaylist panel or a jl_search element, whatever has the focus there, and
//  goes through SimPlaylistMenuSearch.h's steps: the window's visible jl_search field, its text selected; else the
//  shell is asked for its jl_search page (shared/jl_search_page.h) and the field tried again on the next run-loop
//  turn; else foobar2000's search command. In any other window the key passes on untouched.
//
//  Back to the results from a Browser panel (S43) asks the shell for the page the same way: runBackToResults.
//
//  No SDK in this header. Main thread only.
//

#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// Installs the monitor, once: later calls do nothing. From a panel's or a jl_search element's -loadView.
void installSearchPageShortcut();

// on_quit: the monitor goes, so no key reaches a panel or the shell from then on.
void stopSearchPageShortcut();

// Whether the shortcut is SimPlaylist's in that window: a SimPlaylist panel's view or a registered jl_search element's is
// in it.
bool searchPageShortcutOwns(NSWindow *_Nullable window);

// The steps in that window, from the first (the monitor's, and the probe's): YES when it focused a field at once, NO when
// it asked the shell and the rest waits for the next turn. Nothing for a nil window.
bool runSearchPageShortcut(NSWindow *_Nullable window);

// Backspace in a Browser panel of that window that is no jl_search's own (S43): the element there whose Show the Browser
// holds takes its results and the focus back, at once when the user can see it; on a hidden shell page, on the next turn,
// if the shell shows it when asked. Nothing with no such element, or for a nil window.
void runBackToResults(NSWindow *_Nullable window);

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
