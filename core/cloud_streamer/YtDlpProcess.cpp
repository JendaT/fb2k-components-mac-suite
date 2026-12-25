//
//  YtDlpProcess.mm
//  foo_jl_cloud_streamer_mac
//
//  Runs one yt-dlp process to its end, with abort, timeout and quit
//

#import <Foundation/Foundation.h>
#include "YtDlpProcess.h"
#include <algorithm>
#include <chrono>
#include <dispatch/dispatch.h>
#include <memory>
#include <mutex>
#include <set>
#include <signal.h>

namespace cloud_streamer {

namespace {

struct ProcessTable {
    std::mutex mutex;
    std::set<pid_t> pids;
    bool quitting = false;
};

// Never destroyed: a worker may still be unwinding when static destructors run.
ProcessTable& processTable() {
    static ProcessTable* table = new ProcessTable;
    return *table;
}

// Shared by the two pipe handlers and the waiting thread. A handler that is
// still running when the wait gives up keeps it alive.
struct PipeState {
    std::mutex mutex;
    NSMutableData* data[2] = {[NSMutableData data], [NSMutableData data]};
    bool ended[2] = {false, false};
    dispatch_semaphore_t allRead = dispatch_semaphore_create(0);
};

void readPipe(NSFileHandle* handle, std::shared_ptr<PipeState> state, int index) {
    handle.readabilityHandler = ^(NSFileHandle* readable) {
        NSData* chunk = readable.availableData;
        if (chunk.length == 0) readable.readabilityHandler = nil;  // end of file

        std::lock_guard<std::mutex> lock(state->mutex);
        if (chunk.length > 0) {
            [state->data[index] appendData:chunk];
        } else if (!state->ended[index]) {
            state->ended[index] = true;
            if (state->ended[0] && state->ended[1]) dispatch_semaphore_signal(state->allRead);
        }
    };
}

std::string textOf(NSData* data) {
    NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    const char* utf8 = text.UTF8String;
    return utf8 ? std::string(utf8) : std::string();
}

// yt-dlp looks for its JavaScript runtime (deno), which YouTube needs, in PATH,
// and an app opened from Finder has no package manager's folder there. Added at
// the end, so they never hide a system tool.
NSDictionary<NSString*, NSString*>* environmentFor(NSString* toolPath) {
    NSMutableDictionary<NSString*, NSString*>* environment = [NSProcessInfo.processInfo.environment mutableCopy];
    NSString* path = environment[@"PATH"].length > 0 ? environment[@"PATH"] : @"/usr/bin:/bin:/usr/sbin:/sbin";
    NSMutableOrderedSet<NSString*>* folders =
        [NSMutableOrderedSet orderedSetWithArray:[path componentsSeparatedByString:@":"]];
    [folders addObjectsFromArray:@[
        toolPath.stringByDeletingLastPathComponent, @"/opt/homebrew/bin", @"/usr/local/bin", @"/opt/local/bin"
    ]];
    environment[@"PATH"] = [folders.array componentsJoinedByString:@":"];
    return environment;
}

bool waitFor(dispatch_semaphore_t semaphore, double seconds) {
    int64_t nanoseconds = (int64_t)(std::max(0.0, seconds) * NSEC_PER_SEC);
    return dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, nanoseconds)) == 0;
}

} // anonymous namespace

YtDlpProcessResult runYtDlpProcess(const std::string& path,
                                   const std::vector<std::string>& arguments,
                                   std::atomic<bool>* abort,
                                   double timeoutSeconds) {
    @autoreleasepool {
        using End = YtDlpProcessResult::End;
        YtDlpProcessResult result;

        NSString* nsPath = [NSString stringWithUTF8String:path.c_str()];
        NSMutableArray<NSString*>* nsArguments = [NSMutableArray arrayWithCapacity:arguments.size()];
        for (const auto& argument : arguments) {
            NSString* nsArgument = [NSString stringWithUTF8String:argument.c_str()];
            if (nsArgument) [nsArguments addObject:nsArgument];
        }
        if (nsPath.length == 0 || nsArguments.count != arguments.size()) {
            result.launchError = "The path or an argument is not valid text";
            return result;
        }

        NSTask* task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:nsPath];
        task.arguments = nsArguments;
        task.environment = environmentFor(nsPath);

        NSPipe* outputPipe = [NSPipe pipe];
        NSPipe* errorPipe = [NSPipe pipe];
        task.standardOutput = outputPipe;
        task.standardError = errorPipe;

        // Set before launch, so a process that ends at once is never missed.
        dispatch_semaphore_t ended = dispatch_semaphore_create(0);
        task.terminationHandler = ^(NSTask* finished) {
            {
                ProcessTable& table = processTable();
                std::lock_guard<std::mutex> lock(table.mutex);
                table.pids.erase(finished.processIdentifier);
            }
            dispatch_semaphore_signal(ended);
        };

        // Both pipes are read while the process runs: it blocks once one is full.
        auto pipes = std::make_shared<PipeState>();
        NSFileHandle* outputHandle = outputPipe.fileHandleForReading;
        NSFileHandle* errorHandle = errorPipe.fileHandleForReading;
        readPipe(outputHandle, pipes, 0);
        readPipe(errorHandle, pipes, 1);
        auto stopReading = [&] {
            outputHandle.readabilityHandler = nil;
            errorHandle.readabilityHandler = nil;
        };

        {
            // Launch and insert under the lock: quit either sees the pid or
            // stops the launch, and the termination handler can't erase first.
            ProcessTable& table = processTable();
            std::lock_guard<std::mutex> lock(table.mutex);
            NSError* error = nil;
            if (table.quitting) {
                result.launchError = "foobar2000 is quitting";
            } else if (![task launchAndReturnError:&error]) {
                const char* reason = error.localizedDescription.UTF8String;
                result.launchError = reason ? reason : "Unknown error";
            } else {
                table.pids.insert(task.processIdentifier);
                result.end = End::Exited;
            }
        }
        if (result.end == End::LaunchFailed) {
            stopReading();
            return result;
        }

        using Clock = std::chrono::steady_clock;
        const auto deadline = Clock::now() + std::chrono::duration<double>(timeoutSeconds);
        while (true) {
            if (abort && abort->load()) {
                result.end = End::Aborted;
                break;
            }
            const double left = std::chrono::duration<double>(deadline - Clock::now()).count();
            if (waitFor(ended, std::min(0.1, left))) break;
            if (left <= 0) {
                result.end = End::TimedOut;
                break;
            }
        }

        if (result.end == End::Exited) {
            result.exitStatus = task.terminationStatus;
            waitFor(pipes->allRead, 2);
        } else {
            [task terminate];
            if (!waitFor(ended, 1)) {
                if (task.isRunning) kill(task.processIdentifier, SIGKILL);
                waitFor(ended, 1);
            }
        }
        stopReading();

        NSData* output = nil;
        NSData* errorOutput = nil;
        {
            std::lock_guard<std::mutex> lock(pipes->mutex);
            output = [pipes->data[0] copy];
            errorOutput = [pipes->data[1] copy];
        }
        result.output = textOf(output);
        result.errorOutput = textOf(errorOutput);
        return result;
    }
}

void terminateYtDlpProcessesForQuit() {
    ProcessTable& table = processTable();
    std::lock_guard<std::mutex> lock(table.mutex);
    table.quitting = true;
    for (pid_t pid : table.pids) kill(pid, SIGTERM);
}

} // namespace cloud_streamer
