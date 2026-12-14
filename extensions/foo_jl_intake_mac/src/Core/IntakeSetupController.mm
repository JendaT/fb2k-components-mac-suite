//
//  IntakeSetupController.mm
//  foo_jl_intake
//
//  See IntakeSetupController.h.
//

#include "IntakeSetupController.h"

#include "IntakeCliChoice.h"
#include "IntakeErrorMap.h"
#include "IntakeVersionGate.h"

#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>

namespace intake {

namespace {

bool listsMap(const std::vector<std::string> &found) {
    return std::find(found.begin(), found.end(), "genre-map.yaml") != found.end() ||
           std::find(found.begin(), found.end(), "label-map.yaml") != found.end();
}

std::string failureText(const CliResult &result) {
    const EnvelopeResult &env = result.envelope;
    if (!env.errors.empty()) return renderError(env.errors.front());
    if (!env.detail.empty()) return env.detail;
    return "the CLI gave no answer";
}

dispatch_queue_t utilityQueue() {
    return dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
}

bool entryExists(const std::string &path) {
    struct stat st;
    return lstat(path.c_str(), &st) == 0;
}

MapsAfterStop mapsIn(const std::string &out) {
    const bool genre = entryExists(out + "/genre-map.yaml");
    const bool label = entryExists(out + "/label-map.yaml");
    if (genre && label) return MapsAfterStop::Both;
    if (genre) return MapsAfterStop::GenreOnly;
    if (label) return MapsAfterStop::LabelOnly;
    return MapsAfterStop::None;
}

} // anonymous namespace

std::shared_ptr<SetupController> SetupController::create(SetupHost host, SetupTiming timing) {
    return std::shared_ptr<SetupController>(new SetupController(std::move(host), timing));
}

SetupController::SetupController(SetupHost host, SetupTiming timing)
    : host_(std::move(host)), timing_(timing), runner_(std::make_unique<ProcessRunner>()) {}

SetupController::~SetupController() = default;

void SetupController::sweepSpecFiles() {
    const std::string dir = host_.outputDirectory;
    if (dir.empty()) return;
    dispatch_async(utilityQueue(), ^{
        sweepSetupSpecFiles(dir);
    });
}

// --- the sheet ---

bool SetupController::open(SetupMode mode, const SetupDefaults &defaults, SetupView view, std::string *why) {
    std::string reason;
    if (stopped_) reason = "Intake is quitting.";
    else if (sheetOpen_) reason = "The setup sheet is already open.";
    else if (busy()) reason = busyText();
    if (!reason.empty()) {
        if (why) *why = reason;
        return false;
    }
    model_ = SetupModel();
    model_.mode = mode;
    model_.page = SetupPage::Checking;
    model_.autoScanOn = host_.autoScanOn ? host_.autoScanOn() : true;
    if (mode == SetupMode::Full) {
        model_.rulesDir = defaults.rulesDir;
    } else {
        model_.spec.library = lastSpec_.library;
        model_.spec.hiresLibrary = lastSpec_.hiresLibrary;
        model_.savedRulesDir = host_.settings ? host_.settings().rulesDir : std::string();
        if (host_.incomeFolders) model_.incomeFolders = host_.incomeFolders();
    }
    sheetOpen_ = true;
    ++sheetSerial_;
    view_ = std::move(view);
    render();
    runVersion();
    return true;
}

void SetupController::render() {
    if (sheetOpen_ && view_.render) view_.render(model_);
}

void SetupController::endSheet() {
    if (!sheetOpen_) return;
    sheetOpen_ = false;
    ++sheetSerial_;
    ++dryRunDebounce_;
    ++diskCheckSerial_;
    std::function<void()> close = std::move(view_.close);
    view_ = SetupView();
    if (close) close();
    releaseHoldIfIdle();
}

void SetupController::releaseHoldIfIdle() {
    if (!hold_ || sheetOpen_ || buildRunning_) return;
    hold_ = false;
    if (host_.setHold) host_.setHold(false);
}

void SetupController::fail(const std::string &text) {
    model_.page = SetupPage::CheckFailed;
    model_.checkFailedText = text;
    render();
}

void SetupController::goTo(SetupPage page) {
    model_.page = page;
    model_.diskChecking = false;
    model_.diskProblems.clear();
    ++diskCheckSerial_;
    if (page == SetupPage::Maps) {
        enterMaps();
        return;
    }
    render();
    if (page == SetupPage::Rules) requestDryRun();
}

void SetupController::closePressed() {
    if (initRunning_ && model_.create.phase == CreatePhase::Running) return;
    endSheet();
}

void SetupController::back() {
    if (!sheetOpen_) return;
    if (std::optional<SetupPage> page = previousPage(model_)) goTo(*page);
}

void SetupController::continuePressed() {
    if (!sheetOpen_ || !canContinue(model_)) return;
    switch (model_.page) {
        case SetupPage::Requirements: goTo(nextPage(model_)); break;
        case SetupPage::Income:
        case SetupPage::Library:
        case SetupPage::Journal: startDiskCheck(); break;
        default: break;
    }
}

void SetupController::setSpec(const SetupSpec &spec) {
    model_.spec = spec;
    if (!model_.journalEdited) model_.spec.journalPath = defaultJournalPath(spec.library);
    model_.diskChecking = false;
    model_.diskProblems.clear();
    ++diskCheckSerial_;
    render();
}

void SetupController::setJournalPath(const std::string &path) {
    model_.spec.journalPath = path;
    model_.journalEdited = true;
    model_.diskChecking = false;
    model_.diskProblems.clear();
    ++diskCheckSerial_;
    render();
}

void SetupController::setRulesDir(const std::string &rulesDir) {
    model_.rulesDir = rulesDir;
    render();
    scheduleDryRun();
}

void SetupController::checkAgain() {
    if (!sheetOpen_) return;
    if (model_.page == SetupPage::Requirements) {
        if (!model_.doctorRunning) runDoctor();
    } else if (model_.page == SetupPage::Rules) {
        ++dryRunDebounce_;
        requestDryRun();
    }
}

// --- Checking and Requirements ---

void SetupController::runVersion() {
    CliConfig config;
    std::string why;
    if (!host_.setupConfig || !host_.setupConfig(config, why)) {
        fail(why.empty() ? std::string(kSetupBundledMissingText) : why);
        return;
    }
    model_.overrideCli = config.cliSource == CliSource::Override;
    CliRequest request;
    request.command = CliCommand::Version;
    CliRunOptions options;
    options.limits = timing_.read;
    std::weak_ptr<SetupController> weak = weak_from_this();
    const uint64_t sheet = sheetSerial_;
    std::string refusal;
    const bool started = startCliCommand(
        *runner_, config, request, options, dispatch_get_main_queue(), [](CliBudgetEvent) {},
        [weak, sheet, config](CliResult &&result) {
            std::shared_ptr<SetupController> self = weak.lock();
            if (!self || !self->current(sheet) || self->model_.page != SetupPage::Checking) return;
            const EnvelopeResult &env = result.envelope;
            if (env.outcome == CliOutcome::Ok || env.outcome == CliOutcome::Partial) {
                const VersionGateResult gate = checkVersionGate(env.data);
                if (!gate.passed()) {
                    self->fail(setupUnsupportedText(gate.detail));
                    return;
                }
                self->model_.cliInfo = gate.info;
                const std::string gateText = setupGateText(self->model_.mode, gate.info);
                if (!gateText.empty()) {
                    self->fail(gateText);
                    return;
                }
                if (self->model_.mode == SetupMode::Full && doctorListed(gate.info)) {
                    self->runDoctor();
                } else {
                    self->goTo(nextPage(self->model_));
                }
                return;
            }
            std::string text;
            if (config.cliSource == CliSource::Bundled) text = bundledFailureText(result.process, config.cliPath);
            if (text.empty()) text = failureText(result);
            self->fail(setupCliCannotRunText(text));
        },
        &refusal);
    if (!started) fail(setupCliCannotRunText(refusal));
}

void SetupController::runDoctor() {
    model_.doctorRunning = true;
    model_.doctorError.clear();
    render();
    CliConfig config;
    std::string why;
    if (!host_.setupConfig || !host_.setupConfig(config, why)) {
        model_.doctorRunning = false;
        model_.doctorDone = true;
        model_.doctorError = why.empty() ? std::string(kSetupBundledMissingText) : why;
        if (model_.page == SetupPage::Checking) goTo(SetupPage::Requirements);
        else render();
        return;
    }
    const bool overrideCli = config.cliSource == CliSource::Override;
    CliRequest request;
    request.command = CliCommand::Doctor;
    CliRunOptions options;
    options.limits = timing_.read;
    std::weak_ptr<SetupController> weak = weak_from_this();
    const uint64_t sheet = sheetSerial_;
    std::string refusal;
    const bool started = startCliCommand(
        *runner_, config, request, options, dispatch_get_main_queue(), [](CliBudgetEvent) {},
        [weak, sheet, overrideCli](CliResult &&result) {
            std::shared_ptr<SetupController> self = weak.lock();
            if (!self || !self->current(sheet)) return;
            SetupModel &m = self->model_;
            m.doctorRunning = false;
            m.doctorDone = true;
            const EnvelopeResult &env = result.envelope;
            if (env.outcome == CliOutcome::Ok) {
                DoctorData data;
                std::string reason;
                if (parseDoctorData(env.data, data, reason)) {
                    m.findings = doctorFindings(data, overrideCli);
                } else {
                    m.findings.clear();
                    m.doctorError = reason;
                }
            } else {
                m.findings.clear();
                m.doctorError = failureText(result);
            }
            if (m.page == SetupPage::Checking) self->goTo(SetupPage::Requirements);
            else self->render();
        },
        &refusal);
    if (!started) {
        model_.doctorRunning = false;
        model_.doctorDone = true;
        model_.doctorError = refusal;
        if (model_.page == SetupPage::Checking) goTo(SetupPage::Requirements);
        else render();
    }
}

// --- the disk check at Continue ---

void SetupController::startDiskCheck() {
    struct Item {
        SetupField field;
        int row;
        std::string path;
    };
    auto items = std::make_shared<std::vector<Item>>();
    const SetupSpec &spec = model_.spec;
    switch (model_.page) {
        case SetupPage::Income:
            for (size_t i = 0; i < spec.income.size(); i++) {
                items->push_back({SetupField::Income, static_cast<int>(i), cleanTypedPath(spec.income[i].path)});
            }
            break;
        case SetupPage::Library:
            items->push_back({SetupField::Library, -1, cleanTypedPath(spec.library)});
            if (!cleanTypedPath(spec.hiresLibrary).empty()) {
                items->push_back({SetupField::HiresLibrary, -1, cleanTypedPath(spec.hiresLibrary)});
            }
            break;
        case SetupPage::Journal: items->push_back({SetupField::Journal, -1, cleanTypedPath(spec.journalPath)}); break;
        default: return;
    }
    model_.diskChecking = true;
    model_.diskProblems.clear();
    const uint64_t serial = ++diskCheckSerial_;
    const uint64_t sheet = sheetSerial_;
    auto mounts = std::make_shared<std::vector<MountEntry>>(host_.mounts ? host_.mounts() : std::vector<MountEntry>());
    render();
    std::weak_ptr<SetupController> weak = weak_from_this();
    dispatch_async(utilityQueue(), ^{
        auto problems = std::make_shared<std::vector<SetupProblem>>();
        for (const Item &item : *items) {
            const std::string text = diskProblemText(item.field, diskFactFor(item.path, *mounts));
            if (!text.empty()) problems->push_back({item.field, item.row, text});
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            std::shared_ptr<SetupController> self = weak.lock();
            if (!self || !self->current(sheet) || serial != self->diskCheckSerial_) return;
            self->model_.diskChecking = false;
            if (problems->empty()) {
                self->goTo(nextPage(self->model_));
            } else {
                self->model_.diskProblems = *problems;
                self->render();
            }
        });
    });
}

