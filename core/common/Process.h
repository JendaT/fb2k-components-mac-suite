#pragma once
#include "common/Executor.h"
JL_BEGIN
struct ProcessId { std::uint64_t pid = 0, startTime = 0; bool operator==(const ProcessId&) const = default; };   // a pid alone is reused
struct ProcessSpec {                                               // ends with foobar2000; not for commands that write the user's files
    std::string program; std::vector<std::string> arguments;       // the Windows adapter quotes them
    std::vector<std::pair<std::string, std::string>> environment;  // added to the inherited one
    std::string workingFolder;
    std::size_t maxOutput = SIZE_MAX; Millis timeLimit{0}, killAfter{0};   // killAfter: grace between asking and killing
    std::function<void(std::string_view line)> onLine;             // standard output, complete lines, on one lane
};
struct ProcessResult { int exitCode = 0; bool signalled = false, timedOut = false, cancelled = false, truncated = false; std::string output, errors; };
struct RunningProcess { virtual ~RunningProcess() = default; virtual ProcessId id() const = 0; virtual void terminateTree() = 0; };   // process group; job object
struct Processes {
    virtual ~Processes() = default;
    virtual Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) = 0;
    virtual bool isAlive(ProcessId id) = 0;
    virtual std::optional<std::string> findProgram(std::string_view name) = 0;
};
JL_END
