//
//  YtDlpProcess.h
//  cloud_streamer
//
//  Runs yt-dlp processes to their end, with abort, timeout and quit
//

#pragma once

#include "cloud_streamer/YtDlpPlaces.h"
#include "common/Files.h"
#include "common/Process.h"
#include <atomic>
#include <mutex>

JL_COMPONENT_BEGIN(cloud_streamer)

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

class YtDlpRunner {
public:
    // The only reference to `processes`: quit drops it, which kills what still runs.
    YtDlpRunner(std::shared_ptr<Processes> processes, std::shared_ptr<Files> files, YtDlpPlaces places);

    // Any thread but main; blocks. An abort is seen within 100 ms. A process that
    // ignores being asked to end for 1 s is killed.
    YtDlpProcessResult run(const std::string& path, const std::vector<std::string>& arguments,
                           std::atomic<bool>* abort, double timeoutSeconds);

    // Main thread, at quit; returns at once. Ends every running process, and
    // nothing can be launched afterwards.
    void quit();

private:
    std::string launchErrorOf(const Error& error, const std::string& path) const;

    const std::shared_ptr<Files> m_files;
    const YtDlpPlaces m_places;
    std::mutex m_mutex;                      // held while one is launched: quit either sees it or stops the launch
    std::shared_ptr<Processes> m_processes;  // null once quitting
    std::vector<std::weak_ptr<RunningProcess>> m_running;
};

JL_COMPONENT_END
