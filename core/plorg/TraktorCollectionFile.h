//
//  TraktorCollectionFile.h
//  foo_plorg
//
//  Finding Traktor's collection.nml on disk and replacing it safely.
//  Everything that depends on the outside world (the disk, is Traktor running,
//  time, free space) is passed in.
//

#pragma once

#include "common/Path.h"
#include "plorg/PlorgDisk.h"
#include "plorg/TraktorNml.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// The file ends with </NML>, i.e. Traktor is done writing it.
bool fileLooksComplete(Files &files, const std::string &path);

// <documentsFolder>/Native Instruments/Traktor <version>/collection.nml, the
// newest Traktor version first.
std::vector<std::string> findCollections(Files &files, const std::string &documentsFolder,
                                         path::Style style = path::kNative);

struct SwapRequest {
    std::string path, backupDir;
    std::string expectedStamp;              // PlorgDisk::stamp() of the collection the edit was made from
    std::shared_ptr<const NmlBytes> bytes;  // the new content, verified by verifyEdit
    std::function<bool()> traktorRunning;
    std::function<int64_t()> now;           // seconds since 1970
    std::function<uint64_t()> freeBytes;    // on the collection's volume
    path::Style style = path::kNative;
};

// Replaces the collection, keeping the old one as <backupDir>/collection.nml.bak
// (and, about a day older, .bak2). Before anything is written and again right
// before the swap it checks that Traktor is closed, that the file still has
// expectedStamp and that the disk has room. On failure the collection is left
// alone and no temp file stays behind. writtenStamp = the new file's stamp.
bool swapCollection(Files &files, PlorgDisk &disk, const SwapRequest &request, std::string &writtenStamp,
                    std::string &err);

JL_COMPONENT_END