// --- the dry run ---

std::string SetupController::writeSpecFile(std::string &error) {
    const std::string name = setupSpecFileName(getpid(), ++specSerial_);
    if (!writeSetupSpecFile(host_.outputDirectory, name, setupSpecJson(cleanedSetupSpec(model_.spec)), error)) {
        return std::string();
    }
    return name;
}

void SetupController::scheduleDryRun() {
    const uint64_t token = ++dryRunDebounce_;
    std::weak_ptr<SetupController> weak = weak_from_this();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(timing_.dryRunDebounceSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       std::shared_ptr<SetupController> self = weak.lock();
                       if (!self || !self->sheetOpen_ || token != self->dryRunDebounce_) return;
                       self->requestDryRun();
                   });
}

void SetupController::requestDryRun() {
    if (!sheetOpen_ || model_.page != SetupPage::Rules) return;
    const CreatePhase phase = model_.create.phase;
    if (phase == CreatePhase::Running || phase == CreatePhase::Reported || phase == CreatePhase::Done) return;
    if (!pageProblems(model_).empty()) {
        render();
        return;
    }
    if (model_.dryRun.running) {
        model_.dryRun.pending = true;
        render();
        return;
    }
    startDryRun();
}

void SetupController::startDryRun() {
    DryRunState &d = model_.dryRun;
    const std::string key = dryRunKey(model_.spec, model_.rulesDir);
    auto failNow = [&](const std::string &line) {
        d.running = false;
        d.resultKey = key;
        d.resultOk = false;
        d.errorLines = {line};
        render();
    };
    CliConfig config;
    std::string why;
    if (!host_.setupConfig || !host_.setupConfig(config, why)) {
        failNow(why.empty() ? std::string(kSetupBundledMissingText) : why);
        return;
    }
    std::string error;
    const std::string name = writeSpecFile(error);
    if (name.empty()) {
        failNow(error);
        return;
    }
    const std::string dir = host_.outputDirectory;
    CliRequest request;
    request.command = CliCommand::Init;
    request.targetRulesDir = cleanTypedPath(model_.rulesDir);
    request.specFile = dir + "/" + name;
    request.specDirectory = dir;
    request.dryRun = true;
    CliRunOptions options;
    options.limits = timing_.init;
    options.outputDirectory = dir;
    d.running = true;
    d.slow = false;
    d.pending = false;
    d.runningKey = key;
    render();
    std::weak_ptr<SetupController> weak = weak_from_this();
    const uint64_t sheet = sheetSerial_;
    std::string refusal;
    const bool started = startCliCommand(
        *runner_, config, request, options, dispatch_get_main_queue(),
        [weak, sheet, key](CliBudgetEvent) {
            std::shared_ptr<SetupController> self = weak.lock();
            if (!self || !self->current(sheet)) return;
            DryRunState &state = self->model_.dryRun;
            if (state.running && state.runningKey == key) {
                state.slow = true;
                self->render();
            }
        },
        [weak, sheet, key, dir, name](CliResult &&result) {
            removeSetupSpecFile(dir, name);
            std::shared_ptr<SetupController> self = weak.lock();
            if (self) self->dryRunEnded(result, sheet, key);
        },
        &refusal);
    if (!started) {
        removeSetupSpecFile(dir, name);
        failNow(refusal);
    }
}

