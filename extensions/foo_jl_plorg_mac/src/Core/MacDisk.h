//
//  MacDisk.h
//  foo_plorg_mac
//
//  The disk as core/plorg uses it. One for the whole component; any thread.
//

#pragma once

#include "PlorgCore.h"
#include "plorg/PlorgDisk.h"

namespace plorg_link JL_HIDDEN {

jl::Files &macFiles();

// Stamps are "dev:ino:size:mtimeNs:birthNs". plorg_links.json holds them, so
// the format stays.
PlorgDisk &macDisk();

} // namespace plorg_link
