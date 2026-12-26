//
//  IntakeTagReread.cpp
//  foo_jl_intake
//
//  See IntakeTagReread.h.
//

#include "intake/IntakeTagReread.h"

#include "intake/IntakePath.h"
#include "intake/IntakeSettingsParse.h"  // lexicalAbsolutePath
#include "intake/IntakeSwapPlanner.h"  // aliasMountPaths, linkFormFor, otherNormalizationForm

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

bool tagRelativePathUsable(std::string_view path, path::Style style) {
    const bool windows = style == path::Style::Windows;
    if (path.empty()) return false;
    if (windows && path.find(':') != std::string_view::npos) return false;
    if (path.find('\0') != std::string_view::npos) return false;
    size_t start = 0;
    while (start <= path.size()) {
        size_t slash = path.find_first_of(windows ? "/\\" : "/", start);
        if (slash == std::string_view::npos) slash = path.size();
        const std::string_view segment = path.substr(start, slash - start);
        if (segment.empty() || segment == "." || segment == "..") return false;
        start = slash + 1;
    }
    return true;
}

std::string tagCleanReleaseDir(std::string_view releaseDir, path::Style style) {
    std::string clean;
    if (!path::isAbsolute(releaseDir, style)) return std::string();  // "file://" and what is no folder
    if (normalizePath(releaseDir, clean, style) != PathStatus::Ok) return std::string();
    if (style == path::Style::Posix) return clean;
    // The folder's own bytes, with the key's drive letter.
    std::string dir = lexicalAbsolutePath(releaseDir, style);
    if (dir.size() > 1 && dir[1] == ':') dir[0] = clean[0];
    return dir;
}

std::string tagOtherSpelling(std::string_view file, path::Style style) {
    return style == path::Style::Windows ? otherNormalizationForm(file) : std::string();
}

TagRereadTarget tagRereadTarget(std::string_view releaseDir, const std::vector<std::string> &relativePaths,
                                bool allFiles, const TagKeyFunction &key, path::Style style) {
    TagRereadTarget t;
    t.allFiles = allFiles;
    t.dir = tagCleanReleaseDir(releaseDir, style);
    if (t.dir.empty()) {
        t.why = releaseDir.empty() ? "intake named no release folder" : "the release folder is not an absolute path";
        return t;
    }
    if (allFiles && !key(t.dir, t.dirKey)) t.dirKey.clear();
    for (const std::string &rel : relativePaths) {
        if (!tagRelativePathUsable(rel, style)) {
            t.dropped++;
            continue;
        }
        std::string file = pathInFolder(t.dir, rel, style);
        if (std::find(t.files.begin(), t.files.end(), file) != t.files.end()) continue;
        std::string fileKey;
        if (key(file, fileKey)) t.fileKeys.insert(fileKey);
        t.files.push_back(std::move(file));
    }
    if (allFiles && t.dirKey.empty()) t.why = "the release folder has no match key";
    return t;
}

std::vector<std::string> tagLinkPaths(std::string_view file, const std::vector<MountEntry> &mounts,
                                      const std::vector<MountAliases::LinkEntry> &links, path::Style style) {
    std::vector<std::string> out;
    if (links.empty()) return out;
    auto add = [&out](std::string path) {
        if (!path.empty() && std::find(out.begin(), out.end(), path) == out.end()) out.push_back(std::move(path));
    };
    const std::vector<std::string> candidates = aliasMountPaths(mounts, file, style);
    for (const MountAliases::LinkEntry &link : links) {
        const std::string path = linkFormFor(candidates, {link}, {link.linkKey}, style).path;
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
    if (entryKey.size() <= dir.size() + (dir.back() == '/' && dir != "/" ? 0 : 1)) return false;
    return isKeyUnder(entryKey, dir, false);
}

JL_COMPONENT_END
