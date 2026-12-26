//
//  OwnDrag.h
//
//  The drag that is going on from one of this process's panels, for whichever of them it is dropped on. It ends with
//  PanelInput::dragEnded, also of a panel that has closed meanwhile, or with the quit. Main thread.
//

#pragma once

#include "simplaylist/PanelCommands.h"

#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

struct OwnDrag {
    std::optional<DragCapture> capture;
    bool fromBrowser = false;   // which gives up no track to a move
};
inline OwnDrag &ownDrag() {
    static OwnDrag &drag = *new OwnDrag();   // never destroyed: tracks must not be let go of at exit
    return drag;
}

JL_COMPONENT_END
