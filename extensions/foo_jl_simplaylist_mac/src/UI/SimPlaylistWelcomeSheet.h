//
//  SimPlaylistWelcomeSheet.h
//  foo_simplaylist_mac
//
//  The welcome sheet (p8-design 4.2, 4.4, Z5, with L1's one wording; p9-design P9-2): one optional choice, the look (the
//  display style, and the row size, or the tile size in Grid), then Skip or Done. Browsing is hidden (D250), so the sheet
//  has no Double-click choice. Built in code, frame-based, 480 pt wide, from core/simplaylist/WelcomeSheetPolicy.h's texts and
//  core/simplaylist/DisplayStyleOptions.h's titles. It holds the values its controls show, says when the user changes them and how it
//  ended; it reads and writes no setting. Integration/WelcomeCoordinator.mm takes the snapshot, preselects from it,
//  attaches the sheet, previews each change on the panels (D310) and writes what the answer calls for
//  (core/simplaylist/WelcomeSheetPolicy.h's welcomeWrites).
//
//  Keys (4.4): Return is Done, the default button. Escape and Command-period are Skip: the Skip button's Escape key
//  equivalent, Command-period among the window's key equivalents, and cancelOperation:. The first responder starts on the
//  Style pop-up. A button's action knows whether a key sent it: the window counts the key events it is handling. AppKit
//  gives the default button its Return only while the window is key: it clears it when the window is ordered in or
//  resigns key and gives it back when the window becomes key, so a sheet that isn't key reads Done with no key equivalent
//  (D303).
//
//  No SDK (Scripts/check_sdk_free.sh). Tested offscreen, with no window server needed beyond NSApplication, by
//  Tests/SimPlaylistWelcomeSheetTests.mm; its attached rows begin the sheet on a parent window that is never shown, with
//  the sheet's window off every screen.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/WelcomeSheetPolicy.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

// How the sheet's answer came: WelcomeVia's.
typedef NS_ENUM(NSInteger, SimPlaylistWelcomeVia) {
    SimPlaylistWelcomeViaKey = (NSInteger)simplaylist::WelcomeVia::Key,
    SimPlaylistWelcomeViaButton = (NSInteger)simplaylist::WelcomeVia::Button,
    SimPlaylistWelcomeViaQuit = (NSInteger)simplaylist::WelcomeVia::Quit,
    SimPlaylistWelcomeViaWindow = (NSInteger)simplaylist::WelcomeVia::Window,
};

// The sheet's end: the outcome, what the controls held then, and how it came. Called once, on main. For Closed the values
// count for nothing.
typedef void (^SimPlaylistWelcomeCompletion)(simplaylist::WelcomeOutcome outcome, simplaylist::WelcomeValues values,
                                             SimPlaylistWelcomeVia via);

// A control changed (D310): what the controls hold now. On main.
typedef void (^SimPlaylistWelcomeChange)(simplaylist::WelcomeValues values);

@interface SimPlaylistWelcomeSheet : NSWindowController

// The controls preselected with values, as the controls can hold them (core/simplaylist/WelcomeSheetPolicy.h's welcomePreselection:
// a style no item offers shows List, a row size outside 0-2 Normal, and a tile size is clamped to 0-2).
- (instancetype)initWithValues:(simplaylist::WelcomeValues)values NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithWindow:(nullable NSWindow *)window NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;

// Attaches the sheet to parent, window-modal, and keeps completion for its end. With a nil parent nothing is attached: the
// sheet answers its keys and buttons offscreen, as the tests drive it. Once: a later call, or one after the end, does
// nothing.
- (void)beginOnWindow:(nullable NSWindow *)parent completion:(SimPlaylistWelcomeCompletion)completion;

// Ends it as Closed, via SimPlaylistWelcomeViaQuit or SimPlaylistWelcomeViaWindow. The completion has run when this returns.
// Nothing once it has ended.
- (void)endClosedVia:(SimPlaylistWelcomeVia)via;

// Done and Skip, as their buttons send them.
- (IBAction)done:(nullable id)sender;
- (IBAction)skip:(nullable id)sender;

// Called after each action of the Style or size pop-up, a click's or the probe's, with what the controls hold then, until
// the sheet ends; never for the preselection. The coordinator previews it on the panels (D310). It holds the block: a
// block that refers to the sheet holds it weakly.
@property (nonatomic, copy, nullable) SimPlaylistWelcomeChange changeHandler;

// Ended, by any outcome.
@property (nonatomic, readonly) BOOL ended;
// What the controls hold now.
@property (nonatomic, readonly) simplaylist::WelcomeValues values;

// The controls, for the tests and the probe. The size pop-up's label, titles and value follow the style
// (welcomeSizeControl).
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSTextField *introLabel;
@property (nonatomic, readonly) NSTextField *lookHeading;
@property (nonatomic, readonly) NSTextField *styleLabel;
@property (nonatomic, readonly) NSPopUpButton *stylePopup;
@property (nonatomic, readonly) NSTextField *sizeLabel;
@property (nonatomic, readonly) NSPopUpButton *sizePopup;
@property (nonatomic, readonly) NSTextField *footerLabel;
@property (nonatomic, readonly) NSButton *skipButton;
@property (nonatomic, readonly) NSButton *doneButton;

@end

#if SIMPLAYLIST_PROBE
// What the probe's welcome trial (Z6) drives, and the only way it drives the sheet. Compiled out of normal builds.
@interface SimPlaylistWelcomeSheet (OpenPathProbe)
// The controls set as clicks set them, each control's action sent: the style, then item size of the size pop-up the style
// shows. NO, with nothing changed, for a style the Style pop-up doesn't offer or a size outside 0-2.
- (BOOL)probeChooseStyle:(long)style size:(long)size;
// A key-down of Return or Escape sent through the sheet's window (-sendEvent:), as the keyboard's arrives there. Before
// Return, on a window that isn't key (the sandbox's host runs in the background), the step AppKit takes for the default
// button when the window becomes key, which gives back the Return it parks while the window isn't (D303). Return then
// clicks Done itself, as a key, when the event didn't end the sheet and Done was what Return presses before it (D292),
// and says what it found as key=value words for the probe's welcome_return note.
- (NSString *)probePressReturn;
- (void)probePressEscape;
// The content view drawn into a PNG at path: fixed texts, no playlist data. YES when written.
- (BOOL)probeRenderPNG:(NSString *)path;
@end
#endif

NS_ASSUME_NONNULL_END
