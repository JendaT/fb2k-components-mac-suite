//
//  IntakeTagWriteRunTests.cpp
//  foo_jl_intake
//
//  A tag write's run file before and after the start of the CLI, its call and
//  its handlers. The Mac's suite of the same name runs the mock CLI.
//

#include "intake/IntakeTagWriteRun.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

struct Setup {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    ProcessesFake processes{executor};
    CliHost host;
    CliConfig config;
    CliRequest request;
    TagWriteRunSpec spec;
    std::vector<std::string> steps;  // what happened, in order
    std::vector<RunFile> files;
    int refuseWrite = 0;  // the number of the write that fails
    std::int64_t pid = 0;
    CliResult result;
    std::string refusal;

    Setup() {
        host.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
        host.executor = executor;
        host.style = kPosix;
        config.cliPath = "/opt/intake";
        config.baseEnvironment = std::vector<std::string>{};
        request.command = CliCommand::TagApply;
        request.ids = {"itk_000a0003"};
        request.tagForm = TagApplyForm::Clear;
        spec.directory = "/cache";
        spec.stem = "tagwrite-1";
        spec.file.tagForm = TagWriteForm::Clear;
        spec.file.ids = request.ids;
        spec.file.label = "Example Artist \xE2\x80\x93 Example";
        spec.limits.budgetSeconds = 10;
    }

    bool start() {
        RunFileStore store;
        store.write = [this](const std::string &dir, const std::string &stem, const RunFile &file, std::string &error) {
            CHECK(dir == "/cache" && stem == "tagwrite-1", "in the folder, under the stem");
            files.push_back(file);
            steps.push_back(file.provisional ? "provisional" : "full");
            if (static_cast<int>(files.size()) != refuseWrite) return true;
            error = "disk full";
            return false;
        };
        store.remove = [this](const std::string &dir, const std::string &stem) {
            CHECK(dir == "/cache" && stem == "tagwrite-1", "removes its own");
            steps.push_back("removed");
        };
        TagWriteRunHandlers handlers;
        handlers.spawned = [this](std::int64_t p, bool written, const std::string &error) {
            pid = p;
            steps.push_back(written ? "spawned" : "spawned: " + error);
        };
        handlers.report = [this] { steps.push_back("report"); };
        handlers.done = [this](CliResult &&r) {
            result = std::move(r);
            steps.push_back("done");
        };
        return startTagWriteRun(processes, host, store, config, request, spec,
                                executor->makeLane("flow", jl::Priority::Default), std::move(handlers), refusal);
    }
    using Steps = std::vector<std::string>;
};

} // namespace

TEST(run) {
    g_context = "run";
    Setup s;
    CHECK(s.start() && s.steps == Setup::Steps{"provisional"} && s.processes.calls.size() == 1, "the file, then the CLI");
    const RunFile &before = s.files[0];
    CHECK(before.command == CliCommand::TagApply && before.provisional && before.pid == 0 &&
              before.output == "tagwrite-1.json" && before.ids == s.spec.file.ids && before.label == s.spec.file.label &&
              before.tagForm == TagWriteForm::Clear,
          "what it says before the start");
    const ProcessSpec &spec = s.processes.calls[0].spec;
    CHECK(spec.outputDirectory == "/cache" && spec.stdoutFileName == "tagwrite-1.json" && spec.stderrToDevNull &&
              spec.policy == BudgetPolicy::ReportOnly && spec.limits.budgetSeconds == 10,
          "the CLI's output is the run's; it is never killed");
    s.processes.spawn(0, 5000000000);
    s.processes.budget(0);
    s.processes.answer(0, 0, "{\"ok\":true,\"data\":null,\"errors\":[]}");
    CHECK_EQ(s.steps.size(), 1, "nothing runs but on the lane");
    s.executor->runLane("flow");
    CHECK(s.steps == (Setup::Steps{"provisional", "full", "spawned", "report", "done"}), "in this order");
    CHECK(!s.files[1].provisional && s.files[1].pid == 5000000000 && s.pid == 5000000000 &&
              s.files[1].start == (ProcessStartTime{1700000000, 5}) && s.files[1].output == "tagwrite-1.json",
          "the pid and the start time");
    CHECK(s.result.envelope.outcome == CliOutcome::Ok && s.result.commandClass == CommandClass::TagWrite, "the result");
}

TEST(incomplete) {
    g_context = "incomplete";
    Setup ended;
    CHECK(ended.start(), "started");
    ended.processes.spawn(0, 7, false);
    ended.executor->runAll();
    CHECK(ended.steps == (Setup::Steps{"provisional", "spawned: it had already exited"}) && ended.pid == 7,
          "no start time: the file stays provisional");
    Setup full;
    full.refuseWrite = 2;
    CHECK(full.start(), "started");
    full.processes.spawn(0);
    full.executor->runAll();
    CHECK(full.steps == (Setup::Steps{"provisional", "full", "spawned: disk full"}), "the write's reason");
}

TEST(refused) {
    g_context = "refused";
    Setup dry;
    dry.request.dryRun = true;
    CHECK(!dry.start() && dry.refusal == "not a tag write" && dry.steps.empty(), "a dry run");
    Setup disk;
    disk.refuseWrite = 1;
    CHECK(!disk.start() && disk.refusal == "the run file could not be written: disk full" && disk.processes.calls.empty(),
          "nothing runs without its file");
    Setup bad;
    bad.request.tagForm = TagApplyForm::Choices;
    bad.request.choicesFile = "choices.json";
    CHECK(!bad.start() && !bad.refusal.empty() && bad.steps == (Setup::Steps{"provisional", "removed"}) &&
              bad.processes.calls.empty(),
          "a request that is refused leaves no file");
}
