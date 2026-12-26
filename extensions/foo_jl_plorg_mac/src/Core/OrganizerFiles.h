//
//  OrganizerFiles.h
//  foo_plorg_mac
//
//  The disk as the organizer's commands use it, apart from the controller so
//  that a test can use the same.
//

#pragma once

#include "PlorgCore.h"
#include "../../../../shared/mac/Services.h"

JL_COMPONENT_BEGIN(plorg)

// An exported tree has the name on the disk that NSString would give it.
inline std::shared_ptr<Files> organizerFiles() { return decomposing(makeFiles()); }

JL_COMPONENT_END
