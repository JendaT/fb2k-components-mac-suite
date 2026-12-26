//
//  IntakeTagWriteRun.cpp
//  foo_jl_intake
//
//  See IntakeTagWriteRun.h.
//

#include "intake/IntakeTagWriteRun.h"

JL_COMPONENT_BEGIN(intake)

bool startTagWriteRun(ProcessService &processes, const CliHost &host, const RunFileStore &files,
                      const CliConfig &config, const CliRequest &request, const TagWriteRunSpec &spec,
                      std::shared_ptr<Lane> callbacks, TagWriteRunHandlers handlers, std::string &refusal) {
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
    if (!files.write(spec.directory, spec.stem, provisional, error)) {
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
    auto spawned = std::make_shared<std::function<void(std::int64_t, bool, const std::string &)>>(handlers.spawned);
    options.onSpawn = [dir, stem, provisional, spawned, write = files.write](const ProcessSpawnInfo &info) {
        std::string why;
        bool written = false;
        if (info.startTimeKnown) {
            RunFile file = provisional;
            file.provisional = false;
            file.pid = info.pid;
            file.start = info.startTime;
            written = write(dir, stem, file, why);
        } else {
            why = "it had already exited";
        }
        if (*spawned) (*spawned)(info.pid, written, why);
    };
    auto report = std::make_shared<std::function<void()>>(handlers.report);
    auto done = std::make_shared<std::function<void(CliResult &&)>>(handlers.done);
    const bool started = startCliCommand(
        processes, host, config, request, options, std::move(callbacks),
        [report](CliBudgetEvent) {
            if (*report) (*report)();
        },
        [done](CliResult &&result) {
            if (*done) (*done)(std::move(result));
        },
        &refusal);
    if (!started) files.remove(dir, stem);
    return started;
}

JL_COMPONENT_END
