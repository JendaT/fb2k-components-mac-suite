#include "Services.h"
#include "WinSupport.h"
#include "common/Path.h"
#include "common/Text.h"
#include <winioctl.h>
#include <algorithm>
#include <cstring>
JL_BEGIN
namespace {
using win::Handle;
constexpr DWORD kShareAll = FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE;
constexpr DWORD kChunk = 1u << 30;
constexpr std::int64_t kEpoch = 11644473600'000000;                // 1601 to 1970, in microseconds

Error failed(const std::string& path, const char* what) { return {ErrorKind::Failed, 0, path + ": " + what}; }
Status done(bool ok, const std::string& path) { if (ok) return std::monostate{}; return win::error(path); }

WallTime timeOf(std::int64_t ticks) { return WallTime(std::chrono::microseconds(ticks / 10 - kEpoch)); }
std::int64_t ticksOf(WallTime t) { return (t.time_since_epoch().count() + kEpoch) * 10; }
bool setTime(HANDLE file, WallTime t) {
    const std::int64_t ticks = ticksOf(t);
    const FILETIME f{static_cast<DWORD>(ticks), static_cast<DWORD>(ticks >> 32)};
    return SetFileTime(file, nullptr, nullptr, &f) != 0;
}
std::uint64_t joined(DWORD high, DWORD low) { return static_cast<std::uint64_t>(high) << 32 | low; }

// Other tags mark files that act as files: OneDrive's, compressed ones.
bool isLink(DWORD attributes, DWORD tag) { return (attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0 && (tag == IO_REPARSE_TAG_SYMLINK || tag == IO_REPARSE_TAG_MOUNT_POINT); }
FileInfo infoOf(DWORD attributes, DWORD tag, std::string_view name) {
    FileInfo i;
    i.type = isLink(attributes, tag) ? FileInfo::Type::Link : attributes & FILE_ATTRIBUTE_DIRECTORY ? FileInfo::Type::Folder : FileInfo::Type::File;
    i.hidden = (attributes & FILE_ATTRIBUTE_HIDDEN) != 0 || name.starts_with('.');
    i.readOnly = i.type == FileInfo::Type::File && (attributes & FILE_ATTRIBUTE_READONLY) != 0;   // on a folder it means a custom icon
    return i;
}
std::optional<FileInfo> infoOf(HANDLE file, std::string_view name) {
    BY_HANDLE_FILE_INFORMATION b{};
    if (!GetFileInformationByHandle(file, &b)) return std::nullopt;
    FILE_ATTRIBUTE_TAG_INFO tag{};
    if (b.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) GetFileInformationByHandleEx(file, FileAttributeTagInfo, &tag, sizeof tag);
    FileInfo i = infoOf(b.dwFileAttributes, tag.ReparseTag, name);
    FILE_STANDARD_INFO sizes{};
    if (i.type == FileInfo::Type::File) i.size = joined(b.nFileSizeHigh, b.nFileSizeLow);
    if (i.type == FileInfo::Type::File && GetFileInformationByHandleEx(file, FileStandardInfo, &sizes, sizeof sizes)) i.allocated = static_cast<std::uint64_t>(sizes.AllocationSize.QuadPart);
    i.modified = timeOf(static_cast<std::int64_t>(joined(b.ftLastWriteTime.dwHighDateTime, b.ftLastWriteTime.dwLowDateTime)));
    i.volume = b.dwVolumeSerialNumber;
    i.id = joined(b.nFileIndexHigh, b.nFileIndexLow);
    return i;
}
Handle openAny(const std::wstring& p, DWORD access, bool followLink, DWORD share = kShareAll) {   // folders too
    return Handle(CreateFileW(p.c_str(), access, share, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | (followLink ? 0 : FILE_FLAG_OPEN_REPARSE_POINT), nullptr));
}

// Explorer can't open or delete a file with such a name, and other programs take it for another one.
bool isUsableName(const std::string& path) {
    const std::string_view name = path::fileName(path, path::Style::Windows);
    return path::safeFileName(name, {'_', SIZE_MAX, true}) == name;
}
Result<std::wstring> newPath(const std::string& path) {
    auto p = win::longPath(path);
    if (p && !isUsableName(path::normalize(path, path::Style::Windows))) return Error{ErrorKind::Malformed, 0, "not a name for a file: " + path};
    return p;
}

// Of REPARSE_DATA_BUFFER, which only the driver kit declares.
struct LinkData { DWORD tag; WORD length, reserved, substituteAt, substituteLength, printAt, printLength; };

Result<std::string> targetOf(const std::wstring& p, const std::string& path) {
    const Handle file = openAny(p, FILE_READ_ATTRIBUTES, false);
    if (!file) return win::error(path);
    alignas(8) std::uint8_t buffer[MAXIMUM_REPARSE_DATA_BUFFER_SIZE];
    DWORD size = 0;
    if (!DeviceIoControl(file.get(), FSCTL_GET_REPARSE_POINT, nullptr, 0, buffer, sizeof buffer, &size, nullptr))
        return GetLastError() == ERROR_NOT_A_REPARSE_POINT ? failed(path, "not a link") : win::error(path);
    LinkData d{};
    if (size < sizeof d) return failed(path, "a damaged link");
    std::memcpy(&d, buffer, sizeof d);
    if (d.tag != IO_REPARSE_TAG_SYMLINK && d.tag != IO_REPARSE_TAG_MOUNT_POINT) return failed(path, "not a link");
    const std::size_t names = sizeof d + (d.tag == IO_REPARSE_TAG_SYMLINK ? sizeof(DWORD) : 0);   // a symbolic link has flags in between
    const std::size_t at = names + (d.printLength ? d.printAt : d.substituteAt), length = d.printLength ? d.printLength : d.substituteLength;
    if (at + length > size) return failed(path, "a damaged link");
    std::wstring name(length / sizeof(wchar_t), L'\0');
    std::memcpy(name.data(), buffer + at, name.size() * sizeof(wchar_t));
    return win::plainPath(name);
}
// Where a write lands: a rename would put a file in place of the link. What it names needn't exist.
Result<std::string> withoutLink(std::string path) {
    for (int i = 0; i < 32; ++i) {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const DWORD attributes = GetFileAttributesW(p.value().c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES || !(attributes & FILE_ATTRIBUTE_REPARSE_POINT)) return path;
        const Handle file = openAny(p.value(), FILE_READ_ATTRIBUTES, false);
        const auto info = file ? infoOf(file.get(), {}) : std::nullopt;
        if (!info || info->type != FileInfo::Type::Link) return path;
        const auto target = targetOf(p.value(), path);
        if (!target) return target;
        path = path::isAbsolute(target.value(), path::Style::Windows) ? target.value() : path::join(path::parent(path, path::Style::Windows), target.value(), path::Style::Windows);
    }
    return failed(path, "too many links");
}

bool writeAll(HANDLE file, ByteView data) {
    while (!data.empty()) {
        DWORD n = 0;
        if (!WriteFile(file, data.data(), static_cast<DWORD>(std::min<std::size_t>(data.size(), kChunk)), &n, nullptr)) return false;
        data = data.subspan(n);
    }
    return true;
}
bool seek(HANDLE file, std::uint64_t to) { LARGE_INTEGER at; at.QuadPart = static_cast<LONGLONG>(to); return SetFilePointerEx(file, at, nullptr, FILE_BEGIN) != 0; }

// The access rules somebody gave this very file. Nothing if it has only those of its folder: a new one gets them anyway.
std::vector<std::uint8_t> ownAccess(const std::wstring& p) {
    DWORD size = 0;
    GetFileSecurityW(p.c_str(), DACL_SECURITY_INFORMATION, nullptr, 0, &size);
    std::vector<std::uint8_t> d(size);
    if (size == 0 || !GetFileSecurityW(p.c_str(), DACL_SECURITY_INFORMATION, d.data(), size, &size)) return {};
    SECURITY_DESCRIPTOR_CONTROL control = 0;
    DWORD revision = 0;
    BOOL present = FALSE, defaulted = FALSE;
    PACL list = nullptr;
    if (!GetSecurityDescriptorControl(d.data(), &control, &revision) || !GetSecurityDescriptorDacl(d.data(), &present, &list, &defaulted) || !present || !list) return {};
    if (control & SE_DACL_PROTECTED) return d;
    for (DWORD i = 0; i < list->AceCount; ++i) {
        void* entry = nullptr;
        if (GetAce(list, i, &entry) && !(static_cast<const ACE_HEADER*>(entry)->AceFlags & INHERITED_ACE)) return d;
    }
    return {};
}

DWORD moveOver(const std::wstring& from, const std::wstring& to, bool writeThrough, bool keepAccess) {
    // This way also works while somebody reads the old file. Windows 10 1709 and later, on NTFS.
    {
        const Handle file(CreateFileW(from.c_str(), DELETE | SYNCHRONIZE, kShareAll, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT | (writeThrough ? FILE_FLAG_WRITE_THROUGH : 0), nullptr));
        std::vector<std::uint64_t> buffer((sizeof(FILE_RENAME_INFO) + to.size() * sizeof(wchar_t)) / 8 + 1);
        FILE_RENAME_INFO* r = reinterpret_cast<FILE_RENAME_INFO*>(buffer.data());
        r->Flags = FILE_RENAME_FLAG_REPLACE_IF_EXISTS | FILE_RENAME_FLAG_POSIX_SEMANTICS;
        r->FileNameLength = static_cast<DWORD>(to.size() * sizeof(wchar_t));
        std::memcpy(r->FileName, to.c_str(), r->FileNameLength);
        if (file && SetFileInformationByHandle(file.get(), FileRenameInfoEx, r, static_cast<DWORD>(buffer.size() * 8))) return ERROR_SUCCESS;
    }
    // Scanners and indexers open new files for a moment.
    for (int i = 0;; ++i) {
        if (MoveFileExW(from.c_str(), to.c_str(), MOVEFILE_REPLACE_EXISTING | (writeThrough ? MOVEFILE_WRITE_THROUGH : 0))) return ERROR_SUCCESS;
        const DWORD code = GetLastError();
        if (code != ERROR_ACCESS_DENIED && code != ERROR_SHARING_VIOLATION) return code;
        // Works beside a reader too, but gives the new file the access rules of the old one.
        if (keepAccess && ReplaceFileW(to.c_str(), from.c_str(), nullptr, REPLACEFILE_IGNORE_MERGE_ERRORS, nullptr, nullptr)) return ERROR_SUCCESS;
        if (i == 10) return code;
        Sleep(static_cast<DWORD>(5 * (i + 1)));
    }
}

// Not every file system puts the tag into its lists.
DWORD tagOf(const std::wstring& p) {
    const Handle file = openAny(p, FILE_READ_ATTRIBUTES, false);
    FILE_ATTRIBUTE_TAG_INFO tag{};
    if (!file || !GetFileInformationByHandleEx(file.get(), FileAttributeTagInfo, &tag, sizeof tag)) return 0;
    return tag.ReparseTag;
}

// Until `each` returns false.
template <class Each> Status eachEntry(HANDLE folder, const std::wstring& where, const std::string& path, const Each& each) {
    BY_HANDLE_FILE_INFORMATION own{};
    if (!GetFileInformationByHandle(folder, &own)) return win::error(path);
    std::vector<std::uint64_t> buffer(8192);
    for (bool first = true;; first = false) {
        if (!GetFileInformationByHandleEx(folder, first ? FileIdBothDirectoryRestartInfo : FileIdBothDirectoryInfo, buffer.data(), static_cast<DWORD>(buffer.size() * 8))) {
            const DWORD code = GetLastError();
            if (code == ERROR_NO_MORE_FILES || (first && code == ERROR_FILE_NOT_FOUND)) return std::monostate{};
            return win::error(path, code);
        }
        const std::uint8_t* at = reinterpret_cast<const std::uint8_t*>(buffer.data());
        while (true) {
            const auto* e = reinterpret_cast<const FILE_ID_BOTH_DIR_INFO*>(at);
            const std::wstring_view name(e->FileName, e->FileNameLength / sizeof(wchar_t));
            if (name != L"." && name != L"..") {
                FolderEntry f{win::narrow(name), {}};
                DWORD tag = 0;
                if (e->FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) tag = e->EaSize != 0 ? e->EaSize : tagOf(where + L'\\' + std::wstring(name));   // of a reparse point this field is the tag
                f.info = infoOf(e->FileAttributes, tag, f.name);
                if (f.info.type == FileInfo::Type::File) f.info.size = static_cast<std::uint64_t>(e->EndOfFile.QuadPart);
                if (f.info.type == FileInfo::Type::File) f.info.allocated = static_cast<std::uint64_t>(e->AllocationSize.QuadPart);
                f.info.modified = timeOf(e->LastWriteTime.QuadPart);
                f.info.volume = own.dwVolumeSerialNumber;
                f.info.id = static_cast<std::uint64_t>(e->FileId.QuadPart);
                if (!each(std::move(f))) return std::monostate{};
            }
            if (e->NextEntryOffset == 0) break;
            at += e->NextEntryOffset;
        }
    }
}

Result<std::vector<FolderEntry>> entriesOf(HANDLE folder, const std::wstring& where, const std::string& path) {
    std::vector<FolderEntry> out;
    if (const Status read = eachEntry(folder, where, path, [&](FolderEntry&& e) { out.push_back(std::move(e)); return true; }); !read) return read.error();
    return out;
}

constexpr DWORD kReadOnly = FILE_ATTRIBUTE_READONLY;
// What can be set back. 0 would leave everything as it is.
DWORD withoutReadOnly(DWORD attributes) { const DWORD rest = attributes & ~(kReadOnly | FILE_ATTRIBUTE_REPARSE_POINT); return rest ? rest : FILE_ATTRIBUTE_NORMAL; }

bool deleteOne(const std::wstring& p, DWORD attributes) {
    // On the Mac the folder decides about deleting, not the file's own mark.
    if (attributes & kReadOnly) SetFileAttributesW(p.c_str(), withoutReadOnly(attributes));
    return (attributes & FILE_ATTRIBUTE_DIRECTORY ? RemoveDirectoryW(p.c_str()) : DeleteFileW(p.c_str())) != 0;
}
Status deleteTree(const std::wstring& p, const std::string& path) {
    const DWORD attributes = GetFileAttributesW(p.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) return win::error(path);
    if (attributes & FILE_ATTRIBUTE_DIRECTORY) {
        // While it is open without FILE_SHARE_DELETE nobody can put a link in its place, so the paths below stay inside it.
        const Handle folder = openAny(p, FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES, false, FILE_SHARE_READ | FILE_SHARE_WRITE);
        if (!folder) return win::error(path);
        const auto info = infoOf(folder.get(), {});
        if (!info) return win::error(path);
        if (info->type == FileInfo::Type::Folder) {
            const auto entries = entriesOf(folder.get(), p, path);
            if (!entries) return entries.error();
            for (const FolderEntry& e : entries.value()) {
                const auto name = win::wide(e.name);
                if (!name) return failed(path, "a name that isn't Unicode");
                const Status inner = deleteTree(p + L'\\' + *name, path + '\\' + e.name);
                if (!inner && inner.error().kind != ErrorKind::NotFound) return inner;
            }
        }
    }
    return done(deleteOne(p, attributes), path);
}

class WinFiles final : public Files {
public:
    Result<Bytes> read(const std::string& path, std::uint64_t maxBytes) override {
        const auto f = open(path);
        if (!f) return f.error();
        const Error tooLarge{ErrorKind::TooLarge, 0, path};
        if (f.value()->size > maxBytes) return tooLarge;
        auto data = readFrom(*f.value(), path, 0, maxBytes == UINT64_MAX ? maxBytes : maxBytes + 1);
        if (data && data.value().size() > maxBytes) return tooLarge;
        return data;
    }
    Result<Bytes> readRange(const std::string& path, std::uint64_t offset, std::size_t length) override {
        const auto f = open(path);
        if (!f) return f.error();
        if (offset >= f.value()->size) return Bytes();
        return readFrom(*f.value(), path, offset, length);
    }

    Status write(const std::string& asked, ByteView data, const WriteOptions& options) override {
        const auto resolved = withoutLink(asked);
        if (!resolved) return resolved.error();
        const std::string& path = resolved.value();
        const auto to = newPath(path);
        if (!to) return to.error();
        const std::wstring& p = to.value();
        const DWORD old = GetFileAttributesW(p.c_str());
        const bool exists = old != INVALID_FILE_ATTRIBUTES;
        if (exists) {
            if (options.createNew) return win::error(path, ERROR_FILE_EXISTS);
            if (old & FILE_ATTRIBUTE_DIRECTORY) return failed(path, "a folder");
            if (old & FILE_ATTRIBUTE_READONLY) return win::error(path, ERROR_ACCESS_DENIED);
        }
        std::optional<win::PrivateAccess> onlyUser;
        if (options.privateToUser && !onlyUser.emplace()) return failed(path, "no access rules");

        if (!options.atomic) {
            const DWORD how = exists ? TRUNCATE_EXISTING : options.createNew ? CREATE_NEW : CREATE_ALWAYS;
            Handle file(CreateFileW(p.c_str(), GENERIC_WRITE | (onlyUser ? WRITE_DAC : 0), FILE_SHARE_READ | FILE_SHARE_DELETE, onlyUser ? onlyUser->get() : nullptr, how, FILE_ATTRIBUTE_NORMAL, nullptr));
            if (!file) return win::error(path);
            if (exists && onlyUser && !SetKernelObjectSecurity(file.get(), DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION, onlyUser->get()->lpSecurityDescriptor)) return win::error(path);
            return finish(file.get(), path, data, options);
        }

        std::vector<std::uint8_t> kept;
        if (exists && !onlyUser) kept = ownAccess(p);
        SECURITY_ATTRIBUTES keptAccess{sizeof(SECURITY_ATTRIBUTES), kept.data(), FALSE};
        SECURITY_ATTRIBUTES* access = onlyUser ? onlyUser->get() : kept.empty() ? nullptr : &keptAccess;
        const auto temporaryPath = win::longPath(path::join(path::parent(path, path::Style::Windows), ".jl-" + Uuid::random().text(false).substr(0, 18) + ".tmp", path::Style::Windows));
        if (!temporaryPath) return temporaryPath.error();
        const std::wstring& temporary = temporaryPath.value();
        const DWORD marks = exists ? old & (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM) : 0;
        Status written = std::monostate{};
        {
            const Handle file(CreateFileW(temporary.c_str(), GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_DELETE, access, CREATE_NEW, marks ? marks : FILE_ATTRIBUTE_NORMAL, nullptr));
            if (!file) return win::error(path);
            written = finish(file.get(), path, data, options);
        }
        if (written) {
            if (!options.createNew) { const DWORD code = moveOver(temporary, p, options.flush, !options.privateToUser); if (code != ERROR_SUCCESS) written = win::error(path, code); }
            else if (!MoveFileExW(temporary.c_str(), p.c_str(), options.flush ? MOVEFILE_WRITE_THROUGH : 0)) written = win::error(path);
        }
        if (!written) DeleteFileW(temporary.c_str());
        return written;
    }

    Status append(const std::string& path, ByteView data) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const DWORD attributes = GetFileAttributesW(p.value().c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES) { if (const auto made = newPath(path); !made) return made.error(); }
        else if (attributes & FILE_ATTRIBUTE_DIRECTORY) return failed(path, "a folder");
        // With this access alone each write goes to the end, whoever else writes.
        const Handle file(CreateFileW(p.value().c_str(), FILE_APPEND_DATA | SYNCHRONIZE, kShareAll, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr));
        return done(file && writeAll(file.get(), data), path);
    }
    Status writeAt(const std::string& path, std::uint64_t offset, ByteView data) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const Handle file(CreateFileW(p.value().c_str(), GENERIC_WRITE, kShareAll, nullptr, OPEN_EXISTING, 0, nullptr));
        if (!file) {
            const Error why = win::error(path);
            const DWORD attributes = GetFileAttributesW(p.value().c_str());
            return attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) ? failed(path, "a folder") : why;
        }
        if (offset > INT64_MAX) return failed(path, "too far");
        return done(seek(file.get(), offset) && writeAll(file.get(), data), path);
    }

    Result<FileInfo> stat(const std::string& path, bool followLink) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const Handle file = openAny(p.value(), FILE_READ_ATTRIBUTES, followLink);
        if (!file) return win::error(path);
        const auto info = infoOf(file.get(), path::fileName(path, path::Style::Windows));
        if (!info) return win::error(path);
        return *info;
    }
    Result<std::string> linkTarget(const std::string& path) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        return targetOf(p.value(), path);
    }
    Result<std::vector<FolderEntry>> list(const std::string& folder) override {
        std::vector<FolderEntry> out;
        if (const Status read = entries(folder, [&](FolderEntry&& e) { out.push_back(std::move(e)); return true; }); !read) return read.error();
        return out;
    }
    Status visit(const std::string& folder, const std::function<bool(const std::string&, FileInfo::Type)>& each) override {
        return entries(folder, [&](FolderEntry&& e) { return each(e.name, e.info.type); });
    }
    bool isExecutable(const std::string& path) override {
        const std::string_view extension = path::extension(path, path::Style::Windows);
        return (text::equalsAsciiCase(extension, "exe") || text::equalsAsciiCase(extension, "com")) && Files::isExecutable(path);
    }

    Status makeFolder(const std::string& path, bool parents, bool privateToUser) override {
        const auto p = newPath(path);
        if (!p) return p.error();
        std::optional<win::PrivateAccess> onlyUser;
        if (privateToUser && !onlyUser.emplace()) return failed(path, "no access rules");
        if (CreateDirectoryW(p.value().c_str(), onlyUser ? onlyUser->get() : nullptr)) return std::monostate{};
        const DWORD why = GetLastError();
        if (!parents) return win::error(path, why);
        const auto isFolder = [&] { const auto i = stat(path, true); return i && i.value().type == FileInfo::Type::Folder; };
        if (isFolder()) return std::monostate{};
        if (why != ERROR_PATH_NOT_FOUND) return win::error(path, why);
        const std::string above = path::parent(path::normalize(path, path::Style::Windows), path::Style::Windows);
        if (above == path::root(path, path::Style::Windows)) return win::error(path, why);
        if (const Status up = makeFolder(above, true, privateToUser); !up) return up;
        if (CreateDirectoryW(p.value().c_str(), onlyUser ? onlyUser->get() : nullptr)) return std::monostate{};
        const Error again = win::error(path);
        if (isFolder()) return std::monostate{};                   // another thread was faster
        return again;
    }
    Status rename(const std::string& from, const std::string& to, bool replace) override { return move(from, to, replace, false); }
    Status replaceFile(const std::string& from, const std::string& to) override { return move(from, to, true, true); }
    Status copy(const std::string& from, const std::string& to) override {
        const auto a = win::longPath(from), b = newPath(to);
        if (!a) return a.error();
        if (!b) return b.error();
        const auto source = stat(from, true);
        if (!source) return source.error();
        if (GetFileAttributesW(b.value().c_str()) != INVALID_FILE_ATTRIBUTES) return win::error(to, ERROR_ALREADY_EXISTS);
        if (source.value().type != FileInfo::Type::Folder) return copyFile(a.value(), b.value(), to);
        const auto real = realPath(from);
        if (!real) return real.error();
        if (isInside(to, real.value())) return failed(to, "inside the folder that is copied");
        const auto folder = win::longPath(real.value());
        if (!folder) return folder.error();
        if (!CreateDirectoryW(b.value().c_str(), nullptr)) return win::error(to);
        const Status copied = copyInto(folder.value(), b.value(), to);
        if (!copied) deleteTree(b.value(), to);
        return copied;
    }
    Status remove(const std::string& path) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const DWORD attributes = GetFileAttributesW(p.value().c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES) return win::error(path);
        if (deleteOne(p.value(), attributes)) return std::monostate{};
        return GetLastError() == ERROR_DIR_NOT_EMPTY ? failed(path, "not empty") : win::error(path);
    }
    Status removeTree(const std::string& path) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const std::string plain = win::plainPath(p.value());
        if (plain == path::normalize(path::root(plain, path::Style::Windows), path::Style::Windows)) return win::error(path, ERROR_ACCESS_DENIED);
        return deleteTree(p.value(), plain);
    }
    Status setModified(const std::string& path, WallTime t) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const Handle file = openAny(p.value(), FILE_WRITE_ATTRIBUTES, true);
        return done(file && setTime(file.get(), t), path);
    }
    Result<std::uint64_t> freeSpace(const std::string& path) override {
        const auto info = stat(path, true);
        if (!info) return info.error();
        const auto p = win::longPath(info.value().type == FileInfo::Type::Folder ? path : path::parent(path, path::Style::Windows));
        if (!p) return p.error();
        ULARGE_INTEGER free{};
        if (!GetDiskFreeSpaceExW((p.value() + L'\\').c_str(), &free, nullptr, nullptr)) return win::error(path);
        return free.QuadPart;
    }
    Result<std::string> realPath(const std::string& path) override {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        const Handle file = openAny(p.value(), FILE_READ_ATTRIBUTES, true);
        if (!file) return win::error(path);
        std::wstring out(MAX_PATH, L'\0');
        while (true) {
            const DWORD n = GetFinalPathNameByHandleW(file.get(), out.data(), static_cast<DWORD>(out.size()), FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
            if (n == 0) return win::error(path);
            const bool fits = n < out.size();
            out.resize(n);
            if (fits) return win::plainPath(out);
        }
    }

private:
    template <class Each> static Status entries(const std::string& folder, const Each& each) {
        const auto p = win::longPath(folder);
        if (!p) return p.error();
        const Handle h = openAny(p.value(), FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES, true);
        if (!h) return win::error(folder);
        const auto info = infoOf(h.get(), {});
        if (!info) return win::error(folder);
        if (info->type != FileInfo::Type::Folder) return failed(folder, "not a folder");
        return eachEntry(h.get(), p.value(), folder, each);
    }
    Status move(const std::string& from, const std::string& to, bool replace, bool overReadOnly) {
        const auto a = win::longPath(from), b = newPath(to);
        if (!a) return a.error();
        if (!b) return b.error();
        const auto source = stat(from, false);
        if (!source) return source.error();
        if (a.value() == b.value()) return std::monostate{};
        const auto target = stat(to, false);
        const bool same = target && source.value().id == target.value().id && source.value().volume == target.value().volume
            && CompareStringOrdinal(a.value().c_str(), -1, b.value().c_str(), -1, TRUE) == CSTR_EQUAL;   // only the case changes
        const bool isFolder = source.value().type == FileInfo::Type::Folder;
        if (isFolder && !same && isInside(to, from)) return failed(to, "inside the folder that is moved");
        if (target && !same) {
            if (!replace) return win::error(to, ERROR_ALREADY_EXISTS);
            if (isFolder != (target.value().type == FileInfo::Type::Folder)) return failed(to, "of another kind");
            if (target.value().readOnly && !overReadOnly) return win::error(to, ERROR_ACCESS_DENIED);
            const DWORD attributes = GetFileAttributesW(b.value().c_str());
            if (attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY)) {
                // Windows replaces no folder, so for a moment there is none.
                if (!RemoveDirectoryW(b.value().c_str())) return win::error(to, GetLastError() == ERROR_DIR_NOT_EMPTY ? ERROR_ALREADY_EXISTS : GetLastError());
            } else {
                const bool locked = attributes != INVALID_FILE_ATTRIBUTES && (attributes & kReadOnly) != 0;
                if (locked) SetFileAttributesW(b.value().c_str(), withoutReadOnly(attributes));
                const DWORD code = moveOver(a.value(), b.value(), false, false);
                if (code == ERROR_SUCCESS) return std::monostate{};
                if (locked) SetFileAttributesW(b.value().c_str(), withoutReadOnly(attributes) | kReadOnly);
                return win::error(to, code);
            }
        }
        return done(MoveFileExW(a.value().c_str(), b.value().c_str(), 0) != 0, to);
    }
    struct Opened { Handle handle; std::uint64_t size; };
    static Result<std::shared_ptr<Opened>> open(const std::string& path) {
        const auto p = win::longPath(path);
        if (!p) return p.error();
        Handle file = openAny(p.value(), GENERIC_READ, true);
        if (!file) return win::error(path);
        const auto info = infoOf(file.get(), {});
        if (!info) return win::error(path);
        if (info->type != FileInfo::Type::File || GetFileType(file.get()) != FILE_TYPE_DISK) return failed(path, "not a file");
        return std::make_shared<Opened>(Opened{std::move(file), info->size});
    }
    static Result<Bytes> readFrom(const Opened& f, const std::string& path, std::uint64_t offset, std::uint64_t most) {
        if (!seek(f.handle.get(), offset)) return win::error(path);
        Bytes out(static_cast<std::size_t>(std::min(most, f.size - offset)));
        std::size_t size = 0;
        while (size < most) {
            if (size == out.size()) out.resize(static_cast<std::size_t>(std::min<std::uint64_t>(most, size + 65536)));   // it grew, or this looks for its end
            DWORD n = 0;
            if (!ReadFile(f.handle.get(), out.data() + size, static_cast<DWORD>(std::min<std::size_t>(out.size() - size, kChunk)), &n, nullptr)) return win::error(path);
            if (n == 0) break;
            size += n;
        }
        out.resize(size);
        return out;
    }
    static Status finish(HANDLE file, const std::string& path, ByteView data, const WriteOptions& options) {
        if (!writeAll(file, data)) return win::error(path);
        if (options.modified && !setTime(file, *options.modified)) return win::error(path);
        if (options.flush && !FlushFileBuffers(file)) return win::error(path);
        return std::monostate{};
    }
    // By the real paths: the folder may have been reached through a link or in another case.
    bool isInside(const std::string& path, const std::string& folder) {
        const auto a = realPath(path::parent(path::normalize(path, path::Style::Windows), path::Style::Windows)), b = realPath(folder);
        if (!a || !b) return false;
        auto inner = win::wide(a.value() + '\\'), outer = win::wide(b.value() + '\\');
        if (!inner || !outer || inner->size() < outer->size()) return false;
        return CompareStringOrdinal(inner->c_str(), static_cast<int>(outer->size()), outer->c_str(), static_cast<int>(outer->size()), TRUE) == CSTR_EQUAL;
    }
    static Status copyFile(const std::wstring& from, const std::wstring& to, const std::string& path) {
        return done(CopyFileExW(from.c_str(), to.c_str(), nullptr, nullptr, nullptr, COPY_FILE_FAIL_IF_EXISTS) != 0, path);
    }
    static Status copyInto(const std::wstring& from, const std::wstring& to, const std::string& path) {
        const Handle folder = openAny(from, FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES, true);
        if (!folder) return win::error(path);
        const auto entries = entriesOf(folder.get(), from, path);
        if (!entries) return entries.error();
        for (const FolderEntry& e : entries.value()) {
            const auto name = win::wide(e.name);
            if (!name) return failed(path, "a name that isn't Unicode");
            const std::wstring source = from + L'\\' + *name, target = to + L'\\' + *name;
            const std::string inner = path + '\\' + e.name;
            Status s = std::monostate{};
            if (e.info.type == FileInfo::Type::File) s = copyFile(source, target, inner);
            else if (e.info.type == FileInfo::Type::Link) {
                const auto named = targetOf(source, inner);
                const auto w = named ? win::wide(named.value()) : std::nullopt;
                const DWORD attributes = GetFileAttributesW(source.c_str());
                const DWORD kind = attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) ? SYMBOLIC_LINK_FLAG_DIRECTORY : 0;
                if (!w) return failed(inner, "a damaged link");
                s = done(CreateSymbolicLinkW(target.c_str(), w->c_str(), kind | SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE) != 0, inner);
            } else {
                s = done(CreateDirectoryW(target.c_str(), nullptr) != 0, inner);
                if (s) s = copyInto(source, target, inner);
            }
            if (!s) return s;
        }
        const Handle made = openAny(to, FILE_WRITE_ATTRIBUTES, true);
        if (const auto info = infoOf(folder.get(), {}); made && info) setTime(made.get(), info->modified);
        return std::monostate{};
    }
};
}
std::shared_ptr<Files> makeFiles() { return std::make_shared<WinFiles>(); }
JL_END
