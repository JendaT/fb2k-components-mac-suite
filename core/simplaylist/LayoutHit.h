//
//  LayoutHit.h
//  foo_simplaylist_mac
//
//  What the layout cache answers for a playlist, and how that stands against the metadb: between the cache and the
//  viewport session, which decides by it whether a list goes up as it is.
//

#pragma once

#include "GroupLayout.h"
#include "common/Base.h"

#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)

// An epoch no entry is ever clean at: the process's metadb epoch starts at 1 (fb2k/ProfileLayouts.h). A put at
// it says the layout isn't known to be right at any epoch, such as one built on a hit still to be validated.
constexpr uint64_t kNoMetadbEpoch = 0;

// How an entry stands against the epoch a lookup asks at (speed design 8.5, S21). Clean: put at that
// epoch, and not marked since the tracks its put went by were read, so a switch back to it needs no
// snapshot, fingerprint or validation. Otherwise, why not: read from its file this session and not put
// since, whatever else holds, as a file never says what it was validated at; marked by an item event
// after that read, which wins when the epoch has moved too; or put at another epoch.
enum class LayoutFreshness : uint8_t { Clean = 1, FromFile = 2, Marked = 3, OtherEpoch = 4 };

struct LayoutHit {
    GroupLayoutPtr layout;
    LayoutFreshness freshness = LayoutFreshness::FromFile;
    bool clean() const { return freshness == LayoutFreshness::Clean; }
};

JL_COMPONENT_END
