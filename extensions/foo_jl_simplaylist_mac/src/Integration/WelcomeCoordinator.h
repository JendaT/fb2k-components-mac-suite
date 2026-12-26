//
//  WelcomeCoordinator.h
//  foo_simplaylist_mac
//
//  When the welcome sheet shows, on which window, and what its answer writes (p8-design 4.1, 4.3, Z5, with L2 and L8;
//  p9-design P9-2). The rules are core/simplaylist/WelcomeSheetPolicy.h's; the sheet is UI/SimPlaylistWelcomeSheet.h. This side reads
//  the stored values, attaches the sheet, writes, posts and notes. It asks only about the look: no Browsing switch is read
//  or written here, and nothing calls the play router (D250).
//
//  At the first landed() of any panel it reads welcome_seen once, pin-aware. Answered (or quitting): nothing more for
//  the rest of the process, so an answered profile pays that one int read. Unanswered: it remembers each panel's view
//  as it lands (weak, in the order seen) and checks 1 s later, then again 0.3 s after another landed() (a panel added
//  mid-session), a remembered panel's view shown again (SimPlaylistViewRevealedNotification: a hidden shell page
//  selected, or a tab put back into its window, neither of which opens a playlist, so neither lands), a remembered
//  window's key, deminiaturize or sheet end, the app's activation, or the end of a full-screen transition; a check
//  takes the key window's first visible panel, else the first visible one, and waits while that window has a sheet or
//  is entering or leaving full screen, or an app-modal session runs. One sheet, once per process, on that panel's
//  window (view.window, never the main or key window).
//
//  Done and Skip write, in one configStore transaction, what welcomeWrites says against the values read when the sheet
//  showed (L8): the display keys as Preferences stores them, welcome_seen last. Each write is read back; the first that doesn't read back
//  stops the rest, so welcome_seen isn't written and the sheet shows again next launch. One SettingsChanged post after a
//  display key. The sheet's window closing with it up (NSWindowWillCloseNotification on that window) ends it as Closed,
//  nothing written, and it may show again this session. Quitting with it up ends it as Closed, nothing written. Neither
//  this nor the sheet makes a playlist_manager call.
//
//  The live preview (D310): each change of the sheet's controls gives a look (core/simplaylist/WelcomeSheetPolicy.h's
//  welcomePreviewLook: what Done would write for them against the snapshot), and when it differs from the last, every panel
//  is given it (SimPlaylistController's welcomePreviewShow:): the panels that follow the global style and are in view begin
//  the Display Style menu's preview session and show it over the stored settings, at their pin, with nothing written; a
//  panel pinned by jl_style keeps its own style (W8); a panel that comes or goes while the sheet is up joins at the next
//  change or leaves nothing behind. A SettingsChanged meanwhile keeps the look over what's stored. At the end, Done writes
//  as above and then keeps the previews (the settings as now stored hold the look, so nothing is drawn again); Skip,
//  Escape, closing and the quit revert them, write nothing more than above, and at the quit before the panels save their
//  positions. The same for Preferences' sheet.
//
//  Preferences shows the sheet again (Z7, p8-design 4.6): showWelcomeFromPreferences puts the same sheet on the Preferences
//  window, whatever the automatic one has done, preselected from the values read then (the snapshot its writes go by, as
//  above). Its answer writes only what the user moved, and welcome_seen only while it isn't answered (so a sheet answered
//  from Preferences before the automatic one ever showed counts as answered). An answer there ends the automatic sheet's
//  watch for the process, as the automatic sheet's own answer does; the Preferences window closing with it up writes nothing
//  and leaves that watch as it was. One sheet at a time: while either is up, the button brings that sheet's window to the
//  front instead. The page's completion runs at the sheet's end, after its writes, except at the quit.
//
//  Main thread. All of this but the windows is core/simplaylist/WelcomeFlow.h. Tested in Tests/WelcomeCoordinatorTests.mm,
//  with the flow alone in core/simplaylist/tests/WelcomeFlowTests.cpp, the rules in WelcomeSheetPolicyTests.cpp there and
//  the sheet in Tests/SimPlaylistWelcomeSheetTests.mm.
//
//  In a probe build the probe pins welcome_seen to 1 unless the plan unpins it (docs/OPEN_PATH_PROBE.md, "Welcome sheet"),
//  so no run sees the sheet by chance, and these notes are kept for the probe's next flush, which writes them with the
//  time each came: "# welcome_check reason=", "# welcome_shown" (kind=auto, or kind=prefs for Preferences' sheet) and
//  "# welcome_end" (after which the probe adds the writes it saw in between, "# welcome_writes"). Z6's welcome trial drives the sheet through probeWelcomeSheet; with the plan's
//  welcome_fault, Skip also writes display_size, the trial's negative control (spl_probe::welcomeFaultExtraWrite).
//

#pragma once

#import <Cocoa/Cocoa.h>

@class SimPlaylistView;
#if SIMPLAYLIST_PROBE
@class SimPlaylistWelcomeSheet;
#endif

namespace simplaylist {

// From SimPlaylistPanelSide::landed(), last: a panel's open has landed. Main.
void welcomeNoteLanded(SimPlaylistView *view);

// From Preferences' "Welcome Sheet..." button (Z7, p8-design 4.6): the sheet on parent, the Preferences
// window, preselected from the values as they are now; done runs once it has ended, after its writes, so the page reloads
// the controls of the keys it writes (Preferences isn't refreshed otherwise while open, D198). With a sheet already up, the
// automatic one or an earlier one from here, no second one: that sheet's window comes to the front, and done runs at that
// sheet's end. Nothing, and no done, once quitting, with no parent, or while parent has another sheet. At the quit a sheet
// up ends with nothing written and done doesn't run. Main.
void showWelcomeFromPreferences(NSWindow *parent, dispatch_block_t done);

// From SimPlaylistCallbackManager::shutdownCallbacks, once the shutdown gate has closed: a sheet up, the automatic one or
// Preferences', ends as Closed, with nothing written, and nothing more is checked or shown. Main.
void stopWelcome();

#if SIMPLAYLIST_PROBE
// The sheet while it's up, nil otherwise: what the probe's welcome trial (Z6) drives. Main.
SimPlaylistWelcomeSheet *probeWelcomeSheet();
#endif

}  // namespace simplaylist
