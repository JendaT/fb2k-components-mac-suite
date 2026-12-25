//
//  YtDlpProcess.cpp
//  cloud_streamer
//
//  Runs yt-dlp processes to their end, with abort, timeout and quit
//

#include "cloud_streamer/YtDlpProcess.h"
#include "cloud_streamer/Arrival.h"
#include "cloud_streamer/TextRules.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

constexpr Millis kPoll{100};
constexpr Millis kGrace{1000};
constexpr Millis kStopTime{2000};  // for a stopped process to be gone

std::string textIn(const std::string& output) { return untilNul(text::decodeLikeNSString(output).value_or("")); }

} // anonymous namespace

YtDlpRunner::YtDlpRunner(std::shared_ptr<Processes> processes, std::shared_ptr<Files> files, YtDlpPlaces places)
    : m_files(std::move(files)), m_places(std::move(places)), m_processes(std::move(processes)) {}

// As the Mac words it. A script whose interpreter is missing gives NotFound too, so the error alone doesn't say which
// file it is about.
std::string YtDlpRunner::launchErrorOf(const Error& error, const std::string& path) const {
    const auto info = m_files->stat(path);
    const bool isFolder = info && info.value().type == FileInfo::Type::Folder;
    if (!isFolder && !m_files->isExecutable(path)) {
        return "The file “" + std::string(path::fileName(path, m_places.style)) + "” doesn’t exist.";
    }
    std::string reason = error.message;
    if (reason.starts_with(path + ": ")) reason.erase(0, path.size() + 2);
    return "The operation couldn’t be completed. " + reason;
}

YtDlpProcessResult YtDlpRunner::run(const std::string& path, const std::vector<std::string>& arguments,
                                    std::atomic<bool>* abort, double timeoutSeconds) {
    using End = YtDlpProcessResult::End;
    YtDlpProcessResult result;

    if (path.empty() || !text::isValidUtf8(path) || !std::all_of(arguments.begin(), arguments.end(), text::isValidUtf8)) {
        result.launchError = "The path or an argument is not valid text";
        return result;
    }

    ProcessSpec spec;
    spec.program = path;
    for (const std::string& argument : arguments) spec.arguments.push_back(untilNul(argument));
    spec.environment = {{"PATH", searchPathFor(m_places, path)}};
    spec.timeLimit = Millis(std::max<std::int64_t>(1, std::llround(timeoutSeconds * 1000)));  // 0 would be none
    spec.killAfter = kGrace;

    const auto answer = std::make_shared<Arrival<ProcessResult>>();
    std::shared_ptr<RunningProcess> process;
    {
        const std::lock_guard lock(m_mutex);
        if (!m_processes) {
            result.launchError = "foobar2000 is quitting";
            return result;
        }
        auto started = m_processes->start(std::move(spec), [answer](ProcessResult r) { answer->bring(std::move(r)); });
        if (!started) {
            result.launchError = launchErrorOf(started.error(), path);
            return result;
        }
        process = started.value();
        std::erase_if(m_running, [](const auto& running) { return running.expired(); });
        m_running.push_back(process);
    }

    bool aborted = false;
    while (true) {
        if (abort && abort->load()) {
            aborted = true;
            process->terminateTree();
            if (!answer->wait(kStopTime)) {
                result.end = End::Aborted;
                return result;
            }
            break;
        }
        if (answer->wait(kPoll)) break;
    }

    const ProcessResult ended = answer->take();
    result.end = aborted ? End::Aborted : ended.timedOut ? End::TimedOut : End::Exited;
    if (result.end == End::Exited) result.exitStatus = ended.exitCode;
    result.output = textIn(ended.output);
    result.errorOutput = textIn(ended.errors);
    return result;
}

void YtDlpRunner::quit() {
    std::shared_ptr<Processes> last;
    const std::lock_guard lock(m_mutex);
    last = std::exchange(m_processes, nullptr);
    for (const auto& running : m_running) {
        if (const auto process = running.lock()) process->terminateTree();
    }
    m_running.clear();
}

JL_COMPONENT_END
