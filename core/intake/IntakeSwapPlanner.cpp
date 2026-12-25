//
//  IntakeSwapPlanner.cpp
//  foo_jl_intake
//

#include "intake/IntakeSwapPlanner.h"

#include "common/Text.h"
#include "intake/IntakeJson.h"
#include "intake/IntakePath.h"
#include "intake/IntakeSettingsParse.h"  // lexicalAbsolutePath
#include "intake/IntakeSidecarMembers.h"
#include "intake/IntakeStatusModel.h"
#include "intake/IntakeTargetPath.h"  // nfcText

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

namespace {

std::string_view trimmedJson(std::string_view s) {
    auto space = [](char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; };
    size_t begin = 0, end = s.size();
    while (begin < end && space(s[begin])) begin++;
    while (end > begin && space(s[end - 1])) end--;
    return s.substr(begin, end - begin);
}

char asciiLower(char c) {
    return c >= 'A' && c <= 'Z' ? static_cast<char>(c - 'A' + 'a') : c;
}

bool equalsIgnoringAsciiCase(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (asciiLower(a[i]) != asciiLower(b[i])) return false;
    }
    return true;
}

// `path` is `mount` or lies under it, the mount point compared ignoring
// ASCII case (IntakeMountAliases' rule). Both lexically clean, so only a
// root ("/", "Z:\\") ends in a separator.
bool underMount(std::string_view path, std::string_view mount, char separator) {
    if (mount.empty() || path.size() < mount.size()) return false;
    if (path.size() > mount.size() && mount.back() != separator && path[mount.size()] != separator) return false;
    return equalsIgnoringAsciiCase(path.substr(0, mount.size()), mount);
}

char separatorOf(path::Style style) {
    return style == path::Style::Windows ? '\\' : '/';
}

// `mount` without the separator a root ends in, so that what follows it in a
// path under it starts with one.
std::string_view withoutEnd(std::string_view mount, char separator) {
    if (!mount.empty() && mount.back() == separator) mount.remove_suffix(1);
    return mount;
}

// A whole disk or share: "/", "Z:\\", "\\\\nas\\music".
bool isWholeVolume(const std::string &clean, path::Style style) {
    if (style == path::Style::Posix) return clean == "/";
    return withoutEnd(path::root(clean, style), '\\') == withoutEnd(clean, '\\');
}

bool startsWithFileScheme(std::string_view path) {
    static constexpr std::string_view kFile = "file://";
    return path.size() >= kFile.size() && equalsIgnoringAsciiCase(path.substr(0, kFile.size()), kFile);
}

// `key` is `share` or lies under it: the share name (up to the first '/')
// ignoring ASCII case (smbShareKey lowercases it), the rest byte for byte.
bool underShare(std::string_view key, std::string_view share) {
    if (key.size() < share.size()) return false;
    if (key.size() > share.size() && key[share.size()] != '/') return false;
    const size_t nameEnd = std::min(share.find('/'), share.size());
    if (!equalsIgnoringAsciiCase(key.substr(0, nameEnd), share.substr(0, nameEnd))) return false;
    return key.substr(nameEnd, share.size() - nameEnd) == share.substr(nameEnd);
}

bool readAndParse(SidecarFileAccess &fs, const std::string &path, std::vector<SidecarFile> &files, std::string &docId,
                  bool &isVirtual, jl::Error &error, bool &missing, path::Style style) {
    missing = false;
    for (int attempt = 0; attempt < 2; attempt++) {
        std::string contents;
        error = {};
        if (!fs.readFile(path, contents, error)) {
            if (error.kind == jl::ErrorKind::NotFound) {
                missing = true;
                return false;
            }
            if (error.kind == jl::ErrorKind::Unreachable) return false;  // no retry on a share that is gone
            continue;
        }
        if (parseSidecarFiles(contents, files, &docId, &isVirtual, style)) return true;
        error = {};
    }
    return false;
}

} // anonymous namespace

