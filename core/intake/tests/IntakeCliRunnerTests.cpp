//
//  IntakeCliRunnerTests.cpp
//  foo_jl_intake
//
//  How each command of the CLI is run: its output, budget and handlers. The
//  Mac's suite of the same name runs the mock CLI.
//

#include "intake/IntakeCliRunner.h"
#include "intake/IntakeLog.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

std::vector<std::string> g_log;

struct Setup {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    ProcessesFake processes{executor};
    std::shared_ptr<jl::Lane> lane = executor->makeLane("callbacks", jl::Priority::Default);
    CliHost host;
    CliConfig config;
    CliRunOptions options;
    std::vector<CliBudgetEvent> budgets;
    std::vector<CliResult> results;
    std::string refusal;

    Setup() {
        host.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
        host.executor = executor;
        host.style = kPosix;
        config.cliPath = "/opt/intake";
        config.baseEnvironment = std::vector<std::string>{"HOME=/Users/x"};
        options.outputDirectory = "/cache";
        options.keepOutputFiles = true;
        options.stdoutFileName = "run.json";
        options.stderrToDevNull = true;
        options.limits.budgetSeconds = 7;
        g_log.clear();
        setLogBackend([](LogLevel, const char *message) { g_log.push_back(std::string(message).substr(std::string("[intake] ").size())); });
        setLogLevel(LogLevel::Debug);
    }

    bool start(const CliRequest &request, bool onLane = true) {
        return startCliCommand(
            processes, host, config, request, options, onLane ? lane : nullptr,
            [this](CliBudgetEvent event) { budgets.push_back(event); },
            [this](CliResult &&result) { results.push_back(std::move(result)); }, &refusal);
    }
};

CliRequest request(CliCommand command, bool dryRun = false) {
    CliRequest r;
    r.command = command;
    r.dryRun = dryRun;
    if (isMutatingCommand(command)) r.ids = {"itk_00000001"};
    return r;
}

const std::string kOkReply = "{\"ok\":true,\"data\":[],\"errors\":[]}";

} // namespace

TEST(classes) {
    g_context = "classes";
    CliRequest tagWrite = request(CliCommand::TagApply);
    tagWrite.tagForm = TagApplyForm::Clear;
    CliRequest bootstrap;
    bootstrap.command = CliCommand::Bootstrap;
    bootstrap.targetRulesDir = "/rules";
    bootstrap.trees = bootstrap.libraryRoots = {"/music"};
    const struct {
        CliRequest request;
        CommandClass commandClass;
        OutputTarget output;
        BudgetPolicy policy;
        CliBudgetEvent event;
        const char *line;
    } cases[] = {
        {request(CliCommand::Status), CommandClass::ReadOnly, OutputTarget::Pipes, BudgetPolicy::KillAtBudget,
         CliBudgetEvent::Timeout, "run: status --json"},
        {request(CliCommand::Propose, true), CommandClass::Mutating, OutputTarget::Files, BudgetPolicy::ReportAtBudget,
         CliBudgetEvent::Timeout, "run: propose itk_00000001 --dry-run --json"},
        {request(CliCommand::Execute, true), CommandClass::ExecuteDryRun, OutputTarget::Files, BudgetPolicy::ReportOnly,
         CliBudgetEvent::LaneRelease, "run: execute itk_00000001 --dry-run --json"},
        {request(CliCommand::Execute), CommandClass::Detached, OutputTarget::Files, BudgetPolicy::Unbounded,
         CliBudgetEvent::Timeout, "run: execute itk_00000001 --json"},
        {tagWrite, CommandClass::TagWrite, OutputTarget::Files, BudgetPolicy::ReportOnly, CliBudgetEvent::Timeout,
         "run: tag-apply itk_00000001 --clear --json"},
        {bootstrap, CommandClass::Bootstrap, OutputTarget::Pipes, BudgetPolicy::KillAtBudget, CliBudgetEvent::Timeout,
         "run: bootstrap --tree /music --out /rules --json"},
    };
    for (const auto &c : cases) {
        Setup s;
        CHECK(s.start(c.request) && s.processes.calls.size() == 1, "started");
        const ProcessSpec &spec = s.processes.calls[0].spec;
        CHECK(spec.output == c.output && spec.policy == c.policy, "its output and its budget");
        const bool files = c.output == OutputTarget::Files;
        CHECK(commandClassUsesFiles(c.commandClass) == files, "whether it needs the output folder");
        CHECK(spec.outputDirectory == (files ? "/cache" : "") && spec.stdoutFileName == (files ? "run.json" : "") &&
                  spec.keepOutputFiles == files && spec.stderrToDevNull == files,
              "the options for files");
        CHECK(spec.executable == "/opt/intake" && spec.limits.budgetSeconds == 7, "the CLI and the limits");
        CHECK(g_log.size() == 1, "one Debug line");
        CHECK_EQ(g_log.back(), c.line, "without the executable");
        s.processes.budget(0);
        s.processes.answer(0, 0, kOkReply);
        CHECK(s.results.empty() && s.budgets.empty(), "nothing runs but on the lane");
        s.executor->runLane("callbacks");
        CHECK(s.budgets == std::vector<CliBudgetEvent>{c.event} && budgetEventFor(c.commandClass) == c.event,
              "what the budget means");
        CHECK(s.results.size() == 1 && s.results[0].command == c.request.command &&
                  s.results[0].commandClass == c.commandClass && s.results[0].envelope.outcome == CliOutcome::Ok,
              "the result");
    }
}