void SetupController::dryRunEnded(const CliResult &result, uint64_t sheet, const std::string &key) {
    if (!current(sheet)) return;
    DryRunState &d = model_.dryRun;
    d.running = false;
    d.slow = false;
    d.runningKey.clear();
    if (model_.page == SetupPage::Rules && key == dryRunKey(model_.spec, model_.rulesDir)) {
        const EnvelopeResult &env = result.envelope;
        d.resultKey = key;
        InitData data;
        std::string why;
        if (env.outcome == CliOutcome::Ok && parseInitData(env.data, data, why)) {
            d.resultOk = true;
            d.result = data;
            d.errorLines.clear();
            model_.initFound = data.found;
        } else {
            d.resultOk = false;
            d.errorLines = env.outcome == CliOutcome::Ok
                               ? std::vector<std::string>{"The CLI's answer could not be read: " + why + "."}
                               : initErrorTexts(env, model_.rulesDir);
        }
    }
    if (d.pending && model_.page == SetupPage::Rules) {
        d.pending = false;
        requestDryRun();
        return;
    }
    d.pending = false;
    render();
}

// --- Create ---

void SetupController::createPressed() {
    if (!sheetOpen_ || !canCreate(model_)) return;
    const SetupSettings snapshot = host_.settings ? host_.settings() : SetupSettings();
    const std::string folder = cleanTypedPath(model_.rulesDir);
    CreateState &c = model_.create;
    c.phase = CreatePhase::Running;
    c.errorLines.clear();
    c.folder = folder;
    render();

    std::string why;
    if (!host_.acquireLane || !host_.acquireLane(LaneHolder::Mutating, why)) {
        c.phase = CreatePhase::Idle;
        c.errorLines = {setupLaneBusyText(why)};
        render();
        return;
    }
    auto failNow = [&](const std::string &line) {
        if (host_.releaseLane) host_.releaseLane();
        c.phase = CreatePhase::Failed;
        c.errorLines = {line};
        model_.dryRun.resultKey.clear();
        model_.dryRun.resultOk = false;
        render();
    };
    CliConfig config;
    if (!host_.setupConfig || !host_.setupConfig(config, why)) {
        failNow(why.empty() ? std::string(kSetupBundledMissingText) : why);
        return;
    }
    std::string error;
    const std::string name = writeSpecFile(error);
    if (name.empty()) {
        failNow(error);
        return;
    }
    lastSpec_ = cleanedSetupSpec(model_.spec);
    const std::string dir = host_.outputDirectory;
    CliRequest request;
    request.command = CliCommand::Init;
    request.targetRulesDir = folder;
    request.specFile = dir + "/" + name;
    request.specDirectory = dir;
    CliRunOptions options;
    options.limits = timing_.init;
    options.outputDirectory = dir;
    initRunning_ = true;
    initFolder_ = folder;
    if (host_.busyChanged) host_.busyChanged();

    std::weak_ptr<SetupController> weak = weak_from_this();
    const uint64_t sheet = sheetSerial_;
    std::string refusal;
    const bool started = startCliCommand(
        *runner_, config, request, options, dispatch_get_main_queue(),
        [weak, sheet](CliBudgetEvent) {
            std::shared_ptr<SetupController> self = weak.lock();
            if (!self || !self->initRunning_ || !self->current(sheet)) return;
            if (self->model_.create.phase == CreatePhase::Running) {
                self->model_.create.phase = CreatePhase::Reported;
                self->render();
            }
        },
        [weak, sheet, dir, name, folder, snapshot](CliResult &&result) {
            removeSetupSpecFile(dir, name);
            std::shared_ptr<SetupController> self = weak.lock();
            if (self) self->finishInit(result, folder, snapshot, sheet);
        },
        &refusal);
    if (!started) {
        removeSetupSpecFile(dir, name);
        initRunning_ = false;
        if (host_.busyChanged) host_.busyChanged();
        failNow(refusal);
    }
}

