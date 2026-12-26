//
//  SimPlaylistRoleBand.h
//  foo_simplaylist_mac
//
//  Draws the band core/simplaylist/RoleBandPlan.h plans: one line at the column header's height above it, which says what a
//  bound panel shows (core/simplaylist/RoleBandText.h). Its background is the column header's, glass and accent included, so
//  the two read as one strip.
//
//  SDK-free: Scripts/check_sdk_free.sh compiles it alone.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"

NS_ASSUME_NONNULL_BEGIN

namespace jl::simplaylist { struct RoleBandPlan; }

// The band by core's plan (core/simplaylist/RoleBandPlan.h), into the flipped view whose bounds these are.
void SimPlaylistDrawBand(const jl::simplaylist::RoleBandPlan &plan, NSRect bounds, fb2k_ui::AccentMode accent, BOOL glass);

NS_ASSUME_NONNULL_END
