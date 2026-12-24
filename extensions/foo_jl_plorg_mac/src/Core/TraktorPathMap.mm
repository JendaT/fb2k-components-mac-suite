//
//  TraktorPathMap.mm
//  foo_plorg_mac
//
//  Traktor locations <-> foobar2000 paths. See TraktorPathMap.h.
//

#include "TraktorPathMap.h"

#include <CoreFoundation/CoreFoundation.h>

#include <algorithm>
#include <utility>

namespace plorg_link {

namespace {

const char kVolumes[] = "Volumes";

bool isASCII(const std::string &s) {
    for (char c : s) {
        if ((unsigned char)c >= 0x80) return false;
    }
    return true;
}

std::string asciiLower(std::string s) {
    for (char &c : s) {
        if (c >= 'A' && c <= 'Z') c = (char)(c + ('a' - 'A'));
    }
    return s;
}

// nullptr when s is not valid UTF-8.
CFMutableStringRef copyMutable(const std::string &s) {
    CFStringRef str = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)s.data(), (CFIndex)s.size(),
                                              kCFStringEncodingUTF8, false);
    if (!str) return nullptr;
    CFMutableStringRef m = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, str);
    CFRelease(str);
    return m;
}

std::string takeUTF8(CFMutableStringRef m) {
    CFRange all = CFRangeMake(0, CFStringGetLength(m));
    CFIndex size = 0;
    CFStringGetBytes(m, all, kCFStringEncodingUTF8, 0, false, nullptr, 0, &size);
    std::string out((size_t)size, '\0');
    if (size > 0) {
        CFStringGetBytes(m, all, kCFStringEncodingUTF8, 0, false, (UInt8 *)&out[0], size, &size);
    }
    CFRelease(m);
    return out;
}

std::string nfc(const std::string &s) {
    if (isASCII(s)) return s;
    CFMutableStringRef m = copyMutable(s);
    if (!m) return s;
    CFStringNormalize(m, kCFStringNormalizationFormC);
    return takeUTF8(m);
}

// The names in a POSIX path. false when it has "." or ".." in it.
bool splitPath(const std::string &path, std::vector<std::string> &out) {
    out.clear();
    size_t i = 0;
    while (i <= path.size()) {
        size_t j = path.find('/', i);
        if (j == std::string::npos) j = path.size();
        if (j > i) {
            std::string name = path.substr(i, j - i);
            if (name == "." || name == "..") return false;
            out.push_back(std::move(name));
        }
        i = j + 1;
    }
    return true;
}

std::string joinPath(const std::vector<std::string> &names) {
    std::string out;
    for (const std::string &n : names) {
        if (!out.empty()) out += '/';
        out += n;
    }
    return out;
}

// Traktor writes "/:" between names and "//" for a "/" in a name as the Finder
// shows it, which POSIX spells ":".
bool decodeName(const std::string &s, size_t from, size_t to, std::string &out) {
    out.clear();
    for (size_t i = from; i < to; i++) {
        if (s[i] == '/') {
            if (i + 1 >= to || s[i + 1] != '/') return false;
            out += ':';
            i++;
        } else if (s[i] == ':' || s[i] == '\0') {
            return false;
        } else {
            out += s[i];
        }
    }
    return !out.empty() && out != "." && out != "..";
}

std::string encodeName(const std::string &name) {
    std::string out;
    for (char c : name) {
        if (c == ':') out += "//";
        else out += c;
    }
    return out;
}

// "/:a/:b/:" -> a, b
bool splitTraktorDir(const std::string &dir, std::vector<std::string> &out) {
    out.clear();
    if (dir.size() < 2 || dir.compare(0, 2, "/:") != 0) return false;
    size_t start = 2, i = 2;
    std::string name;
    while (i < dir.size()) {
        if (dir[i] != '/') {
            i++;
            continue;
        }
        if (i + 1 >= dir.size()) return false;
        if (dir[i + 1] == ':') {
            if (!decodeName(dir, start, i, name)) return false;
            out.push_back(name);
            start = i + 2;
        }
        i += 2;
    }
    return start == dir.size();  // ends with a separator
}

std::vector<std::string> folded(const std::vector<std::string> &names) {
    std::vector<std::string> out;
    for (const std::string &n : names) out.push_back(foldPath(n));
    return out;
}

