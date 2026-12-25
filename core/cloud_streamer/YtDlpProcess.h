//
//  YtDlpProcess.h
//  foo_jl_cloud_streamer_mac
//
//  Runs one yt-dlp process to its end, with abort, timeout and quit.
//  Foundation only (no SDK), so the unit tests compile it standalone.
//

#pragma once

#include <atomic>
#include <string>
#include <vector>

namespace cloud_streamer {

struct YtDlpProcessResult {
    enum class End {
        Exited,        // ended by itself or by a signal of someone else's; exitStatus is set
        LaunchFailed,  // never ran; launchError says why
        Aborted,       // the abort flag was set
        TimedOut
    };
    End end = End::LaunchFailed;
    int exitStatus = -1;
    std::string output;       // stdout, "" when it isn't UTF-8; what came so far when stopped
    std::string errorOutput;  // stderr, the same
    std::string launchError;
};

// Any thread but main; blocks. An abort is seen within 100 ms. A process that
// ignores SIGTERM for 1 s is killed.
YtDlpProcessResult runYtDlpProcess(const std::string& path,
                                   const std::vector<std::string>& arguments,
                                   std::atomic<bool>* abort,
                                   double timeoutSeconds);

// Main thread, at quit; returns at once. Asks every running process to end,
// and nothing can be launched afterwards.
void terminateYtDlpProcessesForQuit();

} // namespace cloud_streamer
