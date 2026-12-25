//
//  LinkStore.h
//  foo_plorg_mac
//
//  plorg_links.json: the playlist links of one foobar2000 profile. Foundation
//  and POSIX only (no foobar2000 SDK), so Scripts/run_tests.sh compiles it
//  standalone.
//

#pragma once

#include "PlorgCore.h"
#include "plorg/LinkRecord.h"

#include <string>

// Hidden, here and around the definitions: a bundle must not export a function
// that has a type of core in its name.
namespace plorg_link JL_HIDDEN {

enum class LinkLoad {
    Ok,
    Empty,         // no file yet
    OtherProfile,  // the file belongs to another (copied) profile; left as it is
    Damaged,       // not usable; err says why, and where the file was kept
};

// data is empty unless the result is Ok. A damaged file is moved aside to
// path + ".bad" (".bad2", ... when taken). A file that can't be read at all
// also counts as Damaged, but stays where it is.
LinkLoad loadLinks(const std::string &path, const std::string &profilePath, LinkStoreData &data,
                   std::string &err);

// Replaces the file in one step, or leaves it as it was and returns false.
// Refuses to replace a file that loadLinks() would not load. Fields a newer
// version wrote are kept.
bool saveLinks(const std::string &path, const std::string &profilePath, const LinkStoreData &data,
               std::string &err);

} // namespace plorg_link
