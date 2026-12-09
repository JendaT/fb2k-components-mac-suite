//
//  IntakeTagReread.mm
//  foo_jl_intake
//
//  See IntakeTagReread.h.
//

#include "IntakeTagReread.h"

#include "IntakePath.h"

#include <algorithm>

namespace intake {

bool tagRelativePathUsable(std::string_view path) {
    if (path.empty() || path.front() == '/' || path.back() == '/') return false;
    if (path.find('\0') != std::string_view::npos) return false;
    size_t start = 0;
    while (start <= path.size()) {
        size_t slash = path.find('/', start);
        if (slash == std::string_view::npos) slash = path.size();
        const std::string_view segment = path.substr(start, slash - start);
        if (segment.empty() || segment == "." || segment == "..") return false;
        start = slash + 1;
    }
    return true;
}

std::string tagMacReleaseDir(std::string_view releaseDir, const LibraryPrefix &prefix) {
    std::string clean;
    if (releaseDir.empty() || releaseDir.front() != '/') return std::string();
    if (normalizePath(releaseDir, clean) != PathStatus::Ok) return std::string();
    std::string out;
    rewriteLibraryPrefix(prefix, clean, out);
    return out;
}

TagRereadTarget tagRereadTarget(std::string_view releaseDir, const std::vector<std::string> &relativePaths,
                                bool allFiles, const LibraryPrefix &prefix, const TagKeyFunction &key) {
    TagRereadTarget t;
    t.allFiles = allFiles;
    t.macDir = tagMacReleaseDir(releaseDir, prefix);
    if (t.macDir.empty()) {
        t.why = releaseDir.empty() ? "intake named no release folder" : "the release folder is not an absolute path";
        return t;
    }
    if (allFiles && !key(t.macDir, t.dirKey)) t.dirKey.clear();
    for (const std::string &rel : relativePaths) {
        if (!tagRelativePathUsable(rel)) {
            t.dropped++;
            continue;
        }
        std::string file = t.macDir == "/" ? "/" + rel : t.macDir + "/" + rel;
        if (std::find(t.macFiles.begin(), t.macFiles.end(), file) != t.macFiles.end()) continue;
        std::string fileKey;
        if (key(file, fileKey)) t.fileKeys.insert(fileKey);
        t.macFiles.push_back(std::move(file));
    }
    if (allFiles && t.dirKey.empty()) t.why = "the release folder has no match key";
    return t;
}

std::vector<std::string> tagLinkPaths(std::string_view macFile, const std::vector<MountEntry> &mounts,
                                      const std::vector<MountAliases::LinkEntry> &links) {
    std::vector<std::string> out;
    if (links.empty()) return out;
    auto add = [&out](std::string path) {
        if (!path.empty() && std::find(out.begin(), out.end(), path) == out.end()) out.push_back(std::move(path));
    };
    const std::vector<std::string> candidates = aliasMountPaths(mounts, macFile);
    for (const MountAliases::LinkEntry &link : links) {
        const std::string path = linkFormFor(candidates, {link}, {link.linkKey}).path;
        add(path);
        add(otherNormalizationForm(path));
    }
    return out;
}

bool tagRereadMatches(const TagRereadTarget &target, std::string_view entryKey) {
    if (entryKey.empty()) return false;
    if (target.fileKeys.count(std::string(entryKey))) return true;
    if (!target.allFiles || target.dirKey.empty()) return false;
    const std::string &dir = target.dirKey;
    if (entryKey.size() <= dir.size() + 1) return false;
    if (entryKey.compare(0, dir.size(), dir) != 0) return false;
    return dir == "/" || entryKey[dir.size()] == '/';
}

} // namespace intake
