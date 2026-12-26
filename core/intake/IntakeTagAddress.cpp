//
//  IntakeTagAddress.cpp
//  foo_jl_intake
//

#include "intake/IntakeTagAddress.h"

#include "common/Text.h"
#include "intake/IntakePath.h"

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

namespace {

// The IntakePath key of `path` (lexical, NFC, file:// stripped), or "".
std::string keyOf(std::string_view path, path::Style style) {
    std::string out;
    return normalizePath(path, out, style) == PathStatus::Ok ? out : std::string();
}

// `path` is `mountPoint` or lies under it, the mount point part ignoring
// ASCII case (volume names), whole components.
bool underFold(std::string_view path, std::string_view mountPoint) {
    if (mountPoint.empty() || path.size() < mountPoint.size()) return false;
    if (mountPoint == "/") return !path.empty() && path[0] == '/';
    if (!text::equalsAsciiCase(path.substr(0, mountPoint.size()), mountPoint)) return false;
    return path.size() == mountPoint.size() || path[mountPoint.size()] == '/';
}

// The mount point of a second mount without its "-<digits>" suffix, or ""
// when the last component has none.
std::string withoutMountSuffix(std::string_view mountPoint) {
    const size_t slash = mountPoint.rfind('/');
    if (slash == std::string_view::npos) return std::string();
    std::string_view last = mountPoint.substr(slash + 1);
    const size_t dash = last.rfind('-');
    if (dash == std::string_view::npos || dash == 0 || dash + 1 == last.size()) return std::string();
    for (size_t i = dash + 1; i < last.size(); i++) {
        if (last[i] < '0' || last[i] > '9') return std::string();
    }
    return std::string(mountPoint.substr(0, slash + 1 + dash));
}

// Step 2: a share link the key lies under (the longest), as its target.
std::string throughLinks(const std::string &key, const std::vector<MountAliases::LinkEntry> &links, path::Style style) {
    const MountAliases::LinkEntry *best = nullptr;
    for (const MountAliases::LinkEntry &link : links) {
        if (link.linkKey.empty() || !pathAtOrUnder(key, link.linkKey, style)) continue;
        if (!best || link.linkKey.size() > best->linkKey.size()) best = &link;
    }
    if (!best) return key;
    std::string target = keyOf(best->rawTarget, style);
    if (target.empty()) return key;
    // The key of a whole drive or share ends in "/" already.
    return keyOf(target + (best->linkKey.back() == '/' ? "/" : "") + key.substr(best->linkKey.size()), style);
}

// Step 3: a second mount of an SMB share moves to the share's first mount
// point.
std::string toFirstMount(const std::string &key, const std::vector<MountEntry> &mounts) {
    const MountEntry *owner = nullptr;
    std::string ownerKey;
    for (const MountEntry &m : mounts) {
        std::string mp = keyOf(m.mountPoint, path::Style::Posix);
        if (mp.empty() || !underFold(key, mp)) continue;
        if (!owner || mp.size() >= ownerKey.size()) {
            owner = &m;
            ownerKey = mp;
        }
    }
    if (!owner || owner->fsType != "smbfs") return key;
    const std::string first = withoutMountSuffix(ownerKey);
    if (first.empty()) return key;
    const std::string share = smbShareKey(owner->source);
    // A share whose own name ends in "-<digits>" is not a second mount.
    const std::string_view mountName = std::string_view(ownerKey).substr(ownerKey.rfind('/') + 1);
    const std::string_view shareFirst = std::string_view(share).substr(0, share.find('/'));
    const std::string_view shareLast = std::string_view(share).substr(share.rfind('/') + 1);
    if (text::equalsAsciiCase(mountName, shareFirst) || text::equalsAsciiCase(mountName, shareLast)) return key;
    for (const MountEntry &m : mounts) {
        if (!text::equalsAsciiCase(keyOf(m.mountPoint, path::Style::Posix), first)) continue;
        // Mounted: only the same share counts as the first mount.
        if (m.fsType != "smbfs" || share.empty() || smbShareKey(m.source) != share) return key;
        break;
    }
    return first + key.substr(ownerKey.size());
}

// Steps 2 and 3 for a key (step 1 done).
std::string mapKey(const std::string &key, const CliPathMapping &mapping, path::Style style) {
    if (style == path::Style::Windows) return throughLinks(key, mapping.links, style);
    return toFirstMount(throughLinks(key, mapping.links, style), mapping.mounts);
}

} // anonymous namespace

