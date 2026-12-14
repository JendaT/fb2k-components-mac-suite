//
//  IntakeSetupFlow.h
//  foo_jl_intake
//
//  The setup sheet's host in foobar2000 (doc 04 "Setup"): one
//  SetupController (Core/IntakeSetupController, which owns the model, the
//  runner for `version`, `doctor`, `init` and `bootstrap`, the call serials,
//  the settings snapshot taken at Create and the auto-scan hold), wired to
//  what needs the SDK or the action state:
//   - the CLI: serviceSetupConfig (the CLI path, else the bundled CLI even
//     while "Use the bundled CLI" is off);
//   - the lane: actionsAcquireSetupLane / actionsReleaseLane (the real
//     `init` as LaneHolder::Mutating, `bootstrap` as LaneHolder::Bootstrap),
//     actionsWhyNoBootstrap, actionsSetSetupHold;
//   - the settings: rules_dir, cli_path and use_bundled_cli read from
//     configStore; Create writes rules_dir (and use_bundled_cli when the CLI
//     path is empty), then posts IntakeSettingsDidChangeNotification with
//     setupFlowNotificationObject(), so the preferences page can tell the
//     flow's change from its own and read its fields again;
//   - IntakeSettingsDidChangeNotification (any object) while a build runs:
//     SIGTERM when Intake was turned off or the rules folder changed;
//   - the console (setup: lines), the status bar (ActivityKind::BuildMaps,
//     its done line with the collection count), the refresh after a build
//     (serviceRefreshAfterCommand), the income folders, the mount table;
//   - IntakeStatusDidChangeNotification whenever setupFlowBusy() or
//     setupFlowBusyText() changes, so card 2 shows or leaves row 2.
//
//  The window (UI/IntakeSetupSheet) is a SetupView: it renders the
//  controller's SetupModel and reports clicks and edits to
//  setupFlowController(). It makes no CLI calls and writes no settings.
//
//  Main thread only.
//

#pragma once

#import <Foundation/Foundation.h>

#include <memory>
#include <string>

#include "../Core/IntakeSetupController.h"

namespace intake {

// actionsStartRunScan, next to tagFlowInit: creates the flow and deletes
// the spec files (setupspec-<pid>-<serial>.json) of processes no longer
// alive from `outputDirectory`, on the flow's queue.
void setupFlowInit(const std::string &outputDirectory);

// Opens a sheet: `view` renders every model change and closes the window
// when the flow ends the sheet. False with `why` before setupFlowInit,
// after setupFlowShutdown, while a sheet is open and while
// setupFlowBusy(). Full mode: `defaults.rulesDir` is the Rules page's
// folder (RulesCardState::setUpFolder). MapsOnly: Library and Hi-res come
// from the last spec of this session; the build goes to the saved
// rules_dir.
bool setupFlowStart(SetupMode mode, const SetupDefaults &defaults, SetupView view, std::string *why = nullptr);

// The controller the sheet reports to (continuePressed, setSpec, ...);
// null before setupFlowInit and after setupFlowShutdown.
std::shared_ptr<SetupController> setupFlowController();

// actionsShutdown, next to tagFlowShutdown: ends the sheet without a
// result, SIGTERMs version, doctor and bootstrap, leaves a real init alone
// (its settings steps do not run), releases the hold.
void setupFlowShutdown();

// A real init or a build is running (card 2 row 2), and its line:
// "Writing the rules to <folder>…" or "Building collection maps…".
bool setupFlowBusy();
std::string setupFlowBusyText();

// The non-nil object the flow posts IntakeSettingsDidChangeNotification
// with.
id setupFlowNotificationObject();

} // namespace intake