SetupPrefsChange SetupController::applyAfterInit(const std::string &folder, const SetupSettings &snapshot,
                                                 size_t files) {
    if (!snapshot.rulesDir.empty() && snapshot.rulesDir != folder && host_.logInfo) {
        host_.logInfo("setup: Rules folder changed from " + snapshot.rulesDir + " to " + folder);
    }
    const SetupPrefsChange change = setupPrefsAfterInit(folder, snapshot.cliPath.empty());
    if (host_.applySettings) host_.applySettings(change);
    if (host_.logInfo) {
        host_.logInfo("setup: rules written to " + folder + " (" + std::to_string(files) + " files)");
    }
    return change;
}

void SetupController::finishInit(const CliResult &result, const std::string &folder, const SetupSettings &snapshot,
                                 uint64_t sheet) {
    initRunning_ = false;
    if (host_.releaseLane) host_.releaseLane();
    if (stopped_) return;  // no settings steps after quit

    const EnvelopeResult &env = result.envelope;
    const bool ok = env.outcome == CliOutcome::Ok;
    InitData data;
    std::string why;
    const bool parsed = ok && parseInitData(env.data, data, why);
    const size_t files = parsed ? data.files.size() : 3;
    const bool open = current(sheet);
    if (ok) {
        if (open) {
            if (mapsOffered(model_.cliInfo, data.found)) {
                hold_ = true;
                if (host_.setHold) host_.setHold(true);
            }
            const SetupPrefsChange change = applyAfterInit(folder, snapshot, files);
            CreateState &c = model_.create;
            c.phase = CreatePhase::Done;
            c.folder = folder;
            c.turnedOnBundled = change.turnOnBundled;
            c.mapsKept = listsMap(data.found);
            model_.initFound = data.found;
            goTo(nextPage(model_));
        } else if (host_.settings && lateInitApplies(snapshot, host_.settings())) {
            applyAfterInit(folder, snapshot, files);
        } else if (host_.logInfo) {
            host_.logInfo("setup: rules written to " + folder + "; settings left as they are");
        }
    } else if (open) {
        CreateState &c = model_.create;
        c.phase = CreatePhase::Failed;
        c.errorLines = initErrorTexts(env, folder);
        model_.dryRun.resultKey.clear();
        model_.dryRun.resultOk = false;
        render();
    } else if (host_.logError) {
        std::string lines;
        for (const std::string &line : initErrorTexts(env, folder)) lines += (lines.empty() ? "" : " ") + line;
        host_.logError("setup: no rules written to " + folder + ": " + lines);
    }
    if (host_.busyChanged) host_.busyChanged();
}

