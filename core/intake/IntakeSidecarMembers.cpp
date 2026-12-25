//
//  IntakeSidecarMembers.cpp
//  foo_jl_intake
//

#include "intake/IntakeSidecarMembers.h"

#include "intake/IntakeJson.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeStatusModel.h"

#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

namespace {

std::string_view trimmedJson(std::string_view s) {
    auto space = [](char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; };
    size_t begin = 0, end = s.size();
    while (begin < end && space(s[begin])) begin++;
    while (end > begin && space(s[end - 1])) end--;
    return s.substr(begin, end - begin);
}

std::string joinPath(const std::string &directory, const std::string &name) {
    if (!directory.empty() && directory.back() == '/') return directory + name;
    return directory + "/" + name;
}

// What a root gets without a listing: one root alone in its directory is
// taken as whole-directory; several share it and are virtual for certain.
RootMembers assumedMembers(bool sharedDirectory) {
    RootMembers m;
    m.kind = sharedDirectory ? MemberKind::None : MemberKind::WholeDirectory;
    m.source = MemberSource::Assumed;
    return m;
}

const RootMembers *previousFor(const MemberTable *previous, const std::string &id) {
    if (!previous) return nullptr;
    auto it = previous->find(id);
    return it == previous->end() ? nullptr : &it->second;
}

// " (<the system's words>)", "" when there is no error.
std::string errorSuffix(const jl::Error &error) {
    return error.kind == jl::ErrorKind::None ? std::string() : " (" + error.message + ")";
}

const char *stopName(MemberLoadStop stop) {
    switch (stop) {
        case MemberLoadStop::None: return "none";
        case MemberLoadStop::Cancelled: return "cancelled";
        case MemberLoadStop::Deadline: return "deadline passed";
        case MemberLoadStop::ShareUnreachable: return "share unreachable";
    }
    return "none";
}

std::string asciiFolded(const std::string &text) {
    std::string out = text;
    for (char &c : out) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return out;
}

struct DirectoryGroup {
    const std::string *ioPath = nullptr;  // the first record's rootPath
    std::vector<const IntakeRecord *> roots;
    bool needsMembers = false;
};

} // anonymous namespace

std::string namedSidecarName(std::string_view id) {
    std::string name = ".intake.";
    name.append(id.data(), id.size());
    name += ".json";
    return name;
}

bool isSafeRelativePath(std::string_view path, path::Style style) {
    if (path.empty() || path.front() == '/') return false;
    if (path.find('\0') != std::string_view::npos || path.find('\\') != std::string_view::npos) {
        return false;
    }
    if (style == path::Style::Windows && path.find(':') != std::string_view::npos) return false;
    size_t start = 0;
    while (true) {
        const size_t slash = path.find('/', start);
        const std::string_view segment =
            path.substr(start, slash == std::string_view::npos ? std::string_view::npos : slash - start);
        if (segment.empty() || segment == "." || segment == "..") return false;
        if (slash == std::string_view::npos) return true;
        start = slash + 1;
    }
}

bool parseSidecarMemberPaths(std::string_view json, std::vector<std::string> &paths, bool *singles) {
    paths.clear();
    if (singles) *singles = false;
    const std::string_view text = trimmedJson(json);
    if (text.empty()) return false;
    const Json root = parseJsonValue(text);
    const Json *files = root.find("files");
    if (!files || !files->asArray()) return false;
    paths.reserve(files->asArray()->size());
    for (const Json &entry : *files->asArray()) {
        const std::string *path = stringOf(entry.find("path"));
        if (!path || !isSafeRelativePath(*path)) {
            paths.clear();
            return false;
        }
        paths.push_back(*path);
    }
    if (singles) *singles = isTrue(root.find("singles"));
    return true;
}

