#include "album_art/CoverWriter.h"
#include "common/Text.h"

#include <algorithm>
#include <set>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr const char* kExtensions[] = {"jpg", "jpeg", "png", "webp", "gif", "bmp", "tif"};
constexpr int kMostOldNames = 1000;

std::string lowered(std::string_view name) { return text::lowerAscii(text::normalize(name, text::Form::Composed)); }

std::string oldName(RemoteType type, std::string_view extension, int n) {
    return std::string("old-") + coverFileName(type, CoverName::Cover) + (n > 1 ? "-" + std::to_string(n) : "") + "." + std::string(extension);
}

// As Files writes them: ".jl-1a2b3c4d-5e6f-4a7b.tmp"
std::string hiddenName() { return ".jl-" + Uuid::random().text(false).substr(0, 18) + ".tmp"; }
bool isHiddenName(std::string_view name) {
    constexpr std::string_view kForm = ".jl-xxxxxxxx-xxxx-xxxx.tmp";
    return std::ranges::equal(name, kForm, [](char c, char f) { return f == 'x' ? (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') : c == f; });
}

SaveReport failed(const Error& error, std::string path) {
    SaveReport r{.end = SaveEnd::Failed, .path = std::move(path), .existing = {}, .moved = {}, .message = "the file couldn't be written"};
    switch (error.kind) {
        case ErrorKind::Denied: r.end = SaveEnd::ReadOnly; r.message = "the folder or a file in it can't be written to"; break;
        case ErrorKind::NotFound:                                  // the folder, which was there: mostly its disk has gone
        case ErrorKind::Timeout:
        case ErrorKind::Unreachable: r.end = SaveEnd::Unreachable; r.message = "the folder can't be reached"; break;
        case ErrorKind::NoSpace: r.end = SaveEnd::NoSpace; r.message = "there is no space left"; break;
        case ErrorKind::Exists: r.message = "something else has this name"; break;
        default: break;
    }
    return r;
}

SaveReport exists(const std::vector<FolderPicture>& there, std::string path) {
    SaveReport r{.end = SaveEnd::Exists, .path = std::move(path), .existing = {}, .moved = {}, .message = "there is a picture already"};
    for (const FolderPicture& p : there) r.existing.push_back(p.path);
    return r;
}

}  // namespace

const char* coverFileName(RemoteType type, CoverName name) {
    if (type != RemoteType::Front) return remoteTypeFileName(type);
    return name == CoverName::Front ? "front" : name == CoverName::Folder ? "folder" : "cover";
}

Result<std::vector<FolderPicture>> picturesOf(Files& files, const std::string& folder, RemoteType type, path::Style style) {
    auto listed = files.list(folder);
    if (!listed) return listed.error();
    std::set<std::string> wanted, taken;
    for (const CoverName name : {CoverName::Cover, CoverName::Front, CoverName::Folder})
        for (const char* extension : kExtensions) wanted.insert(std::string(coverFileName(type, name)) + "." + extension);
    for (const FolderEntry& e : listed.value()) taken.insert(lowered(e.name));

    std::ranges::sort(listed.value(), {}, &FolderEntry::name);
    std::vector<FolderPicture> pictures;
    for (const FolderEntry& e : listed.value()) {
        if ((e.info.type != FileInfo::Type::File && e.info.type != FileInfo::Type::Link) || !wanted.contains(lowered(e.name))) continue;
        std::string aside;
        for (int n = 1; aside.empty() || !taken.insert(lowered(aside)).second; ++n) aside = oldName(type, path::extension(e.name, style), n);
        pictures.push_back({path::join(folder, e.name, style), e.info.type == FileInfo::Type::File && e.info.size == 0, std::move(aside)});
    }
    return pictures;
}

SaveReport savedAs(const Status& written, std::string path) {
    if (!written) return failed(written.error(), std::move(path));
    return {.end = SaveEnd::Saved, .path = std::move(path), .existing = {}, .moved = {}, .message = {}};
}

SaveReport saveCover(Files& files, const MoveToTrash& moveToTrash, const SaveJob& job, path::Style style) {
    const std::string file = path::join(job.folder, std::string(coverFileName(job.type, job.name)) + "." + pictureExtension(job.picture.format), style);
    const auto there = picturesOf(files, job.folder, job.type, style);
    if (!there) return failed(there.error(), file);
    const std::vector<FolderPicture>& old = there.value();
    if (!std::ranges::all_of(old, [&](const FolderPicture& p) { return std::ranges::count(job.replace, p.path) > 0; })) return exists(old, file);

    // Meanwhile somebody else may have put one there. If there is none, a folder has the name.
    const auto notSaved = [&](const Error& error) {
        if (error.kind == ErrorKind::Exists) {
            const auto now = picturesOf(files, job.folder, job.type, style);
            if (now && !now.value().empty()) return exists(now.value(), file);
        }
        return failed(error, file);
    };
    if (old.empty()) {
        const Status written = files.write(file, *job.picture.bytes, {.createNew = true, .flush = true});
        return written ? savedAs(written, file) : notSaved(written.error());
    }

    const std::string hidden = path::join(job.folder, hiddenName(), style);
    if (const Status written = files.write(hidden, *job.picture.bytes, {.atomic = false, .createNew = true, .flush = true}); !written) {
        files.remove(hidden);
        return failed(written.error(), file);
    }
    std::vector<Moved> moved;
    std::optional<Error> error;
    for (const FolderPicture& p : old) {
        Status renamed = std::monostate{};
        std::string to;
        for (int n = 1; n <= kMostOldNames; ++n) {
            to = path::join(job.folder, oldName(job.type, path::extension(p.path, style), n), style);
            renamed = files.rename(p.path, to, false);
            if (renamed || renamed.error().kind != ErrorKind::Exists) break;
        }
        if (!renamed) {
            error = renamed.error();
            if (error->kind == ErrorKind::Exists) error->kind = ErrorKind::Failed;   // all the names are taken, not the picture's
            break;
        }
        moved.push_back({p.path, to});
    }
    if (!error) {
        if (const Status renamed = files.rename(hidden, file, false); !renamed) error = renamed.error();
    }
    if (error) {
        std::erase_if(moved, [&](const Moved& m) { return static_cast<bool>(files.rename(m.to, m.from, false)); });
        files.remove(hidden);
        SaveReport r = notSaved(*error);
        r.moved = std::move(moved);
        for (const Moved& m : r.moved) r.message += "; " + std::string(path::fileName(m.from, style)) + " is called " + std::string(path::fileName(m.to, style)) + " now";
        return r;
    }

    SaveReport r = savedAs(std::monostate{}, file);
    for (std::size_t i = 0; i < moved.size(); ++i) {
        if (old[i].damaged && files.remove(moved[i].to)) continue;   // nothing in it to keep
        if (auto trash = moveToTrash(moved[i].to)) moved[i] = {moved[i].from, std::move(trash.value()), true};
        r.moved.push_back(std::move(moved[i]));
    }
    return r;
}

void removeLeftovers(Files& files, const std::string& folder, WallTime now, path::Style style) {
    const auto listed = files.list(folder);
    if (!listed) return;
    for (const FolderEntry& e : listed.value()) {
        if (e.info.type == FileInfo::Type::File && isHiddenName(e.name) && e.info.modified < now - std::chrono::days(1)) files.remove(path::join(folder, e.name, style));
    }
}

JL_COMPONENT_END
