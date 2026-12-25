//
//  IntakeExecuteTracker.cpp
//  foo_jl_intake
//

#include "intake/IntakeExecuteTracker.h"

#include <algorithm>
#include <map>
#include <unordered_set>
#include <utility>

#include "intake/IntakeJson.h"

JL_COMPONENT_BEGIN(intake)

const char *const kResumeRevertedText =
    "reverted to approved: the library copy was missing or did not verify; execute it again";

namespace {

constexpr size_t kMaxRunFileBytes = 64 * 1024;
constexpr size_t kMaxOutputBytes = size_t(32) << 20;  // the runner's stdout cap

// The code of the synthetic error a reverted resume row becomes. Never
// shown: unknown codes are rendered from their msg (IntakeErrorMap).
const char *const kRevertedCode = "E_RESUME_REVERTED";

std::string joinPath(const std::string &dir, const std::string &name, jl::path::Style style) {
    if (dir.empty()) return name;
    if (style == jl::path::Style::Windows) return jl::path::join(dir, name, style);
    return dir.back() == '/' ? dir + name : dir + "/" + name;
}

} // anonymous namespace

// --- the files ---

std::string uniqueRunStem(RunFileAccess &files, const std::string &dir, jl::WallTime now,
                          const jl::LocalCalendar &calendar, const char *prefix, jl::path::Style style) {
    const std::string base = newRunStem(now, calendar, prefix);
    std::string stem = base;
    for (int n = 2; n <= 100; n++) {
        const bool taken = files.exists(joinPath(dir, runFileName(stem), style)) ||
                           files.exists(joinPath(dir, runOutputName(stem), style)) ||
                           files.exists(joinPath(dir, runTempName(stem), style));
        if (!taken) return stem;
        stem = base + "-" + std::to_string(n);
    }
    return stem;
}

bool writeRunFile(RunFileAccess &files, const std::string &dir, const std::string &stem, const RunFile &file,
                  std::string &error, jl::path::Style style) {
    if (!isRunStem(stem)) {
        error = "not a run stem: " + stem;
        return false;
    }
    return files.replace(dir, joinPath(dir, runFileName(stem), style), joinPath(dir, runTempName(stem), style),
                         formatRunFile(file), error);
}

bool readRunOutput(RunFileAccess &files, const std::string &dir, const std::string &name, std::string &text,
                   std::string &error, jl::path::Style style) {
    return files.read(joinPath(dir, name, style), kMaxOutputBytes, text, error);
}

size_t deleteRunFiles(RunFileAccess &files, const std::string &dir, const std::string &stem, jl::path::Style style) {
    if (!isRunStem(stem)) return 0;
    size_t n = 0;
    for (const std::string &name : {runFileName(stem), runOutputName(stem), runTempName(stem)}) {
        if (files.remove(joinPath(dir, name, style))) n++;
    }
    return n;
}

RunFileStore runFileStore(RunFileAccess &files, jl::path::Style style) {
    RunFileStore store;
    store.write = [&files, style](const std::string &dir, const std::string &stem, const RunFile &file,
                                  std::string &error) { return writeRunFile(files, dir, stem, file, error, style); };
    store.remove = [&files, style](const std::string &dir, const std::string &stem) {
        deleteRunFiles(files, dir, stem, style);
    };
    return store;
}

// --- leftovers ---