ProcessLimits tagCallLimits(const CliRequest &request, ProcessLimits base) {
    switch (commandClass(request)) {
        case CommandClass::TagWrite:
            base.budgetSeconds = kTagWriteReportSeconds;
            break;
        case CommandClass::ReadOnly:
            if (request.command == CliCommand::Tags || request.command == CliCommand::TagApply) {
                base.budgetSeconds = kTagReadBudgetSeconds;
            }
            break;
        default:
            break;
    }
    return base;
}

double tagReportSeconds(const CliRequest &request, bool idListedByStatus) {
    const bool read = request.command == CliCommand::Tags ||
                      (request.command == CliCommand::TagApply && request.dryRun);
    if (!read || !request.offline || !idListedByStatus) return 0;
    if (request.ids.size() != 1 || !request.releaseDir.empty()) return 0;
    return kTagReportSeconds;
}

std::vector<std::string> incomeGuardFolders(const std::vector<std::string> &folders, const CliPathMapping &mapping,
                                            path::Style style) {
    std::vector<std::string> out;
    auto add = [&out, style](const std::string &key) {
        if (key.empty()) return;
        std::string folder = pathOfKey(key, style);
        if (std::find(out.begin(), out.end(), folder) == out.end()) out.push_back(std::move(folder));
    };
    for (const std::string &folder : folders) {
        const std::string key = keyOf(folder, style);
        if (key.empty()) continue;
        add(key);
        add(mapKey(key, mapping, style));
    }
    return out;
}

ReleaseDirResult releaseDirForCli(std::string_view localDir, const CliPathMapping &mapping,
                                  const std::vector<std::string> &incomeFolders, path::Style style) {
    ReleaseDirResult result;
    std::string buffer;
    std::string_view normalized;
    const PathStatus status = normalizePath(localDir, buffer, normalized, style);
    if (status != PathStatus::Ok) {
        result.why = std::string("not a usable folder path (") + pathStatusName(status) + ")";
        return result;
    }
    const std::string key(normalized);
    const std::string dir = mapKey(key, mapping, style);
    if (dir.empty() || isRootFolder(dir, style)) {
        result.why = "the root folder is not a release";
        return result;
    }
    for (const std::string &income : incomeFolders) {
        if (income.empty()) continue;
        if (pathAtOrUnder(dir, income, style) || pathAtOrUnder(key, income, style)) {
            result.status = ReleaseDirStatus::InIncome;
            result.why = "the folder is in the income folder " + income;
            return result;
        }
    }
    result.status = ReleaseDirStatus::Ok;
    result.dir = pathOfKey(dir, style);
    return result;
}

bool findRecordOffered(std::string_view folder, const std::vector<std::string> &incomeFolders,
                       const MountAliases *aliases, path::Style style) {
    auto matchKey = [aliases, style](std::string_view path) {
        std::string key = keyOf(path, style);
        if (key.empty() || !aliases) return key;
        return aliases->rewritten(key);
    };
    const std::string key = matchKey(folder);
    if (key.empty()) return false;
    for (const std::string &income : incomeFolders) {
        const std::string incomeKey = matchKey(income);
        if (!incomeKey.empty() && pathAtOrUnder(key, incomeKey, style)) return false;
    }
    return true;
}

namespace {

// "CD1", "cd 2", "Disc 1", "DISK02", "disc_3", "CD-4".
bool isDiscFolderName(std::string_view name) {
    size_t prefix = 0;
    for (const char *word : {"disc", "disk", "cd"}) {
        const size_t n = std::char_traits<char>::length(word);
        if (name.size() <= n) continue;
        bool same = true;
        for (size_t i = 0; i < n && same; i++) same = (name[i] | 0x20) == word[i];
        if (same) {
            prefix = n;
            break;
        }
    }
    if (prefix == 0) return false;
    size_t i = prefix;
    if (name[i] == ' ' || name[i] == '_' || name[i] == '-') i++;
    const size_t digits = name.size() - i;
    if (digits == 0 || digits > 2) return false;
    for (; i < name.size(); i++) {
        if (name[i] < '0' || name[i] > '9') return false;
    }
    return true;
}

} // namespace

std::string tagAlbumFolder(const std::vector<std::string> &files, path::Style style) {
    std::string album;
    for (const std::string &file : files) {
        const std::string path = keyOf(file, style);
        if (path.empty()) return std::string();
        std::string folder = path::parent(path, style);
        if (isRootFolder(folder, style)) return std::string();  // a file at the root
        const std::string above = path::parent(folder, style);
        if (!isRootFolder(above, style) && above != folder && isDiscFolderName(path::fileName(folder, style))) {
            folder = above;
        }
        if (album.empty()) {
            album = folder;
        } else if (album != folder) {
            return std::string();
        }
    }
    return album;
}

JL_COMPONENT_END