bool parseSidecarFiles(std::string_view json, std::vector<SidecarFile> &files, std::string *docId, bool *isVirtual,
                       path::Style style) {
    files.clear();
    if (docId) docId->clear();
    if (isVirtual) *isVirtual = false;
    const std::string_view text = trimmedJson(json);
    if (text.empty()) return false;
    const Json doc = parseJsonValue(text);
    const Json *list = doc.find("files");
    if (!list || !list->asArray()) return false;
    files.reserve(list->asArray()->size());
    for (const Json &entry : *list->asArray()) {
        const std::string *path = stringOf(entry.find("path"));
        if (!path || !isSafeRelativePath(*path, style)) {
            files.clear();
            return false;
        }
        SidecarFile f;
        f.path = *path;
        f.shadow = isTrue(entry.find("quality_shadow"));
        files.push_back(std::move(f));
    }
    if (docId) *docId = doc.stringOr("id");
    if (isVirtual) *isVirtual = isTrue(doc.find("virtual"));
    return true;
}

bool readPlacedRootFiles(const IntakeRecord &record, SidecarFileAccess &fs, PlacedRootFiles &out, std::string &error,
                         jl::Error *readError, path::Style style) {
    if (readError) *readError = {};
    error.clear();
    if (record.rootPath.empty()) {
        error = "no root path";
        return false;
    }
    std::vector<SidecarFile> files;
    std::string docId;
    bool isVirtual = false;
    jl::Error err;
    bool missing = false;
    std::string path = pathInFolder(record.rootPath, namedSidecarName(record.id), style);
    bool read = readAndParse(fs, path, files, docId, isVirtual, err, missing, style);
    if (!read && missing) {
        path = pathInFolder(record.rootPath, ".intake.json", style);
        read = readAndParse(fs, path, files, docId, isVirtual, err, missing, style);
    }
    if (readError) *readError = err;
    if (!read) {
        if (missing) {
            error = "no sidecar for " + record.id + " in " + record.rootPath;
        } else if (err.kind != jl::ErrorKind::None) {
            error = "cannot read " + path + " (" + err.message + ")";
        } else {
            error = "unusable sidecar " + path;
        }
        return false;
    }
    if (docId != record.id) {
        error = path + " belongs to " + (docId.empty() ? std::string("no id") : docId) + ", not " + record.id;
        return false;
    }
    out.id = record.id;
    out.rootPath = record.rootPath;
    out.rootKey = record.rootKey;
    out.targetPath = record.placedTargetPath;
    out.wholeFolder = !isVirtual;
    out.files = std::move(files);
    return true;
}

const char *swapSkipText(SwapSkip skip) {
    switch (skip) {
        case SwapSkip::None: return "swapped";
        case SwapSkip::NotPlaced: return "root no longer placed and verified";
        case SwapSkip::NoTarget: return "no placed target path";
        case SwapSkip::SidecarUnreadable: return "sidecar unreadable";
        case SwapSkip::NotInSidecar: return "not in the sidecar";
        case SwapSkip::Shadow: return "shadow";
        case SwapSkip::LibraryMissing: return "library file missing";
        case SwapSkip::ShareUnreachable: return "library share unreachable";
        case SwapSkip::NoMatchingMount: return "no matching mount";
        case SwapSkip::LinkOffShare: return "the share link does not lead to the library copy";
        case SwapSkip::SlowConversion: return "path conversion too slow";
        case SwapSkip::PlaylistGone: return "playlist gone";
        case SwapSkip::PlaylistLocked: return "playlist locked";
        case SwapSkip::RowGone: return "row no longer in the playlist";
        case SwapSkip::ReplaceRefused: return "replace refused";
        case SwapSkip::Count: break;
    }
    return "unknown";
}

std::int64_t matchSidecarFile(const PlacedRootFiles &root, std::string_view itemKey, path::Style style) {
    if (root.rootKey.empty() || itemKey.empty()) return -1;
    std::string normalizedItem;
    if (normalizePath(itemKey, normalizedItem, style) != PathStatus::Ok) return -1;
    std::string joined;
    std::string normalized;
    for (size_t i = 0; i < root.files.size(); i++) {
        joined = pathInFolder(root.rootKey, root.files[i].path, path::Style::Posix);  // a key: with '/' in either style
        if (normalizePath(joined, normalized, style) != PathStatus::Ok) continue;
        if (normalized == normalizedItem) return static_cast<std::int64_t>(i);
    }
    return -1;
}

