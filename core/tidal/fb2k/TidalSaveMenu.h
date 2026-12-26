//
//  TidalSaveMenu.h
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/LibrarySaver.h"

JL_COMPONENT_BEGIN(tidal)

/// The registered commands save with librarySaver().
service_ptr_t<contextmenu_item> makeSaveMenu(LibrarySaver &saver);

JL_COMPONENT_END
