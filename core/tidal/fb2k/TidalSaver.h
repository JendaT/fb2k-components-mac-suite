//
//  TidalSaver.h
//
//  The saver of the running component
//

#pragma once

#include "tidal/LibrarySaver.h"

JL_COMPONENT_BEGIN(tidal)

/// The one of this run. Main thread.
LibrarySaver &librarySaver();

/// The settings, foobar2000's tag writer and playlists, and the platform's
/// question.
SaverHost saverHost(std::shared_ptr<Files> files, std::shared_ptr<Processes> processes, NameOrder comesBefore);

JL_COMPONENT_END