SwapPlan planSwap(const PlacedRootFiles &root, std::string_view itemKey, path::Style style) {
    SwapPlan plan;
    if (lexicalAbsolutePath(root.targetPath, style).empty()) {
        plan.skip = SwapSkip::NoTarget;
        return plan;
    }
    const std::int64_t index = matchSidecarFile(root, itemKey, style);
    if (index < 0) {
        plan.skip = SwapSkip::NotInSidecar;
        return plan;
    }
    const SidecarFile &f = root.files[static_cast<size_t>(index)];
    plan.relativePath = f.path;
    if (f.shadow) {
        plan.skip = SwapSkip::Shadow;
        return plan;
    }
    if (!libraryPathFor(root, static_cast<size_t>(index), plan.libraryPath, style)) plan.skip = SwapSkip::NoTarget;
    return plan;
}

std::vector<std::string> aliasMountPaths(const std::vector<MountEntry> &mounts, std::string_view path,
                                         path::Style style) {
    const char separator = separatorOf(style);
    std::vector<std::string> out;
    out.emplace_back(path);
    const std::string clean = lexicalAbsolutePath(path, style);
    if (clean.empty()) return out;

    // The mount that owns `path`: the longest mount point containing it
    // (a later row for the same mount point is stacked on top and wins).
    const MountEntry *owner = nullptr;
    std::string ownerPoint;
    for (const MountEntry &m : mounts) {
        const std::string point = lexicalAbsolutePath(m.mountPoint, style);
        if (point.empty() || !underMount(clean, point, separator)) continue;
        if (owner == nullptr || point.size() >= ownerPoint.size()) {
            owner = &m;
            ownerPoint = point;
        }
    }
    if (owner == nullptr || owner->fsType != "smbfs") return out;
    const std::string share = smbShareKey(owner->source);
    if (share.empty()) return out;
    std::string rest = clean.substr(withoutEnd(ownerPoint, separator).size());
    if (style == path::Style::Windows && rest.size() == 1) rest.clear();  // a drive's root
    std::replace(rest.begin(), rest.end(), separator, '/');
    const std::string key = share + rest;  // "<share>[/sub]/<rest>"

    for (const MountEntry &m : mounts) {
        if (&m == owner || m.fsType != "smbfs") continue;
        const std::string otherShare = smbShareKey(m.source);
        if (otherShare.empty() || !underShare(key, otherShare)) continue;
        const std::string point = lexicalAbsolutePath(m.mountPoint, style);
        if (point.empty()) continue;
        std::string below = key.substr(otherShare.size());
        std::replace(below.begin(), below.end(), '/', separator);
        std::string candidate = below.empty() ? point : std::string(withoutEnd(point, separator)) + below;
        bool seen = false;
        for (const std::string &have : out) seen = seen || have == candidate;
        if (!seen) out.push_back(std::move(candidate));
    }
    return out;
}

std::string otherNormalizationForm(std::string_view path) {
    if (std::all_of(path.begin(), path.end(), [](char c) { return static_cast<unsigned char>(c) < 0x80; })) {
        return std::string();
    }
    if (!composed(path)) return std::string();
    std::string nfc = nfcText(path);
    if (nfc != path) return nfc;
    std::string nfd = jl::text::normalize(path, jl::text::Form::Decomposed);
    return nfd == path ? std::string() : nfd;
}

std::string canonicalVolumePrefix(std::string_view path, path::Style style) {
    static constexpr std::string_view kFile = "file://";
    if (style == path::Style::Windows) {
        if (!startsWithFileScheme(path)) return std::string();
        const std::string root = path::root(path.substr(kFile.size()), style);
        return root.empty() ? std::string() : std::string(kFile) + root;
    }
    static constexpr std::string_view kMacVolume = "mac-volume://";
    if (path.size() >= kMacVolume.size() && equalsIgnoringAsciiCase(path.substr(0, kMacVolume.size()), kMacVolume)) {
        const size_t slash = path.find('/', kMacVolume.size());
        if (slash == std::string_view::npos || slash == kMacVolume.size()) return std::string();
        return std::string(path.substr(0, slash + 1));
    }
    if (startsWithFileScheme(path)) return std::string(kFile);
    return std::string();
}

