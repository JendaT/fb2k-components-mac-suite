#pragma once

//
// jl_dependency_restart.h - quits foobar2000 and opens it again, for the
// flows that install a component. Include after the foobar2000 SDK.
//

#import <Cocoa/Cocoa.h>

#include <spawn.h>
#include <string>
#include <unistd.h>

// foobar2000's own restart command where the host has one; else a detached
// shell that waits (two minutes at most) for this process to end and opens
// the app again. The app's path is the shell's $0, never part of the script.
// NO when neither could be started (foobar2000 keeps running).
static inline BOOL JLRestartFoobar(void) {
    if (standard_commands::main_restart()) return YES;
    const std::string script = "i=0; while /bin/kill -0 " + std::to_string(getpid()) +
                               " 2>/dev/null; do i=$((i+1)); [ $i -gt 600 ] && exit 0; /bin/sleep 0.2; done; "
                               "/usr/bin/open \"$0\"";
    const std::string appPath = [NSBundle mainBundle].bundlePath.UTF8String ?: "";
    char *argv[] = { const_cast<char *>("/bin/sh"), const_cast<char *>("-c"), const_cast<char *>(script.c_str()),
                     const_cast<char *>(appPath.c_str()), nullptr };
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    // Its own session, and none of this process's open files
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT);
    pid_t child = 0;
    const int spawned = posix_spawn(&child, "/bin/sh", nullptr, &attr, argv, nullptr);
    posix_spawnattr_destroy(&attr);
    if (spawned != 0) return NO;
    if (!standard_commands::main_exit()) [NSApp terminate:nil];
    return YES;
}
