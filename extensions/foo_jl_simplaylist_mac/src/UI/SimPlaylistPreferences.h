//
//  SimPlaylistPreferences.h
//  foo_simplaylist_mac
//
//  Preferences page for SimPlaylist: what the list looks like. What it does is on the Behavior page
//  (UI/SimPlaylistBehaviorPreferences.h).
//

#pragma once

#import <Cocoa/Cocoa.h>

#if defined(__cplusplus)
#include "simplaylist/PatternWarnings.h"
#include "../Core/CoreNames.h"
#endif
#if SIMPLAYLIST_PROBE && defined(__cplusplus)
#include "../Core/ShellTrialCard.h"
#endif

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistPrefsControls;

@interface SimPlaylistPreferencesController : NSViewController

// What a pattern field's line and note row say of its pattern (core/simplaylist/PatternWarnings.h), for this page's fields and the
// Behavior page's: the typo warning, the note for that use, the replace button's title. nil for none.
+ (nullable NSString *)warningForPattern:(NSString *)pattern;
+ (nullable NSString *)replaceTitleForPattern:(NSString *)pattern;
#if defined(__cplusplus)
+ (nullable NSString *)noteForPattern:(NSString *)pattern use:(simplaylist::PatternUse)use;
#endif

#if SIMPLAYLIST_PROBE
// The page's controls as laid out (UI/SimPlaylistPrefsPage.h), for the probe's prefs trial: nil until the view loads.
- (nullable SimPlaylistPrefsControls *)probeControls;
#if defined(__cplusplus)
// Try JL Shell laid out from these inputs instead of the trial's files, the shell's services and this page's last action,
// so the probe can show the card in every mode (p9-design P9-10's Sandbox part); nullptr goes back to them. gate: -1 shows
// the install gate as jl_dependency says, 0 none, 1 the gate whatever its state. Reads and writes nothing else.
- (void)probeShowShellCardInputs:(nullable const simplaylist::ShellCardInputs *)inputs gate:(int)gate;
// What the card goes by now: the probe's inputs while it set some, otherwise the trial's files, the shell's services and
// this page's last action, read as the card reads them (no write).
- (simplaylist::ShellCardInputs)probeShellCardInputs;
#endif
// Whether the card shows the install gate now: the probe's override while it set one, otherwise jl_dependency's state as
// it last posted. Reads only.
- (BOOL)probeShellGateWanted;
#endif

@end

// Opens the preferences window at SimPlaylist's page (ui_control::show_preferences): a bound panel's Preferences item.
// Main thread.
void SimPlaylistShowPreferencesPage(void);

// SimPlaylist's page's GUID as text, "{...}": the page jl_dependency reopens after an install and restart.
NSString *SimPlaylistPreferencesPageGUIDString(void);

NS_ASSUME_NONNULL_END
