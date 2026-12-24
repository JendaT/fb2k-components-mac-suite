#pragma once
#include "common/Codec.h"
#include "common/DateTime.h"
JL_BEGIN
// Paths are UTF-8. "Unreachable" is a share that has gone, and never means "the file is not there".
struct FileInfo { enum class Type { File, Folder, Link, Other } type = Type::File; std::uint64_t size = 0; WallTime modified{}; std::uint64_t volume = 0, id = 0; bool hidden = false, readOnly = false; };
struct FolderEntry { std::string name; FileInfo info; };
struct WriteOptions { bool atomic = true; bool privateToUser = false; bool createNew = false; bool flush = false; std::optional<WallTime> modified = {}; };   // modified: set before the rename
struct Files {
    virtual ~Files() = default;
    virtual Result<Bytes> read(const std::string& path, std::uint64_t maxBytes = UINT64_MAX) = 0;            // TooLarge above the cap
    virtual Result<Bytes> readRange(const std::string& path, std::uint64_t offset, std::size_t length) = 0;
    virtual Status write(const std::string& path, ByteView data, const WriteOptions& options = {}) = 0;
    virtual Status append(const std::string& path, ByteView data) = 0;
    virtual Status writeAt(const std::string& path, std::uint64_t offset, ByteView data) = 0;                  // in place, an existing file only (the art store's flag byte)
    virtual Result<FileInfo> stat(const std::string& path, bool followLink = true) = 0;
    virtual Result<std::string> linkTarget(const std::string& path) = 0;
    virtual Result<std::vector<FolderEntry>> list(const std::string& folder) = 0;                            // unsorted
    virtual Status makeFolder(const std::string& path, bool parents, bool privateToUser = false) = 0;
    virtual Status rename(const std::string& from, const std::string& to, bool replace) = 0;
    virtual Status copy(const std::string& from, const std::string& to) = 0;                                 // a clone where the disk has them
    virtual Status remove(const std::string& path) = 0;                                                      // a file or an empty folder
    virtual Status removeTree(const std::string& path) = 0;                                                  // never follows links
    virtual Status setModified(const std::string& path, WallTime t) = 0;
    virtual Result<std::uint64_t> freeSpace(const std::string& path) = 0;
    virtual Result<std::string> realPath(const std::string& path) = 0;
};
struct Folders { virtual ~Folders() = default; virtual std::string profile() const = 0, cache() const = 0, temporary() const = 0, home() const = 0, componentResources() const = 0; };
struct MountInfo { std::string root, name, source; std::optional<Uuid> id; bool network = false; };
struct Volumes { virtual ~Volumes() = default; virtual std::vector<MountInfo> mounts() = 0; };
struct FolderChange { std::uint64_t sequence = 0; std::string path; bool rescan = false; };                  // rescan: events were lost. sequence: FSEvents' id; on Windows a counter of this run, never stored
struct FolderWatcher { virtual ~FolderWatcher() = default; };                                                // stops when destroyed
struct FolderWatchers { virtual ~FolderWatchers() = default; virtual Result<std::unique_ptr<FolderWatcher>> watch(std::vector<std::string> folders, Millis latency, std::uint64_t since, std::function<void(std::vector<FolderChange>)> onMain) = 0; };   // since 0: from now. Otherwise what came after it is replayed; Windows can't and reports one rescan per folder
JL_END
