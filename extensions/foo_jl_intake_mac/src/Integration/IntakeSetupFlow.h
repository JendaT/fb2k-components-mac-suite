//
//  IntakeSetupFlow.h
//  foo_jl_intake
//
//  The setup sheet in foobar2000 (doc 04 "Setup"): core's SetupSession wired
//  to what the Mac has:
//   - the CLI: serviceSetupConfig (the CLI path, else the bundled CLI even
//     while "Use the bundled CLI" is off);
//   - the lane: LaneRuns::acquireSetupLane / LaneRuns::releaseLane,
//     LaneRuns::whyNoBootstrap, LaneRuns::setSetupHold;
//   - the settings: what Create writes goes out as
//     IntakeSettingsDidChangeNotification with
//     setupFlowNotificationObject(), so the preferences page can tell the
//     flow's change from its own and read its fields again; the same
//     notification from any object stops a running build when Intake was
//     turned off or the rules folder changed;
//   - the status bar's activity hub, the refresh after a build
//     (serviceRefreshAfterCommand), the income folders, the mount table;
//   - IntakeStatusDidChangeNotification whenever setupFlowBusy() or
//     setupFlowBusyText() changes, so card 2 shows or leaves row 2.
//
//  setupFlowOpen builds the window (UI/IntakeSetupSheet), which reports its
//  clicks and edits to the session, and shows it as a sheet.
//
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include <string>

#include "../Core/IntakeNames.h"
#include "intake/IntakeSetupController.h"

namespace intake JL_HIDDEN {

// ActionMenu::start, next to tagFlowInit: starts the session, which
// deletes the spec files (setupspec-<pid>-<serial>.json) of processes no
// longer alive from `outputDirectory`, on its queue.
void setupFlowInit(const std::string &outputDirectory);

// The preferences page's Set Up… and Build Maps…: a sheet on `host` (the
// Preferences window). False with `why` without a host window and whenever
// the session refuses (SetupSession::open, which has `defaults` too).
bool setupFlowOpen(NSWindow *host, SetupMode mode, const SetupDefaults &defaults, std::string *why = nullptr);

// ActionMenu::shutdown, next to tagFlowShutdown: ends the sheet without a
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
