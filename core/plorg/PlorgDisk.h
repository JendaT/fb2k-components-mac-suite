//
//  PlorgDisk.h
//  foo_plorg
//
//  What replacing the user's files safely needs of the disk, beyond Files.
//

#pragma once

#include "common/Files.h"

#include <memory>
#include <string>

JL_COMPONENT_BEGIN(plorg)

// Any thread. The messages of its errors end with the reason, as those of Files do.
struct PlorgDisk {
    // A file that was made but has nothing in it yet.
    struct NewFile {
        virtual ~NewFile() = default;
        // Everything at once, on the disk itself when it returns, with the
        // permissions of the file named at create(). Gives the stamp of what
        // was written, taken before anyone else can have touched it. Once only.
        virtual Result<std::string> write(ByteView data) = 0;
    };

    virtual ~PlorgDisk() = default;

    // Opaque: a different stamp means a different or changed file, "" that
    // there is none. Replacing a file by another gives another stamp, renaming
    // a file does not.
    virtual std::string stamp(const std::string &path) = 0;
    // Exists if there is anything by that name. Closed, not removed, when the
    // result goes.
    virtual Result<std::unique_ptr<NewFile>> create(const std::string &path, const std::string &permissionsOf) = 0;
    // In one step, also over a file that is read-only; a link at `to` is
    // replaced, not followed.
    virtual Status replace(const std::string &from, const std::string &to) = 0;
    // To the disk itself: a file's contents, also of one that is read-only, or
    // the names in a folder.
    virtual Status flush(const std::string &path) = 0;
};

// "No space left on device" of "/a/b: No space left on device".
std::string reasonOf(const Error &error);

JL_COMPONENT_END
