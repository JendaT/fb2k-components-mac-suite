//
//  BrowsingOffered.h
//  foo_simplaylist_mac
//
//  Whether this build offers Browsing (D250, p9-design P9-1 and N1). Browsing is built and probe-tested but hidden until
//  unified search fills the Browser: with this false the play router reads its switch, jl_router::kModeKey, as a probe's
//  value when there is one and as 0 otherwise (Core/BrowsingPrefs.h, effectiveBrowsingMode), so no stored value turns it
//  on; a role panel's band has no [Turn On...] (Core/RoleBandText.h); and Preferences has no Browsing box.
//
//  Includes nothing: BrowsingPrefs.h includes RolePanelPlan.h, which includes RoleBandText.h, and both need this.
//  Flipping it is a conscious edit: Tests/BrowsingPrefsTests.cpp checks it is false.
//

#pragma once

namespace simplaylist {

inline constexpr bool kBrowsingOffered = false;

}  // namespace simplaylist
