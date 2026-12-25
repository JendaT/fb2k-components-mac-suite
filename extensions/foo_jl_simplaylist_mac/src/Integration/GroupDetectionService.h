//
//  GroupDetectionService.h
//  foo_simplaylist_mac
//
//  core/simplaylist/fb2k/LayoutDetection.h with the process's threads and gate, and its answers after
//  SimPlaylistCallbackManager's flush.
//

#pragma once

#include "../fb2k_sdk.h"
#include "simplaylist/fb2k/LayoutDetection.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

// One per panel.
class GroupDetectionService final : public LayoutDetection {
public:
    GroupDetectionService();
};

}  // namespace simplaylist
