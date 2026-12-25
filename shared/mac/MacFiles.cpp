#include "Services.h"
#include "common/Text.h"
#include <algorithm>
#include <cerrno>
#include <climits>
#include <copyfile.h>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>
JL_BEGIN
namespace {
using Stat = struct ::stat;
constexpr std::size_t kChunk = 1 << 30;                            // one read or write of more than 2 GB is refused

template <class F> auto retried(F call) {
    decltype(call()) r;
    do r = call(); while (r < 0 && errno == EINTR);
    return r;
}
class Descriptor {
public:
    explicit Descriptor(int fd) : fd_(fd) {}
    Descriptor(const Descriptor&) = delete;
    Descriptor& operator=(const Descriptor&) = delete;
    ~Descriptor() { if (fd_ >= 0) ::close(fd_); }
    int get() const { return fd_; }
    int release() { return std::exchange(fd_, -1); }
    bool close() { const int fd = release(); return ::close(fd) == 0 || errno == EINTR; }   // a share may report a failed write only here
    explicit operator bool() const { return fd_ >= 0; }
private:
    int fd_;
};

// A disk that isn't mounted leaves no folder in /Volumes, or an empty one on the startup disk.
bool isVolumeGone(const std::string& path) {
    constexpr std::string_view kVolumes = "/Volumes/";
    if (!path.starts_with(kVolumes)) return false;
    const std::string volume = path.substr(0, path.find('/', kVolumes.size()));
    if (volume.size() == kVolumes.size()) return false;
    Stat all{}, one{};
    if (lstat("/Volumes", &all) != 0) return false;
    if (lstat(volume.c_str(), &one) != 0) return errno == ENOENT;
    return S_ISDIR(one.st_mode) && one.st_dev == all.st_dev;
}

Error failure(const std::string& path, int code = errno) {
    ErrorKind kind = ErrorKind::Failed;
    switch (code) {
        case ENOENT: case ENOTDIR: kind = isVolumeGone(path) ? ErrorKind::Unreachable : ErrorKind::NotFound; break;
        case EACCES: case EPERM: case EROFS: kind = isVolumeGone(path) ? ErrorKind::Unreachable : ErrorKind::Denied; break;
        case EIO: if (path.starts_with("/Volumes/")) kind = ErrorKind::Unreachable; break;
        case EEXIST: kind = ErrorKind::Exists; break;
        case ENOSPC: case EDQUOT: kind = ErrorKind::NoSpace; break;
        case ETIMEDOUT: case EHOSTDOWN: case EHOSTUNREACH: case ENETDOWN: case ENETUNREACH: case ENETRESET: case ECONNRESET: case ECONNABORTED: case ENOTCONN:
        case ESTALE: case ENXIO: case ENODEV: kind = ErrorKind::Unreachable; break;
        default: break;
    }
    return {kind, code, path + ": " + std::strerror(code)};
}
Error failed(const std::string& path, const char* what) { return {ErrorKind::Failed, 0, path + ": " + what}; }
Status done(bool ok, const std::string& path) { if (ok) return std::monostate{}; return failure(path); }

std::optional<Error> badPath(const std::string& path) {
    if (path.starts_with('/') && path.find('\0') == std::string::npos) return std::nullopt;
    return Error{ErrorKind::Malformed, 0, "not an absolute path: " + path};
}

WallTime timeOf(const timespec& t) { return WallTime(std::chrono::seconds(t.tv_sec) + std::chrono::microseconds(t.tv_nsec / 1000)); }
timespec specOf(WallTime t) {
    const auto seconds = std::chrono::floor<std::chrono::seconds>(t);
    return {static_cast<time_t>(seconds.time_since_epoch().count()), static_cast<int>(std::chrono::nanoseconds(t - seconds).count())};
}

FileInfo infoOf(const Stat& s, std::string_view name) {
    FileInfo i;
    i.type = S_ISREG(s.st_mode) ? FileInfo::Type::File : S_ISDIR(s.st_mode) ? FileInfo::Type::Folder : S_ISLNK(s.st_mode) ? FileInfo::Type::Link : FileInfo::Type::Other;
    i.size = i.type == FileInfo::Type::File ? static_cast<std::uint64_t>(s.st_size) : 0;
    i.allocated = i.type == FileInfo::Type::File ? static_cast<std::uint64_t>(s.st_blocks) * 512 : 0;
    i.modified = timeOf(s.st_mtimespec);
    i.volume = static_cast<std::uint32_t>(s.st_dev);
    i.id = s.st_ino;
    i.hidden = name.starts_with('.') || (s.st_flags & UF_HIDDEN) != 0;
    i.readOnly = (s.st_flags & (UF_IMMUTABLE | SF_IMMUTABLE)) != 0 || (!S_ISLNK(s.st_mode) && (s.st_mode & S_IWUSR) == 0);
    return i;
}
std::string_view nameOf(std::string_view path) {
    while (path.size() > 1 && path.ends_with('/')) path.remove_suffix(1);
    return path.substr(path.rfind('/') + 1);
}
std::string parentOf(std::string_view path) {
    while (path.size() > 1 && path.ends_with('/')) path.remove_suffix(1);
    const std::size_t slash = path.rfind('/');
    return std::string(path.substr(0, std::max<std::size_t>(slash, 1)));
}

Result<std::string> targetOf(const std::string& path) {
    std::string out(PATH_MAX, '\0');
    const ssize_t n = ::readlink(path.c_str(), out.data(), out.size());
    if (n < 0) return errno == EINVAL ? failed(path, "not a link") : failure(path);
    out.resize(static_cast<std::size_t>(n));
    return out;
}
// Where a write to this path lands: a rename would put a file in place of the link. What it names needn't exist.
Result<std::string> withoutLink(std::string path) {
    for (int i = 0; i < 32; ++i) {
        Stat s{};
        if (lstat(path.c_str(), &s) != 0 || !S_ISLNK(s.st_mode)) return path;
        const auto target = targetOf(path);
        if (!target) return target;
        path = target.value().starts_with('/') ? target.value() : parentOf(path) + '/' + target.value();
    }
    return failure(path, ELOOP);
}

bool writeAll(int fd, ByteView data) {
    while (!data.empty()) {
        const ssize_t n = retried([&] { return ::write(fd, data.data(), std::min(data.size(), kChunk)); });
        if (n <= 0) { if (n == 0) errno = EIO; return false; }
        data = data.subspan(static_cast<std::size_t>(n));
    }
    return true;
}
// F_FULLFSYNC empties the disk's own buffer too. Shares don't know it.
bool flushed(int fd) { return ::fcntl(fd, F_FULLFSYNC) == 0 || ::fsync(fd) == 0; }

Result<Bytes> readFrom(int fd, const std::string& path, std::uint64_t offset, std::uint64_t most, std::uint64_t expected) {
    Bytes out;
    // The size is a hint: the file may be growing, and some report none.
    out.resize(static_cast<std::size_t>(std::min(most, expected)));
    std::size_t size = 0;
    while (size < most) {
        if (size == out.size()) out.resize(static_cast<std::size_t>(std::min<std::uint64_t>(most, size + std::max<std::size_t>(size / 2, 65536))));
        const ssize_t n = retried([&] { return ::pread(fd, out.data() + size, std::min(out.size() - size, kChunk), static_cast<off_t>(offset + size)); });
        if (n < 0) return failure(path);
        if (n == 0) break;
        size += static_cast<std::size_t>(n);
        if (size == out.size() && size >= expected) {              // most files end here: ask before making room
            std::uint8_t one;
            const ssize_t more = size < most ? retried([&] { return ::pread(fd, &one, 1, static_cast<off_t>(offset + size)); }) : 0;
            if (more < 0) return failure(path);
            if (more == 0) break;
        }
    }
    out.resize(size);
    return out;
}

// Whether both paths, which lead to one file, are one entry in one folder, spelled in another case.
bool isSameEntry(const std::string& a, const std::string& b) {
    Stat x{}, y{};
    return ::stat(parentOf(a).c_str(), &x) == 0 && ::stat(parentOf(b).c_str(), &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
        && ::pathconf(a.c_str(), _PC_CASE_SENSITIVE) == 0 && text::fold(nameOf(a), text::FoldCase) == text::fold(nameOf(b), text::FoldCase);
}

constexpr int kMaxDepth = 64;
// Deletes what is in the folder, through its descriptor: a link put in place of a folder meanwhile isn't followed.
// Each level keeps a file open, and foobar2000 may have 256: what lies deeper is moved up to the top first and deleted from there.
struct Top { int folder; std::vector<std::string>& names; };
bool emptyFolder(int folder, const Top* above = nullptr, int depth = 1) {
    const int own = ::fcntl(folder, F_DUPFD_CLOEXEC, 0);
    DIR* dir = own < 0 ? nullptr : ::fdopendir(own);
    if (!dir) { if (own >= 0) ::close(own); return false; }
    std::vector<std::string> names;                                // first all: some shares skip entries if some go while reading
    errno = 0;
    while (const dirent* e = ::readdir(dir)) {
        const std::string_view name = e->d_name;
        if (name != "." && name != "..") names.emplace_back(name);
        errno = 0;
    }
    const int broken = errno;
    ::closedir(dir);
    if (broken != 0) { errno = broken; return false; }
    const Top self{folder, names};
    const Top& top = above ? *above : self;
    for (std::size_t i = 0; i < names.size(); ++i) {               // the top's grow meanwhile
        const std::string name = names[i];
        if (::unlinkat(folder, name.c_str(), 0) == 0 || errno == ENOENT) continue;
        const int why = errno;
        const Descriptor inner(::openat(folder, name.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
        if (!inner) { errno = why; return false; }
        if (depth == kMaxDepth) {
            const std::string raised = ".jl-" + Uuid::random().text(false);
            if (::renameat(folder, name.c_str(), top.folder, raised.c_str()) != 0) return false;
            top.names.push_back(raised);
            continue;
        }
        if (!emptyFolder(inner.get(), &top, depth + 1)) return false;
        if (::unlinkat(folder, name.c_str(), AT_REMOVEDIR) != 0 && errno != ENOENT) return false;
    }
    return true;
}

class MacFiles final : public Files {
public:
    Result<Bytes> read(const std::string& path, std::uint64_t maxBytes) override {
        const auto f = open(path);
        if (!f) return f.error();
        const auto size = static_cast<std::uint64_t>(f.value().size);
        const Error tooLarge{ErrorKind::TooLarge, 0, path};
        if (size > maxBytes) return tooLarge;
        auto data = readFrom(f.value().file->get(), path, 0, maxBytes == UINT64_MAX ? maxBytes : maxBytes + 1, size);
        if (data && data.value().size() > maxBytes) return tooLarge;
        return data;
    }
    Result<Bytes> readRange(const std::string& path, std::uint64_t offset, std::size_t length) override {
        const auto f = open(path);
        if (!f) return f.error();
        const auto size = static_cast<std::uint64_t>(f.value().size);
        if (offset > INT64_MAX) return Bytes();
        return readFrom(f.value().file->get(), path, offset, length, offset < size ? size - offset : 0);
    }

    Status write(const std::string& asked, ByteView data, const WriteOptions& options) override {
        if (const auto e = badPath(asked)) return *e;
        const auto resolved = withoutLink(asked);
        if (!resolved) return resolved.error();
        const std::string& path = resolved.value();
        Stat old{};
        const bool exists = lstat(path.c_str(), &old) == 0;
        if (exists) {
            if (options.createNew) return failure(path, EEXIST);
            if (!S_ISREG(old.st_mode)) return failed(path, "not a file");
            if (::access(path.c_str(), W_OK) != 0) return failure(path);
        }
        const mode_t mode = options.privateToUser ? 0600 : exists ? old.st_mode & 0777 : 0666;
        if (!options.atomic) {
            Descriptor file(retried([&] { return ::open(path.c_str(), O_WRONLY | O_CREAT | O_CLOEXEC | (options.createNew ? O_EXCL : O_TRUNC), mode); }));
            if (!file) return failure(path);
            return finish(file, path, data, options, options.privateToUser && exists ? std::optional(mode) : std::nullopt);
        }

        std::string temporary;
        int fd = -1;
        for (int i = 0; i < 100 && fd < 0; ++i) {
            temporary = parentOf(path) + "/.jl-" + Uuid::random().text(false).substr(0, 18) + ".tmp";
            fd = retried([&] { return ::open(temporary.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode); });
            if (fd < 0 && errno != EEXIST) return failure(path);
        }
        if (fd < 0) return failure(path);
        Descriptor file(fd);
        Status written = finish(file, path, data, options, exists ? std::optional(mode) : std::nullopt);
        if (written) written = options.createNew ? claim(temporary, path) : done(::rename(temporary.c_str(), path.c_str()) == 0, path);
        if (!written) { ::unlink(temporary.c_str()); return written; }
        if (options.flush) {                                       // the new name as well
            const Descriptor folder(::open(parentOf(path).c_str(), O_RDONLY | O_CLOEXEC));
            if (folder) flushed(folder.get());
        }
        return written;
    }

    Status append(const std::string& path, ByteView data) override {
        if (const auto e = badPath(path)) return *e;
        Descriptor file(retried([&] { return ::open(path.c_str(), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0666); }));
        if (!file) return notAFile(path);
        return done(writeAll(file.get(), data) && file.close(), path);
    }
    Status writeAt(const std::string& path, std::uint64_t offset, ByteView data) override {
        if (const auto e = badPath(path)) return *e;
        Descriptor file(retried([&] { return ::open(path.c_str(), O_WRONLY | O_CLOEXEC); }));
        if (!file) return notAFile(path);
        if (offset > INT64_MAX) return failure(path, EFBIG);
        return done(::lseek(file.get(), static_cast<off_t>(offset), SEEK_SET) >= 0 && writeAll(file.get(), data) && file.close(), path);
    }

    Result<FileInfo> stat(const std::string& path, bool followLink) override {
        if (const auto e = badPath(path)) return *e;
        Stat s{};
        if ((followLink ? ::stat(path.c_str(), &s) : ::lstat(path.c_str(), &s)) != 0) return failure(path);
        return infoOf(s, nameOf(path));
    }
    Result<std::string> linkTarget(const std::string& path) override {
        if (const auto e = badPath(path)) return *e;
        return targetOf(path);
    }
    Result<std::vector<FolderEntry>> list(const std::string& folder) override {
        std::vector<FolderEntry> out;
        int broken = 0;
        const Status read = eachEntry(folder, [&](int dir, const dirent& e) {
            Stat s{};
            if (::fstatat(dir, e.d_name, &s, AT_SYMLINK_NOFOLLOW) == 0) out.push_back({e.d_name, infoOf(s, e.d_name)});
            else if (errno != ENOENT) broken = errno;              // otherwise gone since
            return broken == 0;
        });
        if (!read) return read.error();
        // Half a list would pass for files that were deleted.
        if (broken != 0) return failure(folder, broken);
        return out;
    }
    Status visit(const std::string& folder, const std::function<bool(const std::string&, FileInfo::Type)>& each) override {
        int broken = 0;
        const Status read = eachEntry(folder, [&](int dir, const dirent& e) {
            FileInfo::Type type = FileInfo::Type::Other;
            if (e.d_type == DT_REG) type = FileInfo::Type::File;
            else if (e.d_type == DT_DIR) type = FileInfo::Type::Folder;
            else if (e.d_type == DT_LNK) type = FileInfo::Type::Link;
            else if (e.d_type == DT_UNKNOWN) {                     // some shares don't tell
                Stat s{};
                if (::fstatat(dir, e.d_name, &s, AT_SYMLINK_NOFOLLOW) != 0) { broken = errno == ENOENT ? 0 : errno; return broken == 0; }
                type = infoOf(s, e.d_name).type;
            }
            return each(e.d_name, type);
        });
        if (read && broken != 0) return failure(folder, broken);
        return read;
    }
    bool isExecutable(const std::string& path) override {
        Stat s{};
        return !badPath(path) && ::stat(path.c_str(), &s) == 0 && S_ISREG(s.st_mode) && ::access(path.c_str(), X_OK) == 0;
    }

    Status makeFolder(const std::string& path, bool parents, bool privateToUser) override {
        if (const auto e = badPath(path)) return *e;
        const mode_t mode = privateToUser ? 0700 : 0777;
        if (::mkdir(path.c_str(), mode) == 0) return std::monostate{};
        const int why = errno;
        if (!parents) return failure(path, why);
        Stat s{};
        if (::stat(path.c_str(), &s) == 0) return S_ISDIR(s.st_mode) ? Status(std::monostate{}) : failure(path, EEXIST);
        const std::string above = parentOf(path);
        if (why != ENOENT || above == path) return failure(path, why);
        if (const Status up = makeFolder(above, true, privateToUser); !up) return up;
        // Another thread may have been faster.
        return done(::mkdir(path.c_str(), mode) == 0 || (errno == EEXIST && ::stat(path.c_str(), &s) == 0 && S_ISDIR(s.st_mode)), path);
    }
    Status rename(const std::string& from, const std::string& to, bool replace) override { return move(from, to, replace, false); }
    Status replaceFile(const std::string& from, const std::string& to) override { return move(from, to, true, true); }
    Status copy(const std::string& from, const std::string& to) override {
        for (const std::string& p : {from, to}) if (const auto e = badPath(p)) return *e;
        const auto source = realPath(from);
        if (!source) return source.error();
        Stat s{};
        if (::lstat(to.c_str(), &s) == 0) return failure(to, EEXIST);
        const auto folder = realPath(parentOf(to));
        if (!folder) return folder.error();
        if (::stat(source.value().c_str(), &s) != 0) return failure(from);
        if (S_ISDIR(s.st_mode) && (folder.value() + '/').starts_with(source.value() + '/')) return failed(to, "inside the folder that is copied");
        if (!S_ISDIR(s.st_mode) && !S_ISREG(s.st_mode)) return failed(from, "neither a file nor a folder");
        const copyfile_flags_t flags = COPYFILE_CLONE | (S_ISDIR(s.st_mode) ? COPYFILE_RECURSIVE : 0);
        if (::copyfile(source.value().c_str(), to.c_str(), nullptr, flags) == 0) return std::monostate{};
        const Error why = failure(to);
        if (why.kind != ErrorKind::Exists) removeTree(to);         // half a copy. One that somebody else made meanwhile stays
        return why;
    }
    Status remove(const std::string& path) override {
        if (const auto e = badPath(path)) return *e;
        Stat s{};
        if (::lstat(path.c_str(), &s) != 0) return failure(path);
        if (!S_ISDIR(s.st_mode)) return done(::unlink(path.c_str()) == 0, path);
        if (::rmdir(path.c_str()) == 0) return std::monostate{};
        return errno == ENOTEMPTY || errno == EEXIST ? failed(path, "not empty") : failure(path);
    }
    Status removeTree(const std::string& path) override {
        if (const auto e = badPath(path)) return *e;
        if (std::ranges::all_of(path, [](char c) { return c == '/'; })) return failure(path, EPERM);
        Stat s{};
        if (::lstat(path.c_str(), &s) != 0) return failure(path);
        if (!S_ISDIR(s.st_mode)) return done(::unlink(path.c_str()) == 0, path);
        // Of "link/" the folder that the link names is meant by the system, not by our caller.
        const std::string plain = parentOf(path) + '/' + std::string(nameOf(path));
        {
            const Descriptor folder(::open(plain.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC));
            if (!folder) return errno == ELOOP || errno == ENOTDIR ? done(::unlink(plain.c_str()) == 0, path) : failure(path);
            if (!emptyFolder(folder.get())) return failure(path);
        }
        return done(::rmdir(plain.c_str()) == 0, path);
    }
    Status setModified(const std::string& path, WallTime t) override {
        if (const auto e = badPath(path)) return *e;
        const timespec times[2] = {{0, UTIME_OMIT}, specOf(t)};
        return done(::utimensat(AT_FDCWD, path.c_str(), times, 0) == 0, path);
    }
    Result<std::uint64_t> freeSpace(const std::string& path) override {
        if (const auto e = badPath(path)) return *e;
        struct ::statfs s{};
        if (::statfs(path.c_str(), &s) != 0) return failure(path);
        return static_cast<std::uint64_t>(s.f_bavail) * s.f_bsize;
    }
    Result<std::string> realPath(const std::string& path) override {
        if (const auto e = badPath(path)) return *e;
        const std::unique_ptr<char, decltype(&::free)> real(::realpath(path.c_str(), nullptr), &::free);
        if (!real) return failure(path);
        return std::string(real.get());
    }

private:
    // Entries until `each` returns false.
    template <class Each> static Status eachEntry(const std::string& folder, const Each& each) {
        if (const auto e = badPath(folder)) return *e;
        DIR* dir = ::opendir(folder.c_str());
        if (!dir) {
            Stat s{};
            if (errno == ENOTDIR && ::stat(folder.c_str(), &s) == 0) return failed(folder, "not a folder");
            errno = errno == 0 ? ENOTDIR : errno;
            return failure(folder);
        }
        const std::unique_ptr<DIR, int (*)(DIR*)> closed(dir, ::closedir);
        while (true) {
            errno = 0;
            const dirent* e = ::readdir(dir);
            if (!e) return done(errno == 0, folder);
            const std::string_view name = e->d_name;
            if (name != "." && name != ".." && !each(::dirfd(dir), *e)) return std::monostate{};
        }
    }
    static Status move(const std::string& from, const std::string& to, bool replace, bool overReadOnly) {
        for (const std::string& p : {from, to}) if (const auto e = badPath(p)) return *e;
        Stat a{}, b{};
        if (::lstat(from.c_str(), &a) != 0) return failure(from);
        if (from == to) return std::monostate{};
        const bool exists = ::lstat(to.c_str(), &b) == 0;
        const bool same = exists && a.st_dev == b.st_dev && a.st_ino == b.st_ino
            && (S_ISDIR(a.st_mode) || a.st_nlink == 1 || isSameEntry(from, to));   // only the case of the name changes
        if (exists && !same) {
            if (!replace) return failure(to, EEXIST);
            if (S_ISDIR(a.st_mode) != S_ISDIR(b.st_mode)) return failed(to, "of another kind");
            if (!overReadOnly && !S_ISDIR(b.st_mode) && !S_ISLNK(b.st_mode) && ::access(to.c_str(), W_OK) != 0) return failure(to);
        }
        if (replace || same) {
            if (::rename(from.c_str(), to.c_str()) == 0) return std::monostate{};
            return errno == ENOTEMPTY ? failure(to, EEXIST) : failure(errno == ENOENT ? parentOf(to) : to);
        }
        if (::renamex_np(from.c_str(), to.c_str(), RENAME_EXCL) == 0) return std::monostate{};
        // Shares may not know this kind of rename. What appears between the look above and this one is replaced.
        if (errno == ENOTSUP || errno == EINVAL) return done(::rename(from.c_str(), to.c_str()) == 0, to);
        return failure(to);
    }
    struct Opened { std::shared_ptr<Descriptor> file; off_t size; };
    static Result<Opened> open(const std::string& path) {
        if (const auto e = badPath(path)) return *e;
        // Without O_NONBLOCK a pipe in place of the file would hold us until somebody writes to it.
        const auto file = std::make_shared<Descriptor>(retried([&] { return ::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NONBLOCK); }));
        if (!*file) return failure(path);
        Stat s{};
        if (::fstat(file->get(), &s) != 0) return failure(path);
        if (!S_ISREG(s.st_mode)) return failed(path, "not a file");
        return Opened{file, s.st_size};
    }
    static Status notAFile(const std::string& path) {
        if (errno == EISDIR) return failed(path, "a folder");
        return failure(path);
    }
    static Status finish(Descriptor& file, const std::string& path, ByteView data, const WriteOptions& options, std::optional<mode_t> mode) {
        if (mode && ::fchmod(file.get(), *mode) != 0 && options.privateToUser) return failure(path);
        if (!writeAll(file.get(), data)) return failure(path);
        if (options.modified) {
            const timespec times[2] = {{0, UTIME_OMIT}, specOf(*options.modified)};
            if (::futimens(file.get(), times) != 0) return failure(path);
        }
        if (options.flush && !flushed(file.get())) return failure(path);
        return done(file.close(), path);
    }
    // Moves the file there unless something is there already.
    static Status claim(const std::string& temporary, const std::string& path) {
        if (::renamex_np(temporary.c_str(), path.c_str(), RENAME_EXCL) == 0) return std::monostate{};
        if (errno != ENOTSUP && errno != EINVAL) return failure(path);
        // A share that can't: an empty file takes the name first, which only one can do.
        const Descriptor first(retried([&] { return ::open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600); }));
        if (!first) return failure(path);
        if (::rename(temporary.c_str(), path.c_str()) == 0) return std::monostate{};
        const Error why = failure(path);
        ::unlink(path.c_str());
        return why;
    }
};
}
std::shared_ptr<Files> makeFiles() { return std::make_shared<MacFiles>(); }
JL_END