// --- Maps ---

void SetupController::enterMaps() {
    model_.page = SetupPage::Maps;
    model_.build.blocker = host_.whyNoBootstrap ? host_.whyNoBootstrap() : std::string();
    readLayout();
    armBlockedRecheck();
}

void SetupController::readLayout() {
    auto trees = std::make_shared<std::vector<std::string>>(buildTrees(model_));
    model_.build.layoutReading = true;
    model_.build.layoutLines.clear();
    render();
    std::weak_ptr<SetupController> weak = weak_from_this();
    const uint64_t sheet = sheetSerial_;
    dispatch_async(utilityQueue(), ^{
        auto lines = std::make_shared<std::vector<std::string>>();
        for (const std::string &tree : *trees) lines->push_back(topLevelLine(tree, listTopLevelFolders(tree)));
        dispatch_async(dispatch_get_main_queue(), ^{
            std::shared_ptr<SetupController> self = weak.lock();
            if (!self || !self->current(sheet) || self->model_.page != SetupPage::Maps) return;
            self->model_.build.layoutReading = false;
            self->model_.build.layoutLines = *lines;
            self->render();
        });
    });
}

void SetupController::armBlockedRecheck() {
    if (recheckArmed_ || model_.build.blocker.empty()) return;
    recheckArmed_ = true;
    std::weak_ptr<SetupController> weak = weak_from_this();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(timing_.blockedRecheckSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       std::shared_ptr<SetupController> self = weak.lock();
                       if (!self) return;
                       self->recheckArmed_ = false;
                       SetupModel &m = self->model_;
                       if (!self->sheetOpen_ || m.page != SetupPage::Maps || m.build.phase == BuildPhase::Running) {
                           return;
                       }
                       const std::string blocker =
                           self->host_.whyNoBootstrap ? self->host_.whyNoBootstrap() : std::string();
                       if (blocker != m.build.blocker) {
                           m.build.blocker = blocker;
                           self->render();
                       }
                       self->armBlockedRecheck();
                   });
}

