//
//  TidalBrowser.h
//
//  The browser panel's model in the running component. Main thread only.
//

#pragma once

#include "tidal/BrowserModel.h"

JL_COMPONENT_BEGIN(tidal)

/// One for a panel. `memory` is where the platform's panel keeps its last
/// search.
std::shared_ptr<BrowserModel> makeBrowserModel(SearchMemory memory);

JL_COMPONENT_END
