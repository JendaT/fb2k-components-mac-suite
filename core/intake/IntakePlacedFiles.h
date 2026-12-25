//
//  IntakePlacedFiles.h
//  foo_jl_intake
//
//  The files of one placed root as its sidecar lists them, and where each
//  lies in the library: rule 3 of IntakeSwapPlanner, which reads and plans
//  with them; IntakeLibraryIndex is built from them.
//
//  Thread-safety: pure functions, no shared state.
//

#pragma once

#include <cstddef>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(intake)

// One sidecar files[] entry.
struct SidecarFile {
    std::string path;     // files[].path as the sidecar spells it (relative to the root)
    bool shadow = false;  // quality_shadow: true
};

// What Swap, Delete and the library index need of one placed root.
struct PlacedRootFiles {
    std::string id;
    std::string rootPath;    // root_path as the CLI spelled it (for I/O)
    std::string rootKey;     // IntakeRecord::rootKey (match key: normalized, aliased)
    std::string targetPath;  // placed.target_path as the CLI spelled it
    bool wholeFolder = true; // the sidecar's `virtual` is not true (`.intake.json`)
    // The root is gc_done (tag plan step 7): its sidecar is the tombstone gc
    // keeps; a placed root wins a tie on a library path over it
    // (IntakeLibraryIndex). Set by the caller, not by readPlacedRootFiles.
    bool tombstone = false;
    std::vector<SidecarFile> files;
};

// The library path of files[index] (rule 3), skipping nothing: used by
// planSwap and the library index. False for a root without a target path.
bool libraryPathFor(const PlacedRootFiles &root, size_t index, std::string &out,
                    path::Style style = path::Style::Posix);

JL_COMPONENT_END
