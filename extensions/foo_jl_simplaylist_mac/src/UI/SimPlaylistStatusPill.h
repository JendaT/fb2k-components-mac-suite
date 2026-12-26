//
//  SimPlaylistStatusPill.h
//  foo_simplaylist_mac
//
//  Draws the status pill core/simplaylist/StatusViews.h plans: another component's one line of status in a small capsule at
//  a playlist panel's bottom right. Its colours and its bar also draw the popover's rows (SimPlaylistStatusPopover.h).
//
//  SDK-free: Scripts/check_sdk_free.sh compiles it alone.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/StatusViews.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

// What the pill and the popover's rows draw with. A colour is new on each call, so it resolves with the appearance current
// where it is used.
NSColor *SimPlaylistStatusColor(simplaylist::status::Tint tint) JL_HIDDEN;
// The track in the separator colour, then what is done, both blended over what is there.
void SimPlaylistStatusDrawBar(const simplaylist::status::BarPiece &bar) JL_HIDDEN;
// The capsule and its line, into the flipped view whose bounds these are.
void SimPlaylistStatusDrawPill(const simplaylist::status::PillPlan &plan, NSRect bounds) JL_HIDDEN;

NS_ASSUME_NONNULL_END