TEST(refused) {
    g_context = "refused";
    Setup s;
    CliRequest bare;
    bare.command = CliCommand::Gc;
    CHECK(!s.start(bare) && s.refusal == "refusing gc with no ids: the CLI would act on every root", "no ids");
    s.options.outputDirectory.clear();
    CHECK(!s.start(request(CliCommand::Propose)) && s.refusal == "propose needs an output directory", "no output folder");
    CHECK_EQ(g_log.back(), "propose: refused: propose needs an output directory", "at Debug");
    CHECK(s.start(request(CliCommand::Status)), "a command with pipes needs none");
    s.executor->runAll();
    CHECK(s.results.empty() && s.processes.calls.size() == 1, "nothing else was started or answered");
}

TEST(noCli) {
    g_context = "no CLI";
    Setup s;
    s.config.cliPath.clear();
    CHECK(s.start(request(CliCommand::Status)) && s.results.empty(), "answered later");
    s.executor->runLane("callbacks");
    CHECK(s.results.size() == 1 && s.results[0].envelope.outcome == CliOutcome::NoCli && s.processes.calls.empty(),
          "E_NO_CLI on the lane, nothing started");
    CHECK_EQ(s.results[0].envelope.errors[0].msg, kNotSetUpText, "why");
    CHECK(s.start(request(CliCommand::Status), false) && s.results.size() == 1, "without a lane, later too");
    s.executor->runMain();
    CHECK_EQ(s.results.size(), 2, "on the main thread");
}

TEST(bundled) {
    g_context = "bundled";
    Setup s;
    std::string asked;
    s.host.bundledFailure = [&](const ProcessResult &, const std::string &path) {
        asked = path;
        return BundledFailure::Quarantined;
    };
    ProcessResult failed;
    failed.spawnStage = "spawn";
    failed.spawnErrno = 1;
    CHECK(s.start(request(CliCommand::Status)), "the user's own CLI");
    s.processes.end(0, failed);
    s.config.cliSource = CliSource::Bundled;
    CHECK(s.start(request(CliCommand::Status)), "the bundled one");
    s.processes.end(1, failed);
    s.executor->runAll();
    CHECK(s.results.size() == 2 && s.results[0].envelope.outcome == CliOutcome::NoCli &&
              s.results[0].envelope.errors[0].msg.find("quarantine") == std::string::npos,
          "the user's own CLI keeps the plain text");
    CHECK(s.results[1].envelope.errors[0].msg.find("macOS blocked the bundled CLI (quarantine)") == 0 && asked == "/opt/intake",
          "the bundled one says why");
}

TEST(resultLine) {
    g_context = "line";
    Setup s;
    CliResult r;
    r.command = CliCommand::Propose;
    r.envelope.outcome = CliOutcome::Partial;
    r.envelope.errors.resize(2);
    r.envelope.errors[0].code = "E_A";
    r.envelope.errors[1].code = "E_B";
    r.process.end = ProcessEnd::Exited;
    r.process.exitCode = 1;
    r.process.elapsedSeconds = 0.125;
    logCliResult(r);
    CHECK_EQ(g_log.back(), "propose: partial, exit 1, 0.12 s, errors: E_A E_B",
             "a tie goes to the even digit on every system");
    r.envelope.errors.clear();
    const struct {
        ProcessEnd end;
        const char *stage;
        const char *text;
    } ends[] = {{ProcessEnd::Signaled, "", "signal 9"},
                {ProcessEnd::SpawnFailed, "", "not run"},
                {ProcessEnd::SpawnFailed, "spawn", "spawn failed (spawn, errno 2)"},
                {ProcessEnd::Abandoned, "", "abandoned after kill"},
                {ProcessEnd::WaitFailed, "", "wait failed"}};
    r.process.termSignal = 9;
    r.process.spawnErrno = 2;
    for (const auto &e : ends) {
        r.process.end = e.end;
        r.process.spawnStage = e.stage;
        logCliResult(r);
        CHECK_EQ(g_log.back(), std::string("propose: partial, ") + e.text + ", 0.12 s", "how it ended");
    }
    const size_t before = g_log.size();
    setLogLevel(LogLevel::Info);
    logCliResult(r);
    CHECK_EQ(g_log.size(), before, "only at Debug");
}

TEST(bootstrap) {
    g_context = "bootstrap";
    const ProcessLimits limits = bootstrapLimits();
    CHECK(limits.budgetSeconds == 900 && limits.hardCapSeconds == 900 && limits.termGraceSeconds == 10 &&
              limits.killGraceSeconds == 2,
          "15 minutes, 10 s to stop, 2 s to give up");
}
