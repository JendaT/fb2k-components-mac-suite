//
//  PanelPartsService.h
//  foo_simplaylist_mac
//
//  The component's parts as core's panel controller takes them (core/simplaylist/fb2k/PanelParts.h): the same ones the
//  panels here use, the Mac's keys and services. Main thread.
//

#pragma once

#include "../fb2k_sdk.h"
#include "simplaylist/fb2k/PanelParts.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

// Made at the first call, which makes the art cache too, as a panel's load does.
JL_HIDDEN std::shared_ptr<const jl::simplaylist::PanelParts> panelParts();

}  // namespace simplaylist