bool sameVolumePrefix(std::string_view a, std::string_view b) {
    return !a.empty() && equalsIgnoringAsciiCase(a, b);
}

std::string owningMountPoint(const std::vector<MountEntry> &mounts, std::string_view path, path::Style style) {
    const std::string clean = lexicalAbsolutePath(path, style);
    if (clean.empty()) return std::string();
    std::string owner;
    bool found = false;
    for (const MountEntry &m : mounts) {
        const std::string point = lexicalAbsolutePath(m.mountPoint, style);
        if (point.empty() || !underMount(clean, point, separatorOf(style))) continue;
        if (!found || point.size() >= owner.size()) {
            owner = point;
            found = true;
        }
    }
    return owner;
}

bool pathUnderMountPoint(std::string_view path, std::string_view mountPoint, path::Style style) {
    if (startsWithFileScheme(path)) path.remove_prefix(std::string_view("file://").size());
    const std::string clean = lexicalAbsolutePath(path, style);
    const std::string point = lexicalAbsolutePath(mountPoint, style);
    return !clean.empty() && !point.empty() && underMount(clean, point, separatorOf(style));
}

void noteVolumeForm(std::vector<std::string> &forms, std::string_view path, path::Style style) {
    std::string form = canonicalVolumePrefix(path, style);
    if (form.empty()) return;
    for (const std::string &have : forms) {
        if (sameVolumePrefix(have, form)) return;
    }
    forms.push_back(std::move(form));
}

bool hasVolumeForm(const std::vector<std::string> &forms, std::string_view path, path::Style style) {
    const std::string form = canonicalVolumePrefix(path, style);
    if (form.empty()) return false;
    for (const std::string &have : forms) {
        if (sameVolumePrefix(have, form)) return true;
    }
    return false;
}

std::int64_t chooseCanonicalCandidate(const std::vector<CanonicalCandidate> &candidates,
                                      const std::vector<std::string> &playlistForms, path::Style style) {
    for (size_t i = 0; i < candidates.size(); i++) {
        if (hasVolumeForm(playlistForms, candidates[i].form, style)) return static_cast<std::int64_t>(i);
    }
    for (size_t i = 0; i < candidates.size(); i++) {
        if (candidates[i].roundTrips && !canonicalVolumePrefix(candidates[i].form, style).empty()) {
            return static_cast<std::int64_t>(i);
        }
    }
    return -1;
}

void noteLinkForm(PlaylistLinkForms &forms, const std::vector<MountAliases::LinkEntry> &links,
                  std::string_view path, std::string &buffer, path::Style style) {
    if (links.empty() || !startsWithFileScheme(path)) return;
    std::string_view key;
    if (normalizePath(path, buffer, key, style) != PathStatus::Ok) return;
    const MountAliases::LinkEntry *holder = nullptr;     // byte-exact, as rewrite() matches
    const MountAliases::LinkEntry *caseHolder = nullptr; // only ignoring ASCII case
    for (const MountAliases::LinkEntry &link : links) {
        const std::string &l = link.linkKey;
        if (parentKey(l).empty() || !isKeyUnder(key, l, true)) continue;  // a root is never a link
        const MountAliases::LinkEntry *&slot = key.compare(0, l.size(), l) == 0 ? holder : caseHolder;
        if (slot == nullptr || l.size() > slot->linkKey.size()) slot = &link;
    }
    if (holder == nullptr) {
        if (caseHolder != nullptr &&
            std::find(forms.otherCase.begin(), forms.otherCase.end(), caseHolder->linkKey) == forms.otherCase.end()) {
            forms.otherCase.push_back(caseHolder->linkKey);
        }
        return;
    }
    if (std::find(forms.links.begin(), forms.links.end(), holder->linkKey) == forms.links.end()) {
        forms.links.push_back(holder->linkKey);
    }
    forms.items.emplace(std::string(key), std::string(path));
}

