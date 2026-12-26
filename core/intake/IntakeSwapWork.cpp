//
//  IntakeSwapWork.cpp
//  foo_jl_intake
//
//  See IntakeSwapWork.h.
//

#include "intake/IntakeSwapWork.h"

#include <unordered_set>
#include <utility>

#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

namespace {

// The planned spelling, then the other Unicode form, under each mount of the
// share: the first plain file.
std::string findLibraryFile(const std::vector<MountEntry> &mounts, const std::string &planned, const SwapDisk &disk,
                            path::Style style, bool &shareGone) {
    for (const std::string &candidate : aliasMountPaths(mounts, planned, style)) {
        for (const std::string &path : {candidate, otherNormalizationForm(candidate)}) {
            if (path.empty()) continue;
            const FileProbe there = disk.probe(path);
            if (there == FileProbe::Regular) return path;
            if (there == FileProbe::Unreachable) {
                shareGone = true;
                return std::string();
            }
        }
    }
    return std::string();
}

std::string linksUsed(const SwapWork &work) {
    std::string out;
    for (const MountAliases::LinkEntry &link : work.view->aliases().links()) {
        for (const std::string &noted : work.linkForms.links) {
            if (noted == link.linkKey) out += (out.empty() ? "" : ", ") + link.rawLink + " -> " + link.rawTarget;
        }
    }
    for (const std::string &other : work.linkForms.otherCase) {
        out += (out.empty() ? "" : ", ") + other + " in another letter case";
    }
    return out;
}

} // namespace

bool swapQualifies(const IntakeRecord &record) {
    return record.status == IntakeStatus::Placed && record.hasPlaced && record.placedVerified;
}

void planSwapWork(SwapWork &work, const std::vector<MountEntry> &mounts, const SwapDisk &disk, path::Style style) {
    std::unordered_map<std::string, PlacedRootFiles> files;
    for (const auto &[id, record] : work.records) {
        PlacedRootFiles placed;
        std::string error;
        jl::Error read;
        if (readPlacedRootFiles(record, disk.sidecars, placed, error, &read, style)) {
            files.emplace(id, std::move(placed));
            continue;
        }
        logInfo("swap: " + id + ": " + error);
        if (read.kind == jl::ErrorKind::Unreachable) break;  // the share stopped answering: no other read
    }

    ViewScratch scratch;
    std::string key;
    bool libraryGone = false;
    std::unordered_set<std::string> deadMounts;  // whose probe said the share is gone
    for (SwapWorkRow &row : work.rows) {
        if (!work.records.contains(row.rootId)) {
            row.skip = SwapSkip::NotPlaced;
            continue;
        }
        const auto f = files.find(row.rootId);
        if (f == files.end()) {
            row.skip = SwapSkip::SidecarUnreadable;
            continue;
        }
        if (!work.view->matchKey(row.native, scratch, key)) {
            row.skip = SwapSkip::NotInSidecar;
            continue;
        }
        const SwapPlan plan = planSwap(f->second, key, style);
        if (plan.skip != SwapSkip::None) {
            row.skip = plan.skip;
            continue;
        }
        if (libraryGone) {
            row.skip = SwapSkip::ShareUnreachable;
            continue;
        }
        const std::string found = findLibraryFile(mounts, plan.libraryPath, disk, style, libraryGone);
        if (found.empty()) {
            row.skip = libraryGone ? SwapSkip::ShareUnreachable : SwapSkip::LibraryMissing;
            if (!libraryGone) logDebug("swap: no library file at " + plan.libraryPath);
            continue;
        }
        row.libraryPath = found;
        // That spelling under every other mount of the share: only the
        // mounts where it exists stay candidates.
        for (const std::string &path : aliasMountPaths(mounts, found, style)) {
            const std::string mount = owningMountPoint(mounts, path, style);
            if (path != found) {
                if (deadMounts.contains(mount)) continue;
                const FileProbe there = disk.probe(path);
                if (there == FileProbe::Unreachable) deadMounts.insert(mount);
                if (there != FileProbe::Regular) continue;
            }
            row.candidates.push_back({path, mount});
        }
        // B11: a playlist that uses a share link gets the link form, from
        // the links of the table the menu matched with (no re-read here),
        // or nothing: the volume form would be a second spelling of the
        // file.
        if (work.linkForms.empty()) continue;
        std::vector<std::string> paths;
        paths.reserve(row.candidates.size());
        for (const MountedPath &m : row.candidates) paths.push_back(m.path);
        const LinkDecision decision = decideLinkForm(paths, work.view->aliases().links(), work.linkForms, style);
        if (decision.skip != SwapSkip::None) {
            row.skip = decision.skip;
            logDebug("swap: " + found + " lies under no target of the share links the playlist uses (" + linksUsed(work) +
                     ")");
            continue;
        }
        row.linkPath = decision.path;
    }
}

