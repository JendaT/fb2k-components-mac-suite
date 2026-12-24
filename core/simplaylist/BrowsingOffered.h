//
//  BrowsingOffered.h
//  foo_simplaylist_mac
//
//  Whether this build offers Browsing. 2.0 hid it (D250, p9-design P9-1 and N1): with this false the play router reads
//  its switch, jl_router::kModeKey, as a probe's value when there is one and as 0 otherwise (Core/BrowsingPrefs.h,
//  effectiveBrowsingMode), so no stored value turns it on; a role panel's band has no [Turn On...] (Core/RoleBandText.h);
//  and Preferences has no Browsing box. Unified search brings it back (2.1, U2-2, design 4.2): the stored value counts, the
//  band offers [Turn On...], and Preferences has the "Browsing and Search" card.
//
//  Includes nothing: BrowsingPrefs.h includes RolePanelPlan.h, which includes RoleBandText.h, and both need this.
//  Flipping it is a conscious edit: Tests/BrowsingPrefsTests.cpp checks its value.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

inline constexpr bool kBrowsingOffered = true;

JL_COMPONENT_END
