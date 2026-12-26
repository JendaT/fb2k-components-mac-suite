//
//  SimPlaylistPanelList.h
//  foo_simplaylist_mac
//
//  The list and the other drawn parts of a panel that core's controller runs (core/simplaylist/fb2k/PanelView.h): each paints
//  what the controller plans and tells it what the mouse, the keys and the system do. SDK. Main thread.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/fb2k/PanelView.h"

#include <memory>

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistDragSource, SimPlaylistStatusPopover;

// A list without a controller, before it is attached and once the panel has gone, draws nothing and takes no input.
@interface SimPlaylistPanelList : NSView

@property (nonatomic) std::shared_ptr<jl::simplaylist::PanelInput> input;
// Whether it paints its own background, and whether a file dragged to Finder moves by default.
@property (nonatomic, assign) BOOL fillsBackground;
@property (nonatomic, assign) BOOL dragMovesFiles;

// A drag of these from the event that is being handled: NO if nothing of it can be dragged.
- (BOOL)beginDragOf:(SimPlaylistDragSource *)source count:(NSUInteger)count;
// One of this process's lists has a drag going on. The pasteboard doesn't say so.
@property (nonatomic, readonly) BOOL dragging;

// The Option key of a drop, in the keyboard's place: the probe's and a test's. nil: the keyboard's.
@property (nonatomic, nullable) NSNumber *optionHeld;
#if SIMPLAYLIST_PROBE
@property (nonatomic, readonly) NSUInteger probeWheels;   // the wheel events it has scrolled by
#endif

// Where a point of the controller's, from the corner of what is seen, lies in the view.
- (NSPoint)documentPoint:(jl::Point)visible;

@end

// The header, the band or the pill.
@interface SimPlaylistPanelPart : NSView

- (instancetype)initWithPart:(jl::simplaylist::PanelPart)part list:(SimPlaylistPanelList *)list NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic) std::shared_ptr<jl::simplaylist::PanelInput> input;
// The band's, hidden without a title.
@property (nonatomic, readonly, nullable) NSButton *button;
// The Browser's Back at the band's left end (S52): grey with nothing to go back to, hidden elsewhere and in a band too narrow
// for both. A click moves no focus.
@property (nonatomic, readonly, nullable) NSButton *backButton;
// Asks the controller for the band's buttons again and draws.
- (void)renew;
#if SIMPLAYLIST_PROBE
@property (nonatomic, readonly) NSUInteger probeDraws;
#endif

@end

NS_ASSUME_NONNULL_END