void SetupController::armElapsedRender() {
    if (elapsedArmed_) return;
    elapsedArmed_ = true;
    std::weak_ptr<SetupController> weak = weak_from_this();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(timing_.elapsedRenderSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       std::shared_ptr<SetupController> self = weak.lock();
                       if (!self) return;
                       self->elapsedArmed_ = false;
                       if (!self->buildRunning_ || !self->sheetOpen_) return;
                       self->render();
                       self->armElapsedRender();
                   });
}

void SetupController::buildPressed() {
    if (!sheetOpen_ || !canBuild(model_)) return;
    BuildState &b = model_.build;
    const std::string blocker = host_.whyNoBootstrap ? host_.whyNoBootstrap() : std::string();
    if (!blocker.empty()) {
        b.blocker = blocker;
        render();
        armBlockedRecheck();
        return;
    }
    std::string why;
    if (!host_.acquireLane || !host_.acquireLane(LaneHolder::Bootstrap, why)) {
        b.blocker = why.empty() ? std::string("busy") : why;
        render();
        armBlockedRecheck();
        return;
    }
    CliConfig config;
    if (!host_.setupConfig || !host_.setupConfig(config, why)) {
        if (host_.releaseLane) host_.releaseLane();
        b.phase = BuildPhase::Finished;
        b.result = BuildResultText();
        b.result.text = why.empty() ? std::string(kSetupBundledMissingText) : why;
        render();
        return;
    }
    const std::string out = buildOut(model_);
    const std::vector<std::string> trees = buildTrees(model_);
    if (model_.mode == SetupMode::MapsOnly) {
        lastSpec_.library = cleanTypedPath(model_.spec.library);
        lastSpec_.hiresLibrary = cleanTypedPath(model_.spec.hiresLibrary);
    }
    CliRequest request;
    request.command = CliCommand::Bootstrap;
    request.trees = trees;
    request.libraryRoots = trees;
    request.targetRulesDir = out;
    CliRunOptions options;
    options.limits = timing_.build;

    buildRunning_ = true;
    buildOut_ = out;
    buildStop_ = BuildStop::None;
    b.phase = BuildPhase::Running;
    b.startedAt = CFAbsoluteTimeGetCurrent();
    b.result = BuildResultText();
    if (host_.buildStarted) host_.buildStarted();
    if (host_.busyChanged) host_.busyChanged();
    render();

    std::weak_ptr<SetupController> weak = weak_from_this();
    std::string refusal;
    const bool started = startCliCommand(
        *runner_, config, request, options, dispatch_get_main_queue(), [](CliBudgetEvent) {},
        [weak, out](CliResult &&result) {
            std::shared_ptr<SetupController> self = weak.lock();
            if (self) self->buildCompleted(std::make_shared<CliResult>(std::move(result)), out);
        },
        &refusal);
    if (!started) {
        if (host_.releaseLane) host_.releaseLane();
        buildRunning_ = false;
        b.phase = BuildPhase::Finished;
        b.result = BuildResultText();
        b.result.text = refusal;
        if (host_.buildEnded) host_.buildEnded(false, -1, refusal);
        if (host_.busyChanged) host_.busyChanged();
        render();
        return;
    }
    armElapsedRender();
}

