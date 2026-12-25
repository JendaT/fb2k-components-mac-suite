//
//  IntakeGcPlan.mm
//  foo_jl_intake
//

#include "IntakeGcPlan.h"

#include "IntakeJsonNS.h"

#include <algorithm>
#include <unordered_map>

namespace intake JL_HIDDEN {

const char *const kGcDryRunName = "gc dry run";

namespace {

std::string fromNS(NSString *s) {
    const char *c = s.UTF8String;
    return c ? std::string(c) : std::string();
}

// One row of the dry run's reply.
struct GcDryRunRow {
    bool hasPaths = false;  // `paths` was an array, every entry of it usable
    std::vector<GcListedFile> files;
};

// The rows by id, the first of each. A `paths` with an entry that has no
// path is no list at all: a list with holes must not pass for gc's own.
std::unordered_map<std::string, GcDryRunRow> parseGcDryRun(const Json &json) {
    const id data = foundationValue(json);
    std::unordered_map<std::string, GcDryRunRow> out;
    if (![data isKindOfClass:[NSArray class]]) return out;
    for (id entry in (NSArray *)data) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = entry;
        id rootId = d[@"id"];
        if (![rootId isKindOfClass:[NSString class]]) continue;
        GcDryRunRow row;
        id paths = d[@"paths"];
        row.hasPaths = [paths isKindOfClass:[NSArray class]];
        if (row.hasPaths) {
            for (id p in (NSArray *)paths) {
                id path = [p isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)p)[@"path"] : nil;
                if (![path isKindOfClass:[NSString class]] || [(NSString *)path length] == 0) {
                    row.hasPaths = false;
                    row.files.clear();
                    break;
                }
                GcListedFile file;
                file.path = fromNS(path);
                id kind = ((NSDictionary *)p)[@"kind"];
                if ([kind isKindOfClass:[NSString class]]) file.kind = fromNS(kind);
                id to = ((NSDictionary *)p)[@"to"];
                if ([to isKindOfClass:[NSString class]]) file.to = fromNS(to);
                row.files.push_back(std::move(file));
            }
        }
        out.emplace(fromNS(rootId), std::move(row));
    }
    return out;
}

// A file of gc's own list, as the confirmation shows it.
std::string listedText(const GcListedFile &file) {
    std::string mark;
    if (file.kind == "shadow") mark = "lower-quality copy";
    if (file.kind == "artifact") mark = "other file";
    if (!file.to.empty()) mark += (mark.empty() ? "moved to " : ", moved to ") + file.to;
    return mark.empty() ? file.path : file.path + " (" + mark + ")";
}

// Why the list shown is not gc's own, for the confirmation as a whole; ""
// when there is nothing to say.
std::string listNote(const std::vector<GcConfirmRoot> &roots, const GcListState &list) {
    std::string note;
    switch (list.list) {
        case GcList::NotAsked:
        case GcList::Replied: return std::string();
        case GcList::Late: note = "Intake's exact list did not come within 10 s"; break;
        case GcList::Failed: note = "Intake's exact list could not be read: " + list.error; break;
        case GcList::OtherAlbum: note = "Intake is still checking another album"; break;
    }
    const bool anyRecord =
        std::any_of(roots.begin(), roots.end(), [](const GcConfirmRoot &r) { return r.filesKnown; });
    if (!anyRecord) return note + ".";
    return note + "; this list comes from the " + (roots.size() == 1 ? "album's record." : "albums' records.");
}

std::string joinPath(const std::string &directory, const std::string &name) {
    if (!directory.empty() && directory.back() == '/') return directory + name;
    return directory + "/" + name;
}

} // anonymous namespace

std::vector<std::string> gcLocalPaths(const PlacedRootFiles &files) {
    std::vector<std::string> out;
    out.reserve(files.files.size());
    for (const SidecarFile &f : files.files) out.push_back(joinPath(files.rootPath, f.path));
    return out;
}

GcConfirmRoot gcConfirmRoot(const ActionRoot &root, const PlacedRootFiles *files, const std::string &error) {
    GcConfirmRoot c;
    c.root = root;
    if (files != nullptr) {
        c.filesKnown = true;
        c.wholeFolder = files->wholeFolder;
        c.localPaths = gcLocalPaths(*files);
    } else {
        c.filesError = error.empty() ? std::string("its sidecar could not be read") : error;
    }
    return c;
}