std::vector<PlacedFilesReply> readPlacedFiles(const std::vector<IntakeRecord> &records, SidecarFileAccess &sidecars,
                                              path::Style style) {
    std::vector<PlacedFilesReply> replies;
    bool shareGone = false;
    for (const IntakeRecord &record : records) {
        PlacedFilesReply reply;
        reply.id = record.id;
        if (shareGone) {
            reply.error = "the share stopped answering";
        } else {
            jl::Error read;
            reply.ok = readPlacedRootFiles(record, sidecars, reply.files, reply.error, &read, style);
            shareGone = !reply.ok && read.kind == jl::ErrorKind::Unreachable;
        }
        replies.push_back(std::move(reply));
    }
    return replies;
}

std::string SwapConverter::canonicalFor(const SwapWorkRow &row, SwapSkip &skip) {
    if (spent()) {
        skip = SwapSkip::SlowConversion;
        return std::string();
    }
    std::vector<CanonicalCandidate> candidates;
    for (const MountedPath &m : row.candidates) {
        const Form &f = formOf(m);
        candidates.push_back({m.path, f.form, f.roundTrips});
    }
    const std::int64_t pick = chooseCanonicalCandidate(candidates, playlistForms_, style_);
    if (pick < 0) {
        skip = spent() ? SwapSkip::SlowConversion : SwapSkip::NoMatchingMount;
        if (skip == SwapSkip::NoMatchingMount) {
            std::string seen;
            for (const CanonicalCandidate &c : candidates) {
                seen += (seen.empty() ? "" : ", ") + c.path + " is " +
                        (c.form.empty() ? std::string("not converted") : c.form) +
                        (c.roundTrips ? "" : " (resolved to another mount)");
            }
            logDebug("swap: no playlist item uses a volume form of " + row.libraryPath +
                     " and none maps back to its mount: " + seen);
        }
        return std::string();
    }
    const CanonicalCandidate &chosen = candidates[static_cast<size_t>(pick)];
    std::string out;
    if (const auto known = canonical_.find(chosen.path); known != canonical_.end()) {
        out = known->second;
    } else if (spent()) {
        skip = SwapSkip::SlowConversion;
        return std::string();
    } else {
        out = timed(conversions_.canonical, chosen.path);
    }
    if (!sameVolumePrefix(canonicalVolumePrefix(out, style_), chosen.form)) {
        skip = spent() ? SwapSkip::SlowConversion : SwapSkip::NoMatchingMount;
        logDebug("swap: " + chosen.path + " converted to \"" + out + "\", not on " + chosen.form);
        return std::string();
    }
    if (!hasVolumeForm(playlistForms_, chosen.form, style_)) {
        logDebug("swap: no playlist item is on " + chosen.form + "; " + chosen.path +
                 " uses it, the form foobar2000 resolves to its mount");
    }
    return out;
}

std::string SwapConverter::timed(const std::function<std::string(const std::string &)> &convert, const std::string &path) {
    const auto start = conversions_.now();
    std::string out = convert(path);
    used_ += std::chrono::duration_cast<std::chrono::microseconds>(conversions_.now() - start);
    return out;
}

// The volume form of `m`'s mount, worked out from `m.path` the first time (no
// form once the budget is spent).
const SwapConverter::Form &SwapConverter::formOf(const MountedPath &m) {
    if (const auto known = forms_.find(m.mount); known != forms_.end()) return known->second;
    Form f;
    if (!spent()) {
        const std::string canonical = timed(conversions_.canonical, m.path);
        canonical_[m.path] = canonical;
        f.form = canonicalVolumePrefix(canonical, style_);
        if (!f.form.empty() && !spent()) {
            const std::string native = timed(conversions_.native, canonical);
            f.roundTrips = !native.empty() && pathUnderMountPoint(native, m.mount, style_);
        }
    }
    return forms_.emplace(m.mount, std::move(f)).first->second;
}

JL_COMPONENT_END