void SetupController::buildCompleted(const std::shared_ptr<CliResult> &result, const std::string &out) {
    if (host_.releaseLane) host_.releaseLane();
    if (stopped_) {
        buildRunning_ = false;
        return;
    }
    const BuildStop stop = buildStop_;
    const CliOutcome outcome = result->envelope.outcome;
    if (stop == BuildStop::None && outcome != CliOutcome::Timeout && outcome != CliOutcome::Cancelled) {
        finishBuild(*result, out, stop, MapsAfterStop::None);
        return;
    }
    // A stopped build: which maps are there now (doc 04 "the lstat sentence").
    // Blocks capture C++ references as references: copy first.
    std::weak_ptr<SetupController> weak = weak_from_this();
    const std::string folder = out;
    const std::shared_ptr<CliResult> held = result;
    dispatch_async(utilityQueue(), ^{
        const MapsAfterStop maps = mapsIn(folder);
        dispatch_async(dispatch_get_main_queue(), ^{
            std::shared_ptr<SetupController> self = weak.lock();
            if (self) self->finishBuild(*held, folder, stop, maps);
        });
    });
}

void SetupController::finishBuild(const CliResult &result, const std::string &out, BuildStop stop,
                                  MapsAfterStop maps) {
    buildRunning_ = false;
    if (stopped_) return;
    const EnvelopeResult &env = result.envelope;
    const BuildResultText text = bootstrapResultText(env, out, stop, maps);
    const std::string line = bootstrapLogLine(env, out, stop);
    if (text.ok || stop == BuildStop::TurnedOff || stop == BuildStop::RulesChanged) {
        if (host_.logInfo) host_.logInfo(line);
    } else if (host_.logError) {
        host_.logError(line);
    }
    long long collections = -1;
    BootstrapData data;
    std::string why;
    if (text.ok && parseBootstrapData(env.data, data, why)) collections = data.collections;
    if (host_.buildEnded) host_.buildEnded(text.ok, collections, text.ok ? std::string() : text.text);
    if (text.refresh && host_.refresh) host_.refresh();
    if (sheetOpen_) {
        model_.build.phase = BuildPhase::Finished;
        model_.build.result = text;
        render();
    }
    releaseHoldIfIdle();
    if (host_.busyChanged) host_.busyChanged();
}

// --- the flow ---

void SetupController::settingsChanged() {
    if (!buildRunning_ || buildStop_ != BuildStop::None || !host_.settings) return;
    const BuildStop stop = buildStopFor(host_.settings(), buildOut_);
    if (stop == BuildStop::None) return;
    buildStop_ = stop;
    runner_->cancelReadLane();
}

bool SetupController::busy() const {
    return initRunning_ || buildRunning_;
}

std::string SetupController::busyText() const {
    if (initRunning_) return setupWritingText(initFolder_);
    if (buildRunning_) return kBuildBusyText;
    return std::string();
}

void SetupController::shutdown() {
    if (stopped_) return;
    stopped_ = true;
    endSheet();
    runner_->closeReadLane();
    if (hold_) {
        hold_ = false;
        if (host_.setHold) host_.setHold(false);
    }
}

} // namespace intake
