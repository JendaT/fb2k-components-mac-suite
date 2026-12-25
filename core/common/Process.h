#pragma once
#include "common/Executor.h"
#include "common/Path.h"
JL_BEGIN
struct ProcessId { std::uint64_t pid = 0, startTime = 0; bool operator==(const ProcessId&) const = default; };   // a pid alone is reused
// No shell takes part, and the program gets no open file but its three standard ones; there is nothing to read on its input.
struct ProcessSpec {                                               // ends when the Processes goes, on Windows also if foobar2000 crashes; not for commands that write the user's files
    std::string program; std::vector<std::string> arguments;       // program: an absolute path, on Windows no .bat or .cmd in any spelling. The Windows adapter quotes the arguments
    std::vector<std::pair<std::string, std::string>> environment;  // added to the inherited one, or in place of a variable there
    std::string workingFolder;                                     // empty: foobar2000's own
    std::size_t maxOutput = SIZE_MAX;                              // of output and errors each; the rest is read and dropped
    Millis timeLimit{0}, killAfter{0};                             // 0: no limit. killAfter: grace between asking and killing, 0: killed at once
    std::function<void(std::string_view line)> onLine;             // standard output, line by line without the line ends, on the process's own thread. All before done
};
// signalled: ended by a signal, whose number is the exitCode; on Windows, killed by us. timedOut, cancelled: it was stopped for that, even if it then ended by itself.
struct ProcessResult { int exitCode = 0; bool signalled = false, timedOut = false, cancelled = false, truncated = false; std::string output, errors; };
struct RunningProcess {                                            // dropping it doesn't end the process
    virtual ~RunningProcess() = default;
    virtual ProcessId id() const = 0;
    virtual void terminateTree() = 0;                              // any thread; asks or kills, and returns at once. Nothing if it has ended
};
struct Processes {
    virtual ~Processes() = default;                                // all that still runs is killed, as cancelled, before this returns: without the grace of killAfter, for foobar2000 may be gone at once
    // done: exactly once and never inside start, on the process's own thread. What the program started and left behind is killed before it,
    // but on the Mac not what has left its process group (setsid).
    virtual Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) = 0;
    virtual bool isAlive(ProcessId id) = 0;
    virtual std::optional<std::string> findProgram(std::string_view name) = 0;   // on PATH and where package managers put programs, never in the current folder
};

// Shared by the adapters.
std::optional<Error> checkProcess(const ProcessSpec& spec, path::Style style = path::kNative);   // what start refuses before it tries
std::string windowsCommandLine(std::string_view program, std::span<const std::string> arguments);   // read back by CommandLineToArgvW and Microsoft's runtime as the same words
class LineReader {                                                 // cuts output into lines, at "\n" or "\r\n"
public:
    explicit LineReader(std::function<void(std::string_view line)> onLine, std::size_t maxLength = SIZE_MAX) : onLine_(std::move(onLine)), maxLength_(maxLength) {}
    void add(std::string_view piece);
    void finish();                                                 // the last line may have no end
private:
    void take(std::string_view part);
    std::function<void(std::string_view line)> onLine_;
    std::size_t maxLength_;                                        // a longer line loses its end
    std::string line_;
};
JL_END