LeftoverScan scanLeftoverRuns(RunFileAccess &files, const std::string &dir, const LivenessCheck &live,
                              const OutputWriterLookup &writer, jl::path::Style style) {
    LeftoverScan scan;
    std::vector<std::string> names;
    std::string listError;
    if (!files.list(dir, names, listError)) {
        scan.error = "cannot list " + dir + ": " + listError;
        return scan;
    }
    struct Files {
        bool run = false;
        bool output = false;
        bool temp = false;
    };
    std::map<std::string, Files> stems;  // name order
    for (const std::string &name : names) {
        std::string stem;
        RunFileKind kind;
        if (!parseRunFileName(name, stem, kind)) continue;
        if (!files.isFile(joinPath(dir, name, style))) continue;  // never a directory or a symlink
        Files &f = stems[stem];
        if (kind == RunFileKind::Run) f.run = true;
        if (kind == RunFileKind::Output) f.output = true;
        if (kind == RunFileKind::Temp) f.temp = true;
    }

    auto sweep = [&](const std::string &name, const std::string &why) {
        if (files.remove(joinPath(dir, name, style))) {
            scan.swept.push_back(name);
            scan.notes.push_back(name + ": " + why);
        }
    };

    for (const auto &entry : stems) {
        const std::string &stem = entry.first;
        const Files &f = entry.second;
        if (!f.run) {
            if (f.output) sweep(runOutputName(stem), "an output file with no run file");
            if (f.temp) sweep(runTempName(stem), "a temporary file with no run file");
            continue;
        }
        std::string text, error;
        RunFile file;
        bool ok = files.read(joinPath(dir, runFileName(stem), style), kMaxRunFileBytes, text, error) &&
                  parseRunFile(text, file, error, style);
        if (ok && file.output != runOutputName(stem)) {
            ok = false;
            error = "it names another output file (" + file.output + ")";
        }
        if (!ok) {
            const std::string why = "unusable run file (" + error + ")";
            sweep(runFileName(stem), why);
            if (f.output) sweep(runOutputName(stem), "the output of an " + why);
            if (f.temp) sweep(runTempName(stem), "a temporary file of an " + why);
            continue;
        }
        if (f.temp) sweep(runTempName(stem), "a stale temporary file next to its run file");
        LeftoverRun run;
        run.stem = stem;
        run.file = file;
        if (file.provisional) {
            // Written before the spawn: live while a process has the output
            // open; no output means the CLI never started.
            if (!f.output) {
                sweep(runFileName(stem), "a run file written before a start that never happened (no output)");
                continue;
            }
            std::int64_t pid = 0;
            ProcessStartTime start;
            if (writer && writer(joinPath(dir, runOutputName(stem), style), pid, start)) {
                run.file.pid = pid;
                run.file.start = start;
                run.byOutput = true;
                scan.adopt.push_back(std::move(run));
                continue;
            }
        } else if (live && live(file.pid, file.start)) {
            scan.adopt.push_back(std::move(run));
            continue;
        }
        if (f.output) {
            if (!readRunOutput(files, dir, file.output, run.output, run.outputError, style)) run.output.clear();
        } else {
            run.outputError = "no output file";
        }
        scan.finish.push_back(std::move(run));
    }
    return scan;
}

// --- results ---

EnvelopeResult parseDetachedOutput(std::string_view text, const std::string &readError) {
    if (!readError.empty()) return hostNoCli("the run left no readable output (" + readError + ")");
    bool blank = true;
    for (char c : text) {
        if (c != ' ' && c != '\t' && c != '\n' && c != '\r') {
            blank = false;
            break;
        }
    }
    if (blank) return hostNoCli("the run left no result (empty output; it may have been stopped)");
    int exitCode = 0;
    const Json value = parseJsonValue(text);
    const Json *ok = value.find("ok");
    if (ok && ok->asBool() == false) {
        // As parseEnvelope's exit 2: data null, or an empty array.
        const Json *data = value.find("data");
        const bool noData = !data || data->isNull() || (data->asArray() && data->asArray()->empty());
        exitCode = noData ? 2 : 1;
    }
    return parseEnvelope(text, exitCode);
}