bool startsWith(const std::vector<std::string> &names, const std::vector<std::string> &start) {
    return start.size() <= names.size() && std::equal(start.begin(), start.end(), names.begin());
}

std::string withoutTrailingSlash(std::string path) {
    while (path.size() > 1 && path.back() == '/') path.pop_back();
    return path;
}

} // namespace

std::string foldPath(const std::string &posix) {
    if (isASCII(posix)) return asciiLower(posix);
    CFMutableStringRef m = copyMutable(posix);
    if (!m) return asciiLower(posix);  // not UTF-8: raw bytes
    // Decompose, fold case, compose: NFD and NFC input meet in one form.
    CFStringNormalize(m, kCFStringNormalizationFormD);
    CFStringFold(m, kCFCompareCaseInsensitive, nullptr);
    CFStringNormalize(m, kCFStringNormalizationFormC);
    return takeUTF8(m);
}

TraktorPathMap::TraktorPathMap(std::vector<FolderRule> rules, std::vector<FolderAlias> aliases) {
    for (FolderRule &r : rules) {
        Rule rule;
        std::vector<std::string> folder;
        if (r.folder.empty() || r.folder[0] != '/') continue;
        if (!splitPath(r.folder, folder) || !splitPath(nfc(r.prefix), rule.prefix)) continue;
        r.folder = withoutTrailingSlash(r.folder);
        rule.volume = nfc(r.volume);
        rule.prefixFolded = folded(rule.prefix);
        rule.folderFolded = folded(folder);
        rule.rule = std::move(r);
        _rules.push_back(std::move(rule));
    }
    for (FolderAlias &a : aliases) {
        a.from = withoutTrailingSlash(a.from);
        a.to = withoutTrailingSlash(a.to);
        if (a.from.size() < 2 || a.from[0] != '/' || a.to.size() < 2 || a.to[0] != '/') continue;
        _aliases.push_back(std::move(a));
    }
    // The longest first, so that a folder inside another one wins.
    std::stable_sort(_aliases.begin(), _aliases.end(),
                     [](const FolderAlias &a, const FolderAlias &b) { return a.from.size() > b.from.size(); });
}

bool TraktorPathMap::toHub(const NmlLocation &loc, std::string &posix) const {
    const std::string volume = nfc(loc.volume);
    std::vector<std::string> names, foldedNames;
    const Rule *best = nullptr;
    for (const Rule &r : _rules) {
        if (r.volume.empty() || r.volume != volume) continue;
        if (best && best->prefix.size() >= r.prefix.size()) continue;
        if (names.empty()) {
            std::string file;
            if (!splitTraktorDir(loc.dir, names) || !decodeName(loc.file, 0, loc.file.size(), file)) return false;
            foldedNames = folded(names);  // folders only: a rule's prefix is a folder
            names.push_back(file);
        }
        if (startsWith(foldedNames, r.prefixFolded)) best = &r;
    }
    if (!best) return false;
    std::vector<std::string> rest(names.begin() + (std::ptrdiff_t)best->prefix.size(), names.end());
    const std::string &folder = best->rule.folder;
    posix = hubPath((folder == "/" ? "" : folder) + "/" + joinPath(rest));
    return true;
}

std::string TraktorPathMap::hubPath(const std::string &posix) const {
    for (const FolderAlias &a : _aliases) {
        // Byte for byte: "/Volumes/Disk" and "/Volumes/disk" can be two volumes.
        if (posix.compare(0, a.from.size(), a.from) != 0) continue;
        if (posix.size() == a.from.size()) return a.to;
        if (posix[a.from.size()] == '/') return a.to + posix.substr(a.from.size());
    }
    return posix;
}