MemberTable loadMembers(const std::vector<IntakeRecord> &records,
                        SidecarFileAccess &fs,
                        const MemberTable *previous,
                        const std::function<bool(const IntakeRecord &)> &needsMembers,
                        MemberLoadStats *statsOut,
                        const MemberLoadLimits &limits,
                        const MemberReuse &reuse) {
    MemberLoadStats stats;
    MemberTable table;
    table.reserve(records.size());

    auto wants = [&](const IntakeRecord &r) { return !needsMembers || needsMembers(r); };

    // Checked before every filesystem call: true once I/O has to end.
    std::string stopPath;
    auto stopped = [&](const std::string &path) {
        if (stats.stop != MemberLoadStop::None) return true;
        if (limits.cancel && limits.cancel->load(std::memory_order_relaxed)) {
            stats.stop = MemberLoadStop::Cancelled;
        } else if (limits.now && limits.now() >= limits.deadline) {
            stats.stop = MemberLoadStop::Deadline;
        } else {
            return false;
        }
        stopPath = path;
        return true;
    };
    // A failed call whose error says the share is gone ends all I/O.
    auto noteFailure = [&](const jl::Error &error, const std::string &path) {
        if (stats.stop != MemberLoadStop::None || error.kind != jl::ErrorKind::Unreachable) return;
        stats.stop = MemberLoadStop::ShareUnreachable;
        stats.stopError = error;
        stopPath = path;
    };
    // A root this load could not verify: its previous classification, else
    // the assumption for its directory.
    auto keepOrAssume = [&](const IntakeRecord *r, bool shared) {
        if (const RootMembers *prev = previousFor(previous, r->id)) {
            RootMembers kept = *prev;
            kept.source = MemberSource::Previous;
            table[r->id] = std::move(kept);
            stats.keptPrevious++;
        } else {
            table[r->id] = assumedMembers(shared);
        }
    };

    // Incremental: the changed directories, ASCII-folded.
    const bool incremental = reuse.enabled && previous != nullptr && reuse.previousKeys != nullptr;
    std::unordered_set<std::string> changed;
    if (incremental) {
        for (const std::string &key : reuse.changedKeys) changed.insert(asciiFolded(key));
    }
    // Every root of `g` keeps a listed classification from the previous
    // load, under the same key, and none of them needs a list it skipped.
    auto reusable = [&](const DirectoryGroup &g, const std::string &groupKey) {
        if (!incremental || changed.count(asciiFolded(groupKey)) != 0) return false;
        for (const IntakeRecord *r : g.roots) {
            const RootMembers *prev = previousFor(previous, r->id);
            if (!prev || (prev->source != MemberSource::Listed && prev->source != MemberSource::Reused)) {
                return false;
            }
            if (prev->kind == MemberKind::None && wants(*r)) return false;
            auto key = reuse.previousKeys->find(r->id);
            if (key == reuse.previousKeys->end() || key->second != r->rootKey) return false;
        }
        return true;
    };

    // Group by match key, so virtual roots sharing a directory (and NFC/NFD
    // spellings of one directory) cost one listing.
    std::unordered_map<std::string_view, size_t> groupOf;
    groupOf.reserve(records.size());
    std::vector<DirectoryGroup> groups;
    for (const IntakeRecord &r : records) {
        if (r.rootKey.empty()) {
            table[r.id] = assumedMembers(true);  // unmatchable anyway
            continue;
        }
        auto [it, inserted] = groupOf.try_emplace(std::string_view(r.rootKey), groups.size());
        if (inserted) {
            groups.emplace_back();
            groups.back().ioPath = &r.rootPath;
        }
        DirectoryGroup &g = groups[it->second];
        g.roots.push_back(&r);
        if (wants(r)) g.needsMembers = true;
    }
    stats.directories = groups.size();

    std::vector<std::string> names;
    std::string contents;
    for (const DirectoryGroup &g : groups) {
        const bool shared = g.roots.size() > 1;
        if (!g.needsMembers) {
            stats.directoriesSkipped++;
            for (const IntakeRecord *r : g.roots) table[r->id] = assumedMembers(shared);
            continue;
        }
        if (!shared) {
            // A lone root: virtual roots come two or more to a folder, so
            // list only when the last load found a member list here.
            const RootMembers *prev = previousFor(previous, g.roots.front()->id);
            if (!prev || prev->kind != MemberKind::Members) {
                stats.directoriesAssumed++;
                table[g.roots.front()->id] = assumedMembers(false);
                continue;
            }
        }

        if (reusable(g, g.roots.front()->rootKey)) {
            stats.directoriesReused++;
            for (const IntakeRecord *r : g.roots) {
                RootMembers kept = *previousFor(previous, r->id);
                kept.source = MemberSource::Reused;
                table[r->id] = std::move(kept);
            }
            continue;
        }

        if (stopped(*g.ioPath)) {
            stats.directoriesNotTried++;
            for (const IntakeRecord *r : g.roots) keepOrAssume(r, shared);
            continue;
        }
        stats.directoriesListed++;
        jl::Error listError;
        if (!fs.listDirectory(*g.ioPath, names, listError)) {
            stats.listFailures++;
            noteFailure(listError, *g.ioPath);
            if (stats.stop == MemberLoadStop::None) {
                logInfo("members: cannot list " + *g.ioPath + errorSuffix(listError) +
                        "; keeping the previous members");
            }
            for (const IntakeRecord *r : g.roots) keepOrAssume(r, shared);
            continue;
        }

        std::unordered_set<std::string_view> present(names.begin(), names.end());
        for (const IntakeRecord *r : g.roots) {
            const std::string sidecar = namedSidecarName(r->id);
            RootMembers m;
            m.source = MemberSource::Listed;
            if (present.find(sidecar) == present.end()) {
                m.kind = MemberKind::WholeDirectory;
                table[r->id] = std::move(m);
                continue;
            }
            if (!wants(*r)) {
                // Virtual, but it renders nothing: the read is not worth it.
                m.kind = MemberKind::None;
                table[r->id] = std::move(m);
                continue;
            }

            const std::string path = joinPath(*g.ioPath, sidecar);
            bool parsed = false;
            for (int attempt = 0; attempt < 2 && !parsed; attempt++) {
                if (stopped(path)) break;
                if (attempt > 0) stats.sidecarRetries++;
                stats.sidecarReads++;
                jl::Error readError;
                const bool read = fs.readFile(path, contents, readError);
                if (!read) noteFailure(readError, path);
                parsed = read && parseSidecarMemberPaths(contents, m.relativePaths, &m.singles);
            }
            if (parsed) {
                m.kind = MemberKind::Members;
                table[r->id] = std::move(m);
                continue;
            }

            // Virtual for certain (the listing showed its sidecar): only a
            // previous member list can stand in for this one.
            const bool gaveUp = stats.stop != MemberLoadStop::None;
            if (!gaveUp) stats.sidecarFailures++;
            const RootMembers *prev = previousFor(previous, r->id);
            if (prev && prev->kind == MemberKind::Members) {
                RootMembers kept = *prev;
                kept.source = MemberSource::Previous;
                table[r->id] = std::move(kept);
                stats.keptPrevious++;
                if (!gaveUp) logInfo("members: unreadable " + path + " after a retry; keeping the previous list");
            } else {
                m.kind = MemberKind::None;
                m.relativePaths.clear();
                table[r->id] = std::move(m);
                if (!gaveUp) logInfo("members: unreadable " + path + " after a retry; the root matches nothing");
            }
        }
    }

    if (stats.stop != MemberLoadStop::None) {
        std::string line = std::string("members: stopped, ") + stopName(stats.stop) + errorSuffix(stats.stopError) +
                           ", at " + stopPath + "; " + std::to_string(stats.directoriesNotTried) +
                           " more directories keep their previous members";
        logInfo(line);
    }

    if (statsOut) *statsOut = stats;
    return table;
}

JL_COMPONENT_END
