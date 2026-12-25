//
//  LinkStore.h
//  foo_plorg
//
//  plorg_links.json: the playlist links of one foobar2000 profile.
//

#pragma once

#include "plorg/LinkRecord.h"
#include "plorg/PlorgDisk.h"

#include <string>

JL_COMPONENT_BEGIN(plorg)

enum class LinkLoad {
    Ok,
    Empty,         // no file yet
    OtherProfile,  // the file belongs to another (copied) profile; left as it is
    Damaged,       // not usable; err says why, and where the file was kept
};

// data is empty unless the result is Ok. A damaged file is moved aside to
// path + ".bad" (".bad2", ... when taken). A file that can't be read at all
// also counts as Damaged, but stays where it is.
LinkLoad loadLinks(Files &files, const std::string &path, const std::string &profilePath, LinkStoreData &data,
                   std::string &err);

// Replaces the file in one step, or leaves it as it was and returns false.
// Refuses to replace a file that loadLinks() would not load. Fields a newer
// version wrote are kept.
bool saveLinks(Files &files, PlorgDisk &disk, const std::string &path, const std::string &profilePath,
               const LinkStoreData &data, std::string &err);

JL_COMPONENT_END