GcListState applyGcDryRun(std::vector<GcConfirmRoot> &roots, const std::vector<MutationRoot> &named,
                          const EnvelopeResult &reply) {
    const MutationOutcome outcome = summarizeMutation(CliCommand::Gc, named, reply, kGcDryRunName);
    std::unordered_map<std::string, std::string> why;
    const std::string prefix = std::string(kGcDryRunName) + ": ";
    for (const auto &e : outcome.rootErrors) {
        const bool prefixed = e.second.compare(0, prefix.size(), prefix) == 0;
        why.emplace(e.first, prefixed ? e.second.substr(prefix.size()) : e.second);
    }
    std::unordered_map<std::string, GcDryRunRow> rows;
    if (reply.outcome == CliOutcome::Ok || reply.outcome == CliOutcome::Partial) rows = parseGcDryRun(reply.data);

    bool anyListed = false;
    for (GcConfirmRoot &r : roots) {
        r.listed = false;
        r.gcFiles.clear();
        r.listError.clear();
        auto row = rows.find(r.root.id);
        if (row != rows.end() && row->second.hasPaths) {
            r.listed = anyListed = true;
            r.gcFiles = row->second.files;
            continue;
        }
        auto w = why.find(r.root.id);
        r.listError = w != why.end()       ? w->second
                      : row != rows.end() ? std::string("it lists no files for this album")
                                          : std::string("it leaves this album out");
    }
    GcListState state;
    state.list = GcList::Replied;
    const bool oneReason = !roots.empty() && std::all_of(roots.begin(), roots.end(), [&roots](const GcConfirmRoot &r) {
        return r.listError == roots.front().listError;
    });
    if (!anyListed && oneReason) {
        state.list = GcList::Failed;
        state.error = roots.front().listError;
        for (GcConfirmRoot &r : roots) r.listError.clear();
    }
    return state;
}

GcDryRunUse gcDryRunUse(const std::vector<std::string> &ids, const std::vector<std::string> &running) {
    if (running.empty()) return GcDryRunUse::Start;
    const bool covered = std::all_of(ids.begin(), ids.end(), [&running](const std::string &id) {
        return std::find(running.begin(), running.end(), id) != running.end();
    });
    return covered ? GcDryRunUse::Wait : GcDryRunUse::Without;
}

std::vector<std::string> gcUnreadErrors(const std::vector<GcConfirmRoot> &roots) {
    std::vector<std::string> out;
    for (const GcConfirmRoot &r : roots) {
        if (!r.listed && !r.filesKnown) out.push_back(r.filesError);
    }
    return out;
}

std::vector<std::string> gcAllPaths(const std::vector<GcConfirmRoot> &roots) {
    std::vector<std::string> out;
    for (const GcConfirmRoot &r : roots) {
        if (!r.listed) {
            out.insert(out.end(), r.localPaths.begin(), r.localPaths.end());
            continue;
        }
        for (const GcListedFile &file : r.gcFiles) out.push_back(listedText(file));
    }
    return out;
}

std::string gcConfirmTitle(size_t roots) {
    if (roots == 1) return "Delete the local copy of this album?";
    return "Delete the local copies of " + std::to_string(roots) + " albums?";
}

std::string gcConfirmText(const std::vector<GcConfirmRoot> &roots, const GcIncomeRows &income,
                          const GcListState &list, size_t maxListed) {
    const std::vector<std::string> paths = gcAllPaths(roots);
    std::string out;
    const size_t listed = std::min(paths.size(), maxListed);
    for (size_t i = 0; i < listed; i++) {
        if (!out.empty()) out += "\n";
        out += paths[i];
    }
    if (paths.size() > listed) {
        if (!out.empty()) out += "\n";
        out += "and " + std::to_string(paths.size() - listed) + " more";
    }
    if (paths.empty()) {
        const bool allListed =
            std::all_of(roots.begin(), roots.end(), [](const GcConfirmRoot &r) { return r.listed; });
        out = allListed ? "Intake finds no local files left to delete." : "No local file list could be read.";
    }

    std::string notes;
    const std::string note = listNote(roots, list);
    if (!note.empty()) notes += "\n\n" + note;
    for (const GcConfirmRoot &r : roots) {
        if (r.listed || r.listError.empty()) continue;
        notes += "\n\nIntake's exact list for " + albumLabel(r.root) + " could not be read: " + r.listError +
                 (r.filesKnown ? "; its files are listed from its record." : ".");
    }
    const bool anyWhole = std::any_of(roots.begin(), roots.end(), [](const GcConfirmRoot &r) {
        return !r.listed && r.filesKnown && r.wholeFolder;
    });
    if (anyWhole) {
        notes += "\n\nThe other files in these folders that were copied to the library (covers, cues, logs) are "
                 "deleted too.";
    }
    for (const GcConfirmRoot &r : roots) {
        if (r.listed || r.filesKnown) continue;
        notes += "\n\nThe file list of " + albumLabel(r.root) + " could not be read: " + r.filesError + ".";
    }
    const size_t rows = income.rows;
    if (rows > 0) {
        const std::string where = income.inFirst == rows ? std::string(" in the active playlist")
                                                         : " in " + std::to_string(income.playlists) + " playlists";
        notes += "\n\n" + std::to_string(rows) + (rows == 1 ? " row" : " rows") + where + " still " +
                 (rows == 1 ? "plays" : "play") + " these files.";
        if (income.offerSwap()) {
            notes += std::string(" \"Swap, then delete\" points ") + (rows == 1 ? "it" : "them") +
                     " at the library copies first.";
        } else {
            const size_t k = income.noLibraryCopy;
            notes += " " + std::to_string(k) + (k == 1 ? " of them has" : " of them have") +
                     " no library copy (a quality shadow or a file the sidecar does not list), so Delete leaves " +
                     (k == 1 ? "it as a dead entry." : "them as dead entries.");
        }
    }
    if (income.unchecked > 0) {
        const size_t u = income.unchecked;
        notes += "\n\n" + std::to_string(u) + (u == 1 ? " playlist row" : " playlist rows") +
                 " on a slow volume or under a share link could not be checked.";
        if (income.offerSwap()) notes += " \"Swap, then delete\" deletes nothing while a row is unchecked.";
    }
    notes += "\n\nThe library copies stay. gc checks them against the journal before it deletes anything.";
    return out + notes;
}

