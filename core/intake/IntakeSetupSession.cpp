//
//  IntakeSetupSession.cpp
//  foo_jl_intake
//

#include "intake/IntakeSetupSession.h"

#include <utility>

#include "intake/IntakeLog.h"
#include "intake/IntakeSettings.h"
#include "intake/IntakeSettingsParse.h"

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr const char *kBuildActivityKey = "setup-build";

// The status bar's reason: the first sentence of the result.
std::string firstSentence(const std::string &all) {
    const std::size_t end = all.find(". ");
    return end == std::string::npos ? all : all.substr(0, end + 1);
}

} // anonymous namespace

SetupSession::SetupSession(SetupSessionHost host) : host_(std::move(host)) {}

bool SetupSession::start(const std::function<SetupServices()> &services, const std::string &outputDirectory) {
    if (stopped_ || controller_) return false;
    controller_ = SetupController::create(services(), controllerHost(outputDirectory));
    controller_->sweepSpecFiles();
    return true;
}

SetupSettings SetupSession::savedSettings() const {
    SetupSettings s;
    // Trimmed as config::load reads them.
    s.rulesDir = trimmedSetting(host_.settings->getString(config::storedKey(config::kRulesDir), ""));
    s.cliPath = trimmedSetting(host_.settings->getString(config::storedKey(config::kCliPath), ""));
    s.useBundledCli = host_.settings->getInt(config::storedKey(config::kUseBundledCli), 0) != 0;
    return s;
}

SetupHost SetupSession::controllerHost(const std::string &outputDirectory) {
    SetupHost host;
    host.setupConfig = host_.setupConfig;
    host.acquireLane = [this](LaneHolder holder, std::string &why) {
        if (laneToken_ != 0) {
            why = "busy";
            return false;
        }
        laneToken_ = host_.acquireLane(holder, why);
        return laneToken_ != 0;
    };
    host.releaseLane = [this] { host_.releaseLane(std::exchange(laneToken_, 0)); };
    host.whyNoBootstrap = host_.whyNoBootstrap;
    host.setHold = host_.setHold;
    host.settings = [this] { return savedSettings(); };
    host.applySettings = [this](const SetupPrefsChange &change) {
        host_.settings->setString(config::storedKey(config::kRulesDir), change.rulesDir);
        if (change.turnOnBundled) host_.settings->setInt(config::storedKey(config::kUseBundledCli), 1);
        host_.settingsWritten();
    };
    host.logInfo = [](const std::string &line) { logInfo(line); };
    host.logError = [](const std::string &line) { logError(line); };
    host.buildStarted = [this] { host_.activityBegin(kBuildActivityKey, ActivityKind::BuildMaps); };
    host.buildEnded = [this](bool ok, std::int64_t collections, const std::string &failure) {
        ActivityResult result;
        result.succeeded = ok;
        if (!ok) {
            result.reason = firstSentence(failure);
            result.detail = failure;
        }
        std::optional<std::size_t> count;
        if (ok && collections >= 0) count = static_cast<std::size_t>(collections);
        host_.activityEnd(kBuildActivityKey, result, count);
    };
    host.refresh = host_.refresh;
    host.incomeFolders = host_.incomeFolders;
    host.autoScanOn = [this] {
        return autoScanSetting(host_.settings->getInt(config::storedKey(config::kAutoScan), kAutoScanSettingDefault));
    };
    host.mounts = host_.mounts;
    host.busyChanged = [this] { busyChanged(); };
    host.outputDirectory = outputDirectory;
    return host;
}

// One notice when either changed.
void SetupSession::busyChanged() {
    if (!controller_) return;
    const bool nowBusy = busy();
    const std::string line = busyText();
    if (nowBusy == lastBusy_ && line == lastBusyText_) return;
    lastBusy_ = nowBusy;
    lastBusyText_ = line;
    host_.statusChanged();
}

bool SetupSession::open(SetupMode mode, const SetupDefaults &defaults, SetupView view, std::string *why) {
    if (!live()) {
        if (why) *why = stopped_ ? "Intake is quitting." : "Intake is still starting.";
        return false;
    }
    return controller_->open(mode, defaults, std::move(view), why);
}

void SetupSession::shown(SetupMode mode) const {
    logDebug(std::string("setup: sheet opened (") + (mode == SetupMode::Full ? "set up" : "build maps") + ")");
}

void SetupSession::settingsChanged() {
    if (controller_) controller_->settingsChanged();
}

void SetupSession::shutdown() {
    if (stopped_) return;
    stopped_ = true;
    if (controller_) controller_->shutdown();
}

// --- the sheet's events ---

void SetupSession::continuePressed() {
    if (const auto c = live()) c->continuePressed();
}

void SetupSession::back() {
    if (const auto c = live()) c->back();
}

void SetupSession::closePressed() {
    if (const auto c = live()) c->closePressed();
}

void SetupSession::checkAgain() {
    if (const auto c = live()) c->checkAgain();
}

void SetupSession::createPressed() {
    if (const auto c = live()) c->createPressed();
}

void SetupSession::buildPressed() {
    if (const auto c = live()) c->buildPressed();
}

void SetupSession::setSpec(const SetupSpec &spec) {
    if (const auto c = live()) c->setSpec(spec);
}

void SetupSession::setJournalPath(const std::string &path) {
    if (const auto c = live()) c->setJournalPath(path);
}

void SetupSession::setRulesDir(const std::string &path) {
    if (const auto c = live()) c->setRulesDir(path);
}

JL_COMPONENT_END
