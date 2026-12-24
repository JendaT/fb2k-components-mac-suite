//
//  SimPlaylistShellPreview.h
//  foo_simplaylist_mac
//
//  The drawing of JL Shell's default layout on Preferences' Try JL Shell card (P16): core/simplaylist/ShellPreviewLayout.h's layout
//  drawn in vectors with system colours, so it follows light and dark mode and is sharp at any size. The window (the
//  shell's Glass canvas, its outline, the three buttons), the panels filled and outlined with the shell's corner radius,
//  the bar, and their decoration: playlist names with one highlighted, playlist rows with the playing one in the accent
//  colour, the page switcher and the pane's toggle, biography lines, the transport buttons, and a waveform played in the
//  accent colour to about a third. A panel whose component isn't installed is drawn dashed and empty (R2).
//
//  SimPlaylistShellPreviewView draws it in its bounds, with the panels named when labelled: each name centred on a small
//  plate in its panel, "(not installed)" under a dashed one's (after it, on one line, in the bar's slots), the page titles
//  in the switcher's segments, and under SimPlaylist where Album Art is. Its accessibility description names them too.
//
//  SimPlaylistShellPreviewButton is the card's small drawing (176 x 110 there): a borderless button with no title that
//  draws it unlabelled, its tooltip and accessibility label "JL Shell's default layout. Click to enlarge.", a pointing
//  hand over it. A click shows its popover, transient, under it: the labelled drawing 600 x 375 and the caption under
//  it; a second click closes it. A button in no window (a page laid out offscreen) shows nothing. The card closes the
//  popover before it is laid out again (R5), as that takes the button off the page.
//
//  No SDK (Scripts/check_sdk_free.sh): AppKit and pure Core headers only. Tested offscreen, with no window, by
//  Tests/SimPlaylistShellPreviewTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/ShellPreviewLayout.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

// The enlarged drawing's size in the popover, and the space around it.
extern const NSSize SimPlaylistShellPreviewLargeSize;  // 600 x 375
extern const CGFloat SimPlaylistShellPreviewInset;     // 14

@interface SimPlaylistShellPreviewView : NSView
- (instancetype)initWithFrame:(NSRect)frame
                    installed:(simplaylist::shell_preview::Installed)installed
                     labelled:(BOOL)labelled NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
@property (nonatomic, readonly) simplaylist::shell_preview::Installed installed;
@property (nonatomic, readonly) BOOL labelled;
@end

@interface SimPlaylistShellPreviewButton : NSButton
- (instancetype)initWithFrame:(NSRect)frame installed:(simplaylist::shell_preview::Installed)installed;
@property (nonatomic, readonly) simplaylist::shell_preview::Installed installed;
// Made on first use, then the same object: its content view holds the labelled drawing and the caption under it.
@property (nonatomic, readonly) NSPopover *popover;
// The button's action: the popover under it, or closed when it shows.
- (void)togglePopover:(nullable id)sender;
// Closes the popover at once when it shows; nothing otherwise.
- (void)closePopover;
@end

NS_ASSUME_NONNULL_END
