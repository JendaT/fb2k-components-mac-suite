//
//  DecomposedNames.h
//  foo_jl_tidal_mac
//
//  Accented letters in the files of saved tracks: decomposed, as NSFileManager
//  and NSTask pass them on. The names and the tags that ffmpeg writes are in
//  this form in the user's library.
//

#pragma once

#include "common/Files.h"
#include "common/Process.h"

namespace tidal {

/// `files` with every path in that form. What it gives back is as it is on the
/// disk.
JL_HIDDEN std::shared_ptr<jl::Files> decomposing(std::shared_ptr<jl::Files> files);

/// `processes` with the arguments in that form.
JL_HIDDEN std::shared_ptr<jl::Processes> decomposing(std::shared_ptr<jl::Processes> processes);

} // namespace tidal
