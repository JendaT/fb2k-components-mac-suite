//
//  FileTrash.h
//  foo_jl_album_art_mac
//

#pragma once

#import <Foundation/Foundation.h>
#include "common/Base.h"

/// Whether files of this folder can go to the Trash. A network drive mostly has none. Writes nothing. Any thread, waits for the disk
JL_HIDDEN bool AlbumArtHasTrash(const std::string &folder);

/// Gives the place in the Trash; without a Trash the file stays where it is. Any thread, waits for the disk
JL_HIDDEN jl::Result<std::string> AlbumArtMoveToTrash(const std::string &file);