bool TraktorPathMap::toTraktor(const std::string &posix,
                               const std::map<std::string, std::string> &volumeNameByUUID, Target &out) const {
    if (posix.empty() || posix[0] != '/' || posix.back() == '/') return false;
    std::vector<std::string> names;
    if (!splitPath(nfc(hubPath(posix)), names) || names.empty()) return false;
    const std::vector<std::string> foldedNames = folded(names);

    // The rules with the longest folder decide, whether they take new tracks
    // or not: a track from the share must not fall through to the boot volume.
    size_t longest = 0;
    bool any = false;
    for (const Rule &r : _rules) {
        if (r.folderFolded.size() >= foldedNames.size() || !startsWith(foldedNames, r.folderFolded)) continue;
        longest = any ? std::max(longest, r.folderFolded.size()) : r.folderFolded.size();
        any = true;
    }
    if (!any) return false;
    // Other volumes are not the boot volume's folders.
    if (longest == 0 && foldedNames[0] == foldPath(kVolumes)) return false;

    const Rule *best = nullptr;
    std::string bestVolume;
    bool bestConnected = false;
    for (const Rule &r : _rules) {
        if (!r.rule.newTracks || r.folderFolded.size() != longest || !startsWith(foldedNames, r.folderFolded)) continue;
        auto named = r.rule.volumeUUID.empty() ? volumeNameByUUID.end() : volumeNameByUUID.find(r.rule.volumeUUID);
        bool connected = r.rule.volumeUUID.empty() || named != volumeNameByUUID.end();
        const std::string volume = named != volumeNameByUUID.end() ? nfc(named->second) : r.volume;
        if (volume.empty() || (best && (bestConnected || !connected))) continue;
        best = &r;
        bestVolume = volume;
        bestConnected = connected;
    }
    if (!best) return false;

    std::vector<std::string> path = best->prefix;
    path.insert(path.end(), names.begin() + (std::ptrdiff_t)longest, names.end());
    Target t;
    t.loc.volume = t.loc.volumeId = bestVolume;
    t.loc.dir = "/:";
    for (size_t i = 0; i + 1 < path.size(); i++) t.loc.dir += encodeName(path[i]) + "/:";
    t.loc.file = encodeName(path.back());
    t.volumeUUID = best->rule.volumeUUID;
    t.relPath = joinPath(path);
    out = std::move(t);
    return true;
}

std::vector<FolderStat> folderStats(const NmlDocument &doc) {
    std::map<std::pair<std::string, std::pair<std::string, std::string>>, size_t> counts;
    std::vector<std::string> names;
    for (size_t i = 0; i < doc.entryCount(); i++) {
        NmlLocation loc = doc.entryLocation(i);
        if (!splitTraktorDir(loc.dir, names)) continue;
        std::string prefix;
        size_t top = 0;
        if (names.size() >= 2 && names[0] == kVolumes) {
            prefix = "/" + names[0] + "/" + names[1];
            top = 2;
        }
        counts[{loc.volume, {prefix, top < names.size() ? names[top] : std::string()}}]++;
    }
    std::vector<FolderStat> out;
    for (const auto &c : counts) {
        FolderStat s;
        s.volume = c.first.first;
        s.prefix = c.first.second.first;
        s.topFolder = c.first.second.second;
        s.entries = c.second;
        out.push_back(std::move(s));
    }
    std::stable_sort(out.begin(), out.end(),
                     [](const FolderStat &a, const FolderStat &b) { return a.entries > b.entries; });
    return out;
}

std::vector<FolderRule> suggestRules(const std::vector<FolderStat> &stats, const std::string &shareFolder,
                                     const std::set<std::string> &shareTopFolders, size_t minEntries) {
    std::set<std::string> top;
    for (const std::string &f : shareTopFolders) top.insert(foldPath(f));
    std::map<std::pair<std::string, std::string>, size_t> shared;  // volume + prefix -> tracks in the share's folders
    for (const FolderStat &s : stats) {
        if (s.volume.empty() || s.topFolder.empty() || !top.count(foldPath(s.topFolder))) continue;
        shared[{s.volume, s.prefix}] += s.entries;
    }
    std::vector<std::pair<size_t, FolderRule>> found;
    for (const auto &s : shared) {
        if (s.second < minEntries) continue;
        FolderRule r;
        r.volume = s.first.first;
        r.prefix = s.first.second;
        r.folder = shareFolder;
        found.emplace_back(s.second, std::move(r));
    }
    std::stable_sort(found.begin(), found.end(), [](const std::pair<size_t, FolderRule> &a,
                                                    const std::pair<size_t, FolderRule> &b) { return a.first > b.first; });
    std::vector<FolderRule> out;
    for (auto &f : found) out.push_back(std::move(f.second));
    return out;
}

} // namespace plorg_link
