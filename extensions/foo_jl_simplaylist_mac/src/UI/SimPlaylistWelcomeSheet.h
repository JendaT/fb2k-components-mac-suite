//
//  SimPlaylistWelcomeSheet.h
//  foo_simplaylist_mac
//
//  The welcome sheet (p8-design 4.2, 4.4, Z5, with L1's one wording): two optional choices, how double-click plays
//  (Classic or Browsing, one radio pair for jl.browsing.enabled, P8-2) and the look (the display style, and the row size, or
//  the tile size in Grid), then Skip or Done. Built in code, frame-based, 480 pt wide, from Core/WelcomeSheetPolicy.h's
//  texts and Core/DisplayStyleOptions.h's titles. It holds the values its controls show and says how it ended; it reads
//  and writes no setting. Integration/WelcomeCoordinator.mm takes the snapshot, preselects from it, attaches the sheet and
//  writes what the answer calls for (Core/WelcomeSheetPolicy.h's welcomeWrites).
//
//  Keys (4.4): Return is Done, the default button. Escape and Command-period are Skip: the Skip button's Escape key
//  equivalent, Command-period among the window's key equivalents, and cancelOperation:. The first responder starts on the
//  selected radio button. A button's action knows whether a key sent it: the window counts the key events it is handling.
//
//  No SDK (Scripts/check_sdk_free.sh). Tested offscreen, with no window server needed beyond NSApplication, by
//  Tests/SimPlaylistWelcomeSheetTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/WelcomeSheetPolicy.h"

NS_ASSUME_NONNULL_BEGIN

// How the sheet's answer came.
typedef NS_ENUM(NSInteger, SimPlaylistWelcomeVia) {
    SimPlaylistWelcomeViaKey,     // Return, Escape, Command-period
    SimPlaylistWelcomeViaButton,  // a click on Done or Skip
    SimPlaylistWelcomeViaQuit,    // Closed: the app quit with the sheet up
    SimPlaylistWelcomeViaWindow,  // Closed: its window closed with the sheet up (L8)
};

// The sheet's end: the outcome, what the controls held then, and how it came. Called once, on main. For Closed the values
// count for nothing.
typedef void (^SimPlaylistWelcomeCompletion)(simplaylist::WelcomeOutcome outcome, simplaylist::WelcomeValues values,
                                             SimPlaylistWelcomeVia via);

@interface SimPlaylistWelcomeSheet : NSWindowController

// The controls preselected with values, as the controls can hold them (Core/WelcomeSheetPolicy.h's welcomePreselection:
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

// Ended, by any outcome.
@property (nonatomic, readonly) BOOL ended;
// What the controls hold now.
@property (nonatomic, readonly) simplaylist::WelcomeValues values;

// The controls, for the tests and the probe. The size pop-up's label, titles and value follow the style
// (welcomeSizeControl).
@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) NSTextField *introLabel;
@property (nonatomic, readonly) NSTextField *playingHeading;
@property (nonatomic, readonly) NSButton *classicRadio;
@property (nonatomic, readonly) NSTextField *classicNote;
@property (nonatomic, readonly) NSButton *browsingRadio;
@property (nonatomic, readonly) NSTextField *browsingNote;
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
// The controls set as clicks set them, each control's action sent: the radio pair, the style, then item size of the size
// pop-up the style shows. NO, with nothing changed, for a style the Style pop-up doesn't offer or a size outside 0-2.
- (BOOL)probeChooseBrowsing:(BOOL)browsing style:(long)style size:(long)size;
// A key-down of Return or Escape sent through the sheet's window (-sendEvent:), as the keyboard's arrives there.
- (void)probePressReturn;
- (void)probePressEscape;
// The content view drawn into a PNG at path: fixed texts, no playlist data. YES when written.
- (BOOL)probeRenderPNG:(NSString *)path;
@end
#endif

NS_ASSUME_NONNULL_END