std::string gcConfirmSummary(const std::vector<GcConfirmRoot> &roots, const GcIncomeRows &income,
                             const GcListState &list, size_t maxListed) {
    const std::vector<std::string> paths = gcAllPaths(roots);
    std::string out = std::to_string(paths.size()) + " path(s)";
    const size_t listed = std::min(paths.size(), maxListed);
    for (size_t i = 0; i < listed; i++) out += (i == 0 ? ": " : " | ") + paths[i];
    if (paths.size() > listed) out += " (+" + std::to_string(paths.size() - listed) + " more)";
    switch (list.list) {
        case GcList::NotAsked: break;
        case GcList::Replied: {
            const size_t listedRoots = static_cast<size_t>(
                std::count_if(roots.begin(), roots.end(), [](const GcConfirmRoot &r) { return r.listed; }));
            out += "; gc's list for " + std::to_string(listedRoots) + " of " + std::to_string(roots.size()) + " root(s)";
            break;
        }
        case GcList::Late: out += "; from the records: gc's list is late"; break;
        case GcList::Failed: out += "; from the records: gc's list failed: " + list.error; break;
        case GcList::OtherAlbum:
            out += "; from the records: gc's list was not asked for (a dry run of another album is running)";
            break;
    }
    const size_t unreadable = gcUnreadErrors(roots).size();
    if (unreadable > 0) out += "; " + std::to_string(unreadable) + " root(s) without a file list";
    if (income.offerSwap()) {
        out += "; Swap, then delete offered (" + std::to_string(income.rows) + " income row(s)";
        if (income.inFirst != income.rows) out += " in " + std::to_string(income.playlists) + " playlist(s)";
        out += ")";
    } else if (income.rows > 0) {
        out += "; Swap, then delete not offered (" + std::to_string(income.rows) + " income row(s), " +
               std::to_string(income.noLibraryCopy) + " without a library copy)";
    } else {
        out += "; Swap, then delete not offered (no income row)";
    }
    if (income.unchecked > 0) {
        out += "; " + std::to_string(income.unchecked) + " row(s) not checked (slow volume or share link)";
    }
    return out;
}

GcRecheck recheckGcRoots(const std::vector<ActionRoot> &roots,
                         const std::function<const IntakeRecord *(const std::string &id)> &lookup) {
    GcRecheck out;
    for (const ActionRoot &root : roots) {
        const IntakeRecord *now = lookup ? lookup(root.id) : nullptr;
        if (now == nullptr) {
            out.dropped.emplace_back(root.id, "no longer listed by intake status");
        } else if (now->status != IntakeStatus::Placed) {
            out.dropped.emplace_back(root.id, std::string("now ") + intakeStatusName(now->status) + ", not placed");
        } else if (!now->hasPlaced || !now->placedVerified) {
            out.dropped.emplace_back(root.id, "placed.verified is no longer true");
        } else {
            ActionRoot kept = root;
            kept.status = now->status;
            kept.placedVerified = true;
            kept.placedTargetPath = now->placedTargetPath;
            out.keep.push_back(std::move(kept));
        }
    }
    return out;
}

} // namespace intake
