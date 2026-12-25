//
//  TraktorCollectionFile.h
//  foo_plorg_mac
//
//  Finding Traktor's collection.nml on disk and replacing it safely.
//  Foundation + POSIX only (no foobar2000 SDK). Everything that depends on the
//  outside world (is Traktor running, time, free space) is passed in.
//

#pragma once

#include "PlorgCore.h"
#include "plorg/TraktorNml.h"

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

// Hidden, here and around the definitions: a bundle must not export a function
// that has a type of core in its name.
namespace plorg_link JL_HIDDEN {

// Opaque "dev:ino:size:mtimeNs:birthNs"; "" = no such file. A different stamp
// means a different or changed file.
std::string fileStamp(const std::string &path);

// The file ends with </NML>, i.e. Traktor is done writing it.
bool fileLooksComplete(const std::string &path);

// <documentsFolder>/Native Instruments/Traktor <version>/collection.nml, the
// newest Traktor version first.
std::vector<std::string> findCollections(const std::string &documentsFolder);

struct SwapRequest {
    std::string path, expectedStamp, backupDir;
    std::shared_ptr<const NmlBytes> bytes;  // the new content, verified by verifyEdit
    std::function<bool()> traktorRunning;
    std::function<int64_t()> now;           // seconds since 1970
    std::function<uint64_t()> freeBytes;    // on the collection's volume
};

// Replaces the collection, keeping the old one as <backupDir>/collection.nml.bak
// (and, about a day older, .bak2). Before anything is written and again right
// before the swap it checks that Traktor is closed, that the file still has
// expectedStamp and that the disk has room. On failure the collection is left
// alone and no temp file stays behind. writtenStamp = the new file's stamp.
bool swapCollection(const SwapRequest &request, std::string &writtenStamp, std::string &err);

} // namespace plorg_link