LinkForm linkFormFor(const std::vector<std::string> &candidates, const std::vector<MountAliases::LinkEntry> &links,
                     const std::vector<std::string> &linkForms, path::Style style) {
    const char separator = separatorOf(style);
    LinkForm out;
    std::vector<const MountAliases::LinkEntry *> noted;
    for (const std::string &linkKey : linkForms) {
        for (const MountAliases::LinkEntry &link : links) {
            if (link.linkKey == linkKey) {
                noted.push_back(&link);
                break;
            }
        }
    }
    if (noted.empty()) return out;
    for (size_t i = 0; i < candidates.size(); i++) {
        const std::string &candidate = candidates[i];
        if (!path::isAbsolute(candidate, style)) continue;
        for (const MountAliases::LinkEntry *link : noted) {
            const std::string rawLink = lexicalAbsolutePath(link->rawLink, style);
            const std::string target = lexicalAbsolutePath(link->rawTarget, style);
            if (rawLink.empty() || isWholeVolume(rawLink, style)) continue;  // MountAliases never maps one
            // The bytes past the target (a root holds the whole path), or past
            // the link when the candidate is already spelled through it.
            std::string_view rest;
            if (underMount(candidate, target, separator)) {
                rest = std::string_view(candidate).substr(withoutEnd(target, separator).size());
            } else if (candidate.size() >= rawLink.size() && candidate.compare(0, rawLink.size(), rawLink) == 0 &&
                       (candidate.size() == rawLink.size() || candidate[rawLink.size()] == separator)) {
                rest = std::string_view(candidate).substr(rawLink.size());
            } else {
                continue;
            }
            out.path = "file://" + rawLink;
            out.path.append(rest.data(), rest.size());
            out.candidateIndex = static_cast<std::int64_t>(i);
            return out;
        }
    }
    return out;
}

std::string linkSpellingFor(const PlaylistLinkForms &forms, const std::string &path, path::Style style) {
    if (forms.items.empty()) return path;
    std::string key;
    if (normalizePath(path, key, style) != PathStatus::Ok) return path;
    auto found = forms.items.find(key);
    return found == forms.items.end() ? path : found->second;
}

LinkDecision decideLinkForm(const std::vector<std::string> &candidates,
                            const std::vector<MountAliases::LinkEntry> &links, const PlaylistLinkForms &forms,
                            path::Style style) {
    LinkDecision out;
    if (forms.empty()) return out;  // rule 3: the volume-form rule
    const LinkForm form = linkFormFor(candidates, links, forms.links, style);
    if (form.candidateIndex < 0) {
        out.skip = SwapSkip::LinkOffShare;  // rule 2: the volume form would be a second spelling
        return out;
    }
    out.path = linkSpellingFor(forms, form.path, style);  // rules 1 and 4
    return out;
}

CensusEntry censusEntry(bool refused, bool offShareLink, bool income) {
    if (refused || offShareLink) return CensusEntry::Unchecked;
    return income ? CensusEntry::Income : CensusEntry::Clear;
}

size_t SwapTally::skippedTotal() const {
    size_t n = 0;
    for (size_t count : skipped) n += count;
    return n;
}

std::string swapResultLine(const SwapTally &tally) {
    std::string line = "swap: " + std::to_string(tally.swapped) + " row(s) swapped to library paths, " +
                       std::to_string(tally.skippedTotal()) + " skipped";
    std::string reasons;
    for (size_t i = 1; i < tally.skipped.size(); i++) {
        if (tally.skipped[i] == 0) continue;
        if (!reasons.empty()) reasons += ", ";
        reasons += std::to_string(tally.skipped[i]) + " " + swapSkipText(static_cast<SwapSkip>(i));
    }
    if (!reasons.empty()) line += " (" + reasons + ")";
    return line;
}

JL_COMPONENT_END
