//
//  NmlLocation.h
//  foo_plorg
//
//  Where a track of Traktor's collection is.
//

#pragma once

#include "common/Base.h"

#include <string>

JL_COMPONENT_BEGIN(plorg)

// Where Traktor says a file is, XML-decoded but otherwise as stored:
// volume "Disk", dir "/:folder/:sub/:", file "01 Track.flac".
struct NmlLocation {
    std::string volume, volumeId, dir, file;
    std::string key() const { return volume + dir + file; }  // a playlist's PRIMARYKEY
};

JL_COMPONENT_END
