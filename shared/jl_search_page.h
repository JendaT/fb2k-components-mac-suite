//
//  jl_search_page.h
//  JL components, shared
//
//  Cmd+Shift+F's request to the shell (unified-search design S37, H5). SimPlaylist's shortcut focuses the window's
//  jl_search field when one is showing. With none, it posts this notification on [NSNotificationCenter defaultCenter],
//  the object the window the key was pressed in, and tries again on the next run-loop turn; if there is still none it
//  runs foobar2000's search command.
//
//  The shell answers it by showing its page with a jl_search element in that window, at once, on the main thread. A
//  shell with no such page does nothing. No reply, no user info.
//
//  A plain constant: no SDK, no Foundation; usable from C++ and Objective-C++ (@(kJLSearchPageRequest)).
//

#pragma once

inline constexpr char kJLSearchPageRequest[] = "JLSearchPageRequest";
