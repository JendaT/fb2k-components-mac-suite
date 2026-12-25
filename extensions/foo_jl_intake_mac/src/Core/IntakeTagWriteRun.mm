//
//  IntakeTagWriteRun.mm
//  foo_jl_intake
//
//  See IntakeTagWriteRun.h.
//

#include "IntakeTagWriteRun.h"

#include <memory>

namespace intake JL_HIDDEN {

bool startTagWriteRun(ProcessRunner &runner, const CliConfig &config, const CliRequest &request,
                      const TagWriteRunSpec &spec, dispatch_queue_t queue, TagWriteRunHandlers handlers,
                      std::string &refusal) {
    if (commandClass(request) != CommandClass::TagWrite) {
        refusal = "not a tag write";
        return false;
    }
    RunFile provisional = spec.file;
    provisional.command = CliCommand::TagApply;
    provisional.provisional = true;
    provisional.pid = 0;
    provisional.start = ProcessStartTime();
    provisional.output = runOutputName(spec.stem);
    std::string error;
    if (!writeRunFile(spec.directory, spec.stem, provisional, error)) {
        refusal = "the run file could not be written: " + error;
        return false;
    }
    CliRunOptions options;
    options.limits = spec.limits;
    options.outputDirectory = spec.directory;
    options.stdoutFileName = runOutputName(spec.stem);
    options.stderrToDevNull = true;
    const std::string dir = spec.directory;
    const std::string stem = spec.stem;
    auto spawned = std::make_shared<std::function<void(pid_t, bool, const std::string &)>>(handlers.spawned);
    options.onSpawn = [dir, stem, provisional, spawned](const ProcessSpawnInfo &info) {
        std::string why;
        bool written = false;
        if (info.startTimeKnown) {
            RunFile file = provisional;
            file.provisional = false;
            file.pid = static_cast<pid_t>(info.pid);
            file.start = info.startTime;
            written = writeRunFile(dir, stem, file, why);
        } else {
            why = "it had already exited";
        }
        if (*spawned) (*spawned)(static_cast<pid_t>(info.pid), written, why);
    };
    auto report = std::make_shared<std::function<void()>>(handlers.report);
    auto done = std::make_shared<std::function<void(CliResult &&)>>(handlers.done);
    const bool started = startCliCommand(
        runner, config, request, options, queue,
        [report](CliBudgetEvent) {
            if (*report) (*report)();
        },
        [done](CliResult &&result) {
            if (*done) (*done)(std::move(result));
        },
        &refusal);
    if (!started) deleteRunFiles(dir, stem);
    return started;
}

} // namespace intake
