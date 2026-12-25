//
//  PanelParts.h
//
//  The component's parts a panel works with, which its Main makes once and hands to every makePanelController (PanelView.h).
//  Each outlives every panel. Main thread.
//

#pragma once

#include "common/Services.h"
#include "simplaylist/ArtCacheEngine.h"
#include "simplaylist/ColumnStore.h"
#include "simplaylist/ListInput.h"
#include "simplaylist/Notices.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/PlaylistKindsReader.h"
#include "simplaylist/QuitGate.h"
#include "simplaylist/fb2k/BrowsingVerbs.h"
#include "simplaylist/fb2k/PanelCallbacks.h"
#include "simplaylist/fb2k/ProfileLayouts.h"

#include <functional>
#include <memory>

JL_COMPONENT_BEGIN(simplaylist)

struct PanelParts {
    Services services;               // clock, executor, files, settings, text and prompts at least
    ListKeys keys;
    unsigned copiesDrop = ModAlt;    // held while tracks are dropped: they are copied, not moved
    QuitGate *closing = nullptr;     // the process's
    Notices *notices = nullptr;
    columns::Store *columns = nullptr;
    art::ArtCacheEngine *covers = nullptr;
    PanelCallbacks *callbacks = nullptr;
    BrowsingVerbs *browsing = nullptr;
    PlaylistKindsReader *kinds = nullptr;
    ProfileLayouts *layouts = nullptr;
    std::function<std::shared_ptr<PlaylistEditHost>()> host;   // one for each panel
};

JL_COMPONENT_END
