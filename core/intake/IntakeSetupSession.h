//
//  IntakeSetupSession.h
//  foo_jl_intake
//
//  The setup sheet's place in foobar2000 (doc 04 "Setup"): one
//  SetupController from start-up to quit, wired to
//   - the lane: the token of the real `init` (LaneHolder::Mutating) or of
//     `bootstrap` (LaneHolder::Bootstrap);
//   - the settings: rules_dir, cli_path and use_bundled_cli as saved; Create
//     writes rules_dir (and use_bundled_cli when the CLI path is empty), then
//     tells the host;
//   - the console (setup: lines) and the status bar (ActivityKind::BuildMaps,
//     its done line with the collection count);
//   - statusChanged whenever busy() or busyText() changes, so card 2 shows
//     or leaves row 2.
//
//  It is also what the sheet reports to: its events go to the controller,
//  and after shutdown() nowhere.
//
//  Main thread only. A real init may still end after shutdown() and then
//  finishes its own bookkeeping here, without settings steps: the session
//  and what its host reaches stay alive until foobar2000 is gone.
//

#pragma once

#include "common/Base.h"
#include "common/Settings.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "intake/IntakeActivity.h"
#include "intake/IntakeSetupController.h"
#include "intake/IntakeSetupSheetModel.h"

JL_COMPONENT_BEGIN(intake)

struct SetupSessionHost {
    // SetupHost's of the same names.
    std::function<bool(CliConfig &config, std::string &why)> setupConfig;
    std::function<std::string()> whyNoBootstrap;
    std::function<void(bool on)> setHold;
    std::function<void()> refresh;
    std::function<std::vector<std::string>()> incomeFolders;
    std::function<std::vector<MountEntry>()> mounts;
    // The lane's token, 0 with `why` when busy; and its release.
    std::function<std::uint64_t(LaneHolder holder, std::string &why)> acquireLane;
    std::function<void(std::uint64_t token)> releaseLane;
    // The component's own, which outlives the session.
    SettingsStore *settings = nullptr;
    // Create has written settings: everybody reads them again, and those
    // told know that it was this flow (not the preferences page's own change).
    std::function<void()> settingsWritten;
    std::function<void()> statusChanged;
    // The status bar's hub.
    std::function<void(const std::string &key, ActivityKind kind)> activityBegin;
    std::function<void(const std::string &key, const ActivityResult &result, std::optional<std::size_t> count)>
        activityEnd;
};

class SetupSession final : public SetupSheetEvents {
public:
    explicit SetupSession(SetupSessionHost host);

    // Once, at start-up: makes the controller and deletes the spec files of
    // processes no longer alive from `outputDirectory`. False, without asking
    // for the services, when it has started already or has shut down.
    bool start(const std::function<SetupServices()> &services, const std::string &outputDirectory);

    // Opens a sheet: `view` renders every model change and closes the window
    // when the flow ends the sheet. False with `why` before start(), after
    // shutdown(), while a sheet is open and while busy(). Full mode:
    // `defaults.rulesDir` is the Rules page's folder
    // (RulesCardState::setUpFolder). MapsOnly: Library and Hi-res come from
    // the last spec of this session; the build goes to the saved rules_dir.
    bool open(SetupMode mode, const SetupDefaults &defaults, SetupView view, std::string *why = nullptr);
    // The window of the sheet just opened is on the screen: a console line.
    void shown(SetupMode mode) const;

    // The settings changed, by whomever: stops a build when Intake was
    // turned off or the rules folder changed.
    void settingsChanged();

    // Quit: ends the sheet without a result, stops version, doctor and
    // bootstrap, leaves a real init alone, releases the hold.
    void shutdown();

    // A real init or a build is running (card 2 row 2), and its line:
    // "Writing the rules to <folder>…" or "Building collection maps…".
    bool busy() const { return controller_ && controller_->busy(); }
    std::string busyText() const { return controller_ ? controller_->busyText() : std::string(); }

    // --- the sheet's events ---
    void continuePressed() override;
    void back() override;
    void closePressed() override;
    void checkAgain() override;
    void createPressed() override;
    void buildPressed() override;
    void setSpec(const SetupSpec &spec) override;
    void setJournalPath(const std::string &path) override;
    void setRulesDir(const std::string &path) override;

private:
    SetupHost controllerHost(const std::string &outputDirectory);
    SetupSettings savedSettings() const;
    void busyChanged();
    // The controller, while the sheet may still talk to it.
    std::shared_ptr<SetupController> live() const { return stopped_ ? nullptr : controller_; }

    SetupSessionHost host_;
    std::shared_ptr<SetupController> controller_;
    std::uint64_t laneToken_ = 0;
    bool lastBusy_ = false;
    std::string lastBusyText_;
    bool stopped_ = false;
};

JL_COMPONENT_END