RunSummary summarizeRun(CliCommand command, const std::vector<MutationRoot> &roots, const EnvelopeResult &envelope,
                        path::Style style) {
    RunSummary summary;
    if (command != CliCommand::Resume ||
        (envelope.outcome != CliOutcome::Ok && envelope.outcome != CliOutcome::Partial) ||
        !envelope.data.asArray()) {
        summary.outcome = summarizeMutation(command, roots, envelope, {}, style);
        return summary;
    }
    std::unordered_set<std::string> named;
    for (const MutationRoot &r : roots) named.insert(r.id);
    EnvelopeResult adjusted = envelope;
    Json::Array kept;
    for (const Json &row : *envelope.data.asArray()) {
        if (row.asObject()) {
            const std::string *rid = stringOf(row.find("id"));
            const std::string *resumed = stringOf(row.find("resumed"));
            if (rid && resumed && *resumed == "reverted_to_approved") {
                const std::string sid = untilNul(*rid);
                // Not one of ours: dropped, never broadcast.
                if (named.count(sid) &&
                    std::find(summary.reverted.begin(), summary.reverted.end(), sid) == summary.reverted.end()) {
                    summary.reverted.push_back(sid);
                    CliError e;
                    e.code = kRevertedCode;
                    e.msg = kResumeRevertedText;
                    e.path = sid;  // a named id: that root's error only (IntakeMutationResult rule 1)
                    e.hasPath = true;
                    adjusted.errors.push_back(e);
                }
                continue;
            }
        }
        kept.push_back(row);
    }
    if (!summary.reverted.empty()) {
        adjusted.outcome = kept.empty() ? CliOutcome::Failed : CliOutcome::Partial;
        adjusted.data = Json::array(std::move(kept));
    }
    summary.outcome = summarizeMutation(command, roots, adjusted, {}, style);
    return summary;
}

// --- the tracker ---

TrackedRun *ExecuteTracker::findMutable(const std::string &stem) {
    for (TrackedRun &r : runs_) {
        if (r.stem == stem) return &r;
    }
    return nullptr;
}

const TrackedRun *ExecuteTracker::find(const std::string &stem) const {
    for (const TrackedRun &r : runs_) {
        if (r.stem == stem) return &r;
    }
    return nullptr;
}

bool ExecuteTracker::begin(const std::string &stem, CliCommand command, std::vector<std::string> ids,
                           std::vector<std::string> rootPaths, RunFollowUps followUps) {
    if (stem.empty() || ids.empty() || find(stem) != nullptr) return false;
    TrackedRun r;
    r.stem = stem;
    r.command = command;
    r.state = RunState::Starting;
    r.ids = std::move(ids);
    if (rootPaths.size() == r.ids.size()) r.rootPaths = std::move(rootPaths);
    r.followUps = followUps;
    runs_.push_back(std::move(r));
    return true;
}

bool ExecuteTracker::spawned(const std::string &stem, std::int64_t pid, const ProcessStartTime &start) {
    TrackedRun *r = findMutable(stem);
    if (r == nullptr || r->state != RunState::Starting || pid <= 0) return false;
    r->state = RunState::Running;
    r->pid = pid;
    r->start = start;
    return true;
}

bool ExecuteTracker::adopt(const std::string &stem, const RunFile &file) {
    if (stem.empty() || file.ids.empty() || find(stem) != nullptr) return false;
    TrackedRun r;
    r.stem = stem;
    r.command = file.command;
    r.state = RunState::Adopted;
    r.pid = file.pid;
    r.start = file.start;
    r.ids = file.ids;
    if (file.rootPaths.size() == file.ids.size()) r.rootPaths = file.rootPaths;
    r.followUps = file.followUps;
    runs_.push_back(std::move(r));
    return true;
}

bool ExecuteTracker::exited(const std::string &stem) {
    TrackedRun *r = findMutable(stem);
    if (r == nullptr || (r->state != RunState::Running && r->state != RunState::Adopted)) return false;
    r->state = RunState::Exited;
    return true;
}

bool ExecuteTracker::remove(const std::string &stem) {
    auto it = std::find_if(runs_.begin(), runs_.end(), [&stem](const TrackedRun &r) { return r.stem == stem; });
    if (it == runs_.end()) return false;
    runs_.erase(it);
    return true;
}

std::vector<std::string> ExecuteTracker::liveRunIds() const {
    std::vector<std::string> out;
    for (const TrackedRun &r : runs_) {
        for (const std::string &id : r.ids) {
            if (std::find(out.begin(), out.end(), id) == out.end()) out.push_back(id);
        }
    }
    return out;
}

JL_COMPONENT_END
