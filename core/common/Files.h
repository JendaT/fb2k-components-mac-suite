#pragma once
#include "common/Codec.h"
#include "common/DateTime.h"
#include <functional>
JL_BEGIN
// Paths are UTF-8 and absolute; others are Malformed. A file name that isn't UTF-8 keeps its bytes on the Mac and can't be opened on
// Windows. "Unreachable" is a share or disk that has gone, and never means "the file is not there". Any thread; calls wait for the disk.
struct FileInfo {
    enum class Type { File, Folder, Link, Other } type = Type::File;   // Link: a symbolic link, on Windows a junction too
    std::uint64_t size = 0; WallTime modified{};
    std::uint64_t volume = 0, id = 0;                              // together the same for two names of one file
    bool hidden = false, readOnly = false;                         // hidden: marked so, or the name begins with a dot. readOnly: marked so, not whether this user may write
    std::uint64_t allocated = 0;                                   // what a file takes up on the disk: less than size if it is compressed or has holes
};
struct FolderEntry { std::string name; FileInfo info; };           // info: of the link itself, if it is one
struct WriteOptions {
    bool atomic = true;                                            // readers see the old file or the new one, whole: written beside it as ".jl-*.tmp" and renamed
    bool privateToUser = false; bool createNew = false;            // createNew: Exists if there is something
    bool flush = false;                                            // on the disk itself when it returns
    std::optional<WallTime> modified = {};                         // set before the rename
};
struct Files {
    virtual ~Files() = default;
    virtual Result<Bytes> read(const std::string& path, std::uint64_t maxBytes = UINT64_MAX) = 0;            // TooLarge above the cap
    virtual Result<Bytes> readRange(const std::string& path, std::uint64_t offset, std::size_t length) = 0;   // less at the end of the file
    virtual Status write(const std::string& path, ByteView data, const WriteOptions& options = {}) = 0;       // through a link; keeps the permissions of the old file; Denied if that is read-only
    virtual Status append(const std::string& path, ByteView data) = 0;                                       // makes the file
    virtual Status writeAt(const std::string& path, std::uint64_t offset, ByteView data) = 0;                  // in place, an existing file only (the art store's flag byte)
    virtual Result<FileInfo> stat(const std::string& path, bool followLink = true) = 0;
    virtual Result<std::string> linkTarget(const std::string& path) = 0;                                     // as it is stored, maybe relative
    virtual Result<std::vector<FolderEntry>> list(const std::string& folder) = 0;                            // unsorted
    // Names and types alone, without a look at each entry, until `each` returns false: that is a success too. Unsorted. `each`
    // changes nothing in the folder: some shares skip entries then.
    virtual Status visit(const std::string& folder, const std::function<bool(const std::string& name, FileInfo::Type type)>& each) {
        const auto all = list(folder);
        if (!all) return all.error();
        for (const FolderEntry& e : all.value()) if (!each(e.name, e.info.type)) break;
        return std::monostate{};
    }
    // A file, maybe through a link, that this user may run; on Windows by its extension. Never a folder, which NSFileManager calls executable.
    virtual bool isExecutable(const std::string& path) { const auto i = stat(path); return i && i.value().type == FileInfo::Type::File; }
    virtual Status makeFolder(const std::string& path, bool parents, bool privateToUser = false) = 0;         // with parents, one that is there is fine
    virtual Status rename(const std::string& from, const std::string& to, bool replace) = 0;                 // one volume only. Replaces a file that isn't read-only, or an empty folder by a folder
    // rename with replace, also over a file that is read-only. That mark goes with the old file; the new one keeps its own.
    virtual Status replaceFile(const std::string& from, const std::string& to) { return rename(from, to, true); }
    virtual Status copy(const std::string& from, const std::string& to) = 0;                                 // a clone where the disk has them; a folder with all in it; never replaces
    virtual Status remove(const std::string& path) = 0;                                                      // a file, a link or an empty folder
    virtual Status removeTree(const std::string& path) = 0;                                                  // never follows links
    virtual Status setModified(const std::string& path, WallTime t) = 0;
    virtual Result<std::uint64_t> freeSpace(const std::string& path) = 0;                                    // for this user, where that path is
    virtual Result<std::string> realPath(const std::string& path) = 0;                                       // without links and dots; it has to exist
};
struct Folders { virtual ~Folders() = default; virtual std::string profile() const = 0, cache() const = 0, temporary() const = 0, home() const = 0, componentResources() const = 0; };
struct MountInfo { std::string root, name, source; std::optional<Uuid> id; bool network = false, hidden = false; };   // hidden: one that the system keeps out of sight; it can have the id of the start disk
struct Volumes { virtual ~Volumes() = default; virtual std::vector<MountInfo> mounts() = 0; };
struct FolderChange { std::uint64_t sequence = 0; std::string path; bool rescan = false; };                  // rescan: events were lost. sequence: FSEvents' id; on Windows a counter of this run, never stored
struct FolderWatcher { virtual ~FolderWatcher() = default; };                                                // stops when destroyed
struct FolderWatchers { virtual ~FolderWatchers() = default; virtual Result<std::unique_ptr<FolderWatcher>> watch(std::vector<std::string> folders, Millis latency, std::uint64_t since, std::function<void(std::vector<FolderChange>)> onMain) = 0; };   // since 0: from now. Otherwise what came after it is replayed; Windows can't and reports one rescan per folder
JL_END
