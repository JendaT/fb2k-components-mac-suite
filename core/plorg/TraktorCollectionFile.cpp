//
//  TraktorCollectionFile.cpp
//  foo_plorg
//
//  Finding and replacing Traktor's collection.nml. See TraktorCollectionFile.h.
//

#include "plorg/TraktorCollectionFile.h"

#include <algorithm>
#include <cstring>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

const char kCollectionName[] = "collection.nml";
const char kTempSuffix[] = ".plorg-tmp";
const char kEndTag[] = "</NML>";
const size_t kTail = 64;
const int64_t kDay = 24 * 60 * 60;

bool endsWithEndTag(const char *tail, size_t len) {
    while (len > 0 && (tail[len - 1] == '\n' || tail[len - 1] == '\r' || tail[len - 1] == ' ')) len--;
    const size_t n = sizeof(kEndTag) - 1;
    return len >= n && memcmp(tail + len - n, kEndTag, n) == 0;
}

// "Traktor 4.5.1" -> {4, 5, 1}; false for any other name.
bool traktorVersion(const std::string &name, std::vector<int> &out) {
    static const char kStart[] = "Traktor ";
    const size_t n = sizeof(kStart) - 1;
    if (name.size() <= n || name.compare(0, n, kStart) != 0) return false;
    out.clear();
    size_t i = n;
    for (;;) {
        size_t start = i;
        int value = 0;
        while (i < name.size() && name[i] >= '0' && name[i] <= '9') {
            if (i - start >= 8) return false;
            value = value * 10 + (name[i++] - '0');
        }
        if (i == start) return false;
        out.push_back(value);
        if (i == name.size()) break;
        if (name[i++] != '.') return false;
    }
    while (!out.empty() && out.back() == 0) out.pop_back();  // 4.0 is 4
    return true;
}

int64_t secondsOf(WallTime t) {
    return std::chrono::floor<std::chrono::seconds>(t).time_since_epoch().count();
}

// Of a file or link; a folder stays.
void removeFile(Files &files, const std::string &path) {
    const Result<FileInfo> info = files.stat(path, false);
    if (info && info.value().type != FileInfo::Type::Folder) files.remove(path);
}

// Removes the file unless told to keep it.
class TempFile {
public:
    TempFile(Files &files, std::string path) : _files(files), _path(std::move(path)) {}
    TempFile(const TempFile &) = delete;
    TempFile &operator=(const TempFile &) = delete;
    ~TempFile() { if (_remove) removeFile(_files, _path); }
    void arm() { _remove = true; }
    void keep() { _remove = false; }
    const std::string &path() const { return _path; }

private:
    Files &_files;
    const std::string _path;
    bool _remove = false;
};

// Copies the collection to backupDir and moves the older backups along.
bool backUp(Files &files, PlorgDisk &disk, const std::string &path, uint64_t size, const SwapRequest &request,
            std::string &err) {
    if (!path::isAbsolute(request.backupDir, request.style) || !files.makeFolder(request.backupDir, true)) {
        err = "cannot create the backup folder";
        return false;
    }
    const int64_t now = request.now();
    const std::string base = path::join(request.backupDir, kCollectionName, request.style);
    const std::string bak = base + ".bak", bak2 = base + ".bak2";

    TempFile copy(files, base + ".new");
    removeFile(files, copy.path());  // left over from a crash
    const Status copied = files.copy(path, copy.path());
    copy.arm();
    if (!copied) {
        err = "cannot back up the collection: " + reasonOf(copied.error());
        return false;
    }

    // The backup's date says when it was made: the rotation goes by it.
    const Result<FileInfo> made = files.stat(copy.path());
    if (!made || made.value().size != size || !disk.flush(copy.path()) ||
        !files.setModified(copy.path(), WallTime(std::chrono::seconds(now)))) {
        err = "the backup of the collection is not complete";
        return false;
    }

    const Result<FileInfo> older = files.stat(bak2);
    if (!older || now - secondsOf(older.value().modified) > kDay) {
        const Status kept = disk.replace(bak, bak2);
        if (!kept && kept.error().kind != ErrorKind::NotFound) {
            err = "cannot keep the older backup: " + reasonOf(kept.error());
            return false;
        }
    }
    const Status kept = disk.replace(copy.path(), bak);
    if (!kept) {
        err = "cannot keep the backup: " + reasonOf(kept.error());
        return false;
    }
    copy.keep();
    return true;
}

} // namespace

