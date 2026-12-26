//
//  SimPlaylistHeaderBar.h
//  foo_simplaylist_mac
//
//  Draws the column header core/simplaylist/HeaderBarModel.h plans.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"

NS_ASSUME_NONNULL_BEGIN

namespace jl::simplaylist { struct HeaderPlan; }

// The header by core's plan (core/simplaylist/HeaderBarModel.h), into the flipped view whose bounds these are.
void SimPlaylistDrawHeader(const jl::simplaylist::HeaderPlan &plan, NSRect bounds, fb2k_ui::SizeVariant size,
                           fb2k_ui::AccentMode accent, BOOL glass, BOOL finish);
// The sort's mark as the header draws it.
NSImage *_Nullable SimPlaylistSortChevron(BOOL descending);

NS_ASSUME_NONNULL_END