bool fileLooksComplete(Files &files, const std::string &path) {
    const Result<FileInfo> info = files.stat(path);
    if (!info || info.value().type != FileInfo::Type::File) return false;
    const uint64_t size = info.value().size;
    const Result<Bytes> tail = files.readRange(path, size > kTail ? size - kTail : 0, kTail);
    return tail && endsWithEndTag((const char *)tail.value().data(), tail.value().size());
}

std::vector<std::string> findCollections(Files &files, const std::string &documentsFolder, path::Style style) {
    const std::string base = path::join(documentsFolder, "Native Instruments", style);
    std::vector<std::pair<std::vector<int>, std::string>> found;
    if (const Result<std::vector<FolderEntry>> entries = files.list(base)) {
        for (const FolderEntry &entry : entries.value()) {
            std::vector<int> version;
            if (!traktorVersion(entry.name, version)) continue;
            const std::string path = path::join(path::join(base, entry.name, style), kCollectionName, style);
            const Result<FileInfo> info = files.stat(path);
            if (info && info.value().type == FileInfo::Type::File) found.emplace_back(version, path);
        }
    }
    std::sort(found.begin(), found.end());
    std::vector<std::string> out;
    for (auto it = found.rbegin(); it != found.rend(); ++it) out.push_back(it->second);
    return out;
}

bool swapCollection(Files &files, PlorgDisk &disk, const SwapRequest &request, std::string &writtenStamp,
                    std::string &err) {
    if (!request.traktorRunning || !request.now || !request.freeBytes) {
        err = "the collection cannot be checked";
        return false;
    }
    const NmlBytes *bytes = request.bytes.get();
    if (!bytes || !endsWithEndTag(bytes->data(), bytes->size())) {
        err = "there is nothing complete to write";
        return false;
    }
    // A link is followed: the rename must replace the file, not the link.
    const Result<std::string> resolved = files.realPath(request.path);
    if (request.expectedStamp.empty() || !resolved) {
        err = "the collection is missing";
        return false;
    }
    const std::string &path = resolved.value();
    const Result<FileInfo> original = files.stat(path);
    if (!original || original.value().type != FileInfo::Type::File) {
        err = "the collection is missing";
        return false;
    }
    const uint64_t needed = 3 * std::max<uint64_t>(original.value().size, bytes->size());

    // `written`: bytes this swap has put on the disk already.
    auto check = [&](uint64_t written) -> bool {
        if (request.freeBytes() + written < needed) {
            err = "there is not enough free disk space";
            return false;
        }
        if (request.traktorRunning()) {
            err = "Traktor is running";
            return false;
        }
        if (disk.stamp(path) != request.expectedStamp) {
            err = "the collection changed in the meantime";
            return false;
        }
        return true;
    };

    TempFile temp(files, path + kTempSuffix);
    removeFile(files, temp.path());  // left over from a crash
    if (!check(0)) return false;
    if (!backUp(files, disk, path, original.value().size, request, err)) return false;

    Result<std::unique_ptr<PlorgDisk::NewFile>> file = disk.create(temp.path(), path);
    if (!file) {
        err = "cannot write next to the collection: " + reasonOf(file.error());
        return false;
    }
    temp.arm();
    const Result<std::string> written = file.value()->write(ByteView((const uint8_t *)bytes->data(), bytes->size()));
    file.value().reset();
    if (!written) {
        err = "cannot write the new collection: " + reasonOf(written.error());
        return false;
    }

    if (!check(bytes->size())) return false;
    const Status replaced = disk.replace(temp.path(), path);
    if (!replaced) {
        err = "cannot replace the collection: " + reasonOf(replaced.error());
        return false;
    }
    temp.keep();

    // A rename doesn't change the stamp, so this is the one of what was written
    // even if something touches the file right after.
    writtenStamp = written.value();

    // Best effort: the new name is on the disk as well.
    disk.flush(path::parent(path, request.style));
    return true;
}

JL_COMPONENT_END
