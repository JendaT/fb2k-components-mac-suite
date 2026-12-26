//
//  IntakeTagFlow.cpp
//  foo_jl_intake
//
//  See IntakeTagFlow.h.
//

#include "intake/fb2k/IntakeTagFlow.h"

#include <SDK/foobar2000.h>

#include <chrono>
#include <unordered_set>
#include <utility>

#include "common/Path.h"
#include "intake/IntakeActivity.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSlowVolumeGuard.h"
#include "intake/IntakeStatusModel.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeTagAddress.h"
#include "intake/IntakeTagFlowRules.h"
#include "intake/IntakeTagReread.h"
#include "intake/IntakeTagWriteRun.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "intake/fb2k/IntakeStatusProvider.h"

JL_COMPONENT_BEGIN(intake)

namespace {

// The menu's 30 min: the status bar deadline and the stuck pid.
constexpr std::chrono::milliseconds kTagWriteDeadline = std::chrono::minutes(30);

// The re-read's path conversions in all (main thread; Swap's budget).
constexpr auto kConvertBudget = std::chrono::milliseconds(200);

// The one tag write (the lane allows one): own or adopted.
struct RunningWrite {
    uint64_t serial = 0;
    std::string stem;
    uint64_t lane = 0;  // 0: adopted while the lane was taken
    TagWriteForm form = TagWriteForm::Write;
    std::string label;
    std::string id;
    std::string releaseDir;               // CLI namespace
    std::vector<std::string> trackPaths;  // relative; empty for an adopted run
    std::string choicesPath;
    std::int64_t pid = 0;
    bool stuck = false;  // past its 30 min deadline
    TimerToken deadline;
    std::unique_ptr<ExitWatch> watch;  // adopted runs
    std::function<bool(const TagWriteOutcome &)> done;  // own writes: the session's
};

struct FlowState {
    TagFlowHost host = tagFlowHost();
    std::shared_ptr<Executor> executor = intakeExecutor();
    std::shared_ptr<Lane> lane = executor->makeLane("intake tagwrite", Priority::UserInitiated);
    bool stopped = false;
    std::shared_ptr<TagSession> session;
    std::unique_ptr<RunningWrite> write;
    uint64_t writeSerial = 0;
    // Re-reads waiting for the first view: a write an earlier session left
    // is finished at startup, before the first load (no view, no keys).
    std::vector<std::function<void()>> afterFirstView;
};

// Leaked on purpose: a write's end may come back after on_quit.
FlowState &flow() {
    static FlowState *state = new FlowState();
    return *state;
}

// The folder's own name, "" for a root.
std::string folderName(std::string_view folder) {
    if (path::parent(folder) == folder) return std::string();
    return std::string(path::fileName(folder));
}

CliPathMapping currentMapping(const IntakeView *view) {
    CliPathMapping mapping;
    mapping.mounts = mountTable();
    if (view) mapping.links = view->aliases().links();
    return mapping;
}

std::vector<std::string> currentIncomeGuard() {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    return incomeGuardFolders(flow().host.incomeFolders(), currentMapping(view.get()));
}

IntakeStatus baselineOf(const std::string &id) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view || id.empty()) return IntakeStatus::Unknown;
    const IntakeRecord *r = view->snapshot().recordForId(id);
    return r ? r->status : IntakeStatus::Unknown;
}

TagKeyFunction viewKey(std::shared_ptr<const IntakeView> view) {
    return [view](std::string_view path, std::string &key) {
        if (!view) return false;
        ViewScratch scratch;
        return view->matchKey(path, scratch, key);
    };
}

// --- the re-read of the written files (step 6) ---

void rereadWritten(const TagWriteEnd &end, const std::string &writeDir, const std::vector<std::string> &trackPaths) {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view) {
        logDebug("tag-apply: the re-read waits for the first load");
        flow().afterFirstView.push_back([end, writeDir, trackPaths] { rereadWritten(end, writeDir, trackPaths); });
        return;
    }
    const std::string releaseDir = end.releaseDir.empty() ? writeDir : end.releaseDir;
    const bool all = end.reread == TagReread::AllFiles;
    const std::vector<std::string> &paths = all ? trackPaths : end.rereadPaths;
    const TagRereadTarget target = tagRereadTarget(releaseDir, paths, all, viewKey(view), path::kNative);
    if (!target.usable()) {
        logDebug("tag-apply: no files to re-read in foobar2000" + (target.why.empty() ? "" : ": " + target.why));
        return;
    }
    if (target.dropped > 0) logDebug("tag-apply: " + std::to_string(target.dropped) + " path(s) left out of the re-read");

    metadb_handle_list handles;
    std::unordered_set<const metadb_handle *> seen;
    std::vector<std::string> forms;  // the volume forms the playlists use
    NativePathMenuBudget budget;
    size_t unchecked = 0;
    pfc::string8 scratch;
    std::string key;
    auto pm = playlist_manager::get();
    const t_size playlists = pm->get_playlist_count();
    for (t_size p = 0; p < playlists; p++) {
        metadb_handle_list items;
        pm->playlist_get_all_items(p, items);
        for (t_size i = 0; i < items.get_count(); i++) {
            if (!items[i].is_valid()) continue;
            const char *path = items[i]->get_path();
            noteVolumeForm(forms, path, path::kNative);
            bool refused = false;
            const char *native = intakeNativePath(path, scratch, &budget, &refused);
            if (native == nullptr) {
                if (refused) unchecked++;
                continue;
            }
            ViewScratch vs;
            if (!view->matchKey(native, vs, key) || !tagRereadMatches(target, key)) continue;
            if (seen.insert(items[i].get_ptr()).second) handles.add_item(items[i]);
        }
    }
    auto db = metadb::get();
    const auto known = [](const metadb_handle_ptr &handle) {
        metadb_info_container::ptr info;
        return handle.is_valid() && handle->get_async_info_ref(info);
    };
    const auto add = [&](const metadb_handle_ptr &handle) {
        if (seen.insert(handle.get_ptr()).second) handles.add_item(handle);
    };
    // A known file in no playlist, kept under a share link (the Media
    // Library): its link form, only when foobar2000 already has its tags.
    // Any other would be a new, duplicate metadb entry.
    const CliPathMapping mapping = currentMapping(view.get());
    for (const std::string &mac : target.files) {
        for (const std::string &link : tagLinkPaths(mac, mapping.mounts, mapping.links, path::kNative)) {
            const metadb_handle_ptr handle = db->handle_create(link.c_str(), 0);
            if (known(handle)) add(handle);
        }
    }
    // The canonical form of each known file, on a volume form the
    // playlists already use (Swap's rule: never the plain file:// form,
    // which would add duplicate metadb entries).
    const auto canonicalHandle = [&](const std::string &file) -> metadb_handle_ptr {
        if (file.empty()) return {};
        pfc::string8 canonical;
        try {
            filesystem::g_get_canonical_path(("file://" + file).c_str(), canonical);
        } catch (...) {
            return {};
        }
        if (canonical.is_empty() || !hasVolumeForm(forms, canonical.c_str(), path::kNative)) return {};
        return db->handle_create(canonical.c_str(), 0);
    };
    const auto convertStart = steadyNow();
    for (const std::string &mac : target.files) {
        if (steadyNow() - convertStart > kConvertBudget) {
            logInfo("tag-apply: the re-read's path conversions took too long; files in no playlist may show old tags "
                    "until Reload info");
            break;
        }
        const metadb_handle_ptr own = canonicalHandle(mac), other = canonicalHandle(tagOtherSpelling(mac, path::kNative));
        const bool otherKnown = known(other);
        if (otherKnown) add(other);
        if (own.is_valid() && (!otherKnown || known(own))) add(own);
    }
    if (unchecked > 0) {
        logInfo("tag-apply: " + std::to_string(unchecked) +
                " playlist row(s) on a slow volume were not checked for the re-read");
    }
    const size_t count = handles.get_count();
    if (count == 0) {
        logDebug("tag-apply: none of the written files is in a playlist");
        return;
    }
    logDebug("tag-apply: re-reading " + std::to_string(count) + " written file(s) in foobar2000");
    metadb_io_v2::get()->load_info_async(
        handles, metadb_io::load_info_force, core_api::get_main_window(),
        metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors,
        fb2k::makeCompletionNotify([count](unsigned code) {
            logDebug("tag-apply: re-read " + std::to_string(count) + " file(s) (" +
                     (code == metadb_io::load_info_success   ? "success"
                      : code == metadb_io::load_info_aborted ? "aborted"
                                                             : "errors") +
                     ")");
        }));
}

// --- the end of a write ---

void deleteFilesLater(const std::string &stem, const std::string &choicesPath) {
    const FlowState &f = flow();
    f.lane->post([files = f.host.runFiles, dir = f.host.outputDirectory, stem, choicesPath] {
        if (!stem.empty()) deleteRunFiles(*files, dir, stem);
        if (!choicesPath.empty()) files->remove(choicesPath);
    });
}

// Main thread: a write ended (own, adopted or found ended at startup).
void writeEnded(std::unique_ptr<RunningWrite> w, const TagWriteOutcome &outcome) {
    FlowState &f = flow();
    if (f.stopped) return;  // the next session finishes it from its run file
    const TagWriteEnd &end = outcome.end;
    const std::string key = activityRunKey(w->stem);
    if (outcome.notStarted.empty()) {
        activityHub().end(key, end.activity, end.count);
        if (!end.consoleLine.empty()) {
            if (end.consoleError) {
                logError(end.consoleLine);
            } else {
                logInfo(end.consoleLine);
            }
        }
        // No window saw it end (adopted, or found ended at startup): where
        // to look next.
        if (end.noReply && !w->done && tagFormIsLibrary(w->form)) logInfo(tagWriteNoReplyLine(w->label));
        if (end.clearsRootError) {
            // As for any command that succeeded (the reload below takes the
            // tooltip off the rows): the id called, and the one the reply
            // names for a call by folder.
            f.host.clearRootError(w->id);
            f.host.clearRootError(outcome.reply.id);
        }
        if (!end.rootTooltip.empty() && !w->id.empty()) {
            f.host.setRootTooltip(w->id, end.rootTooltip, baselineOf(w->id));
        }
        if (end.reread != TagReread::None) rereadWritten(end, w->releaseDir, w->trackPaths);
    } else {
        ActivityResult failed;
        failed.succeeded = false;
        failed.reason = "not started";
        failed.detail = outcome.notStarted;
        activityHub().end(key, failed, size_t(0));
        logError("tag-apply: not started: " + outcome.notStarted);
    }
    if (w->watch) w->watch->cancel();
    if (w->lane != 0) f.host.releaseLane(w->lane);
    deleteFilesLater(w->stem, w->choicesPath);
    if (outcome.notStarted.empty() && end.refreshStatus) f.host.refresh();
    std::function<bool(const TagWriteOutcome &)> done = std::move(w->done);
    const bool seen = done && done(outcome);
    if (!seen && !end.unseenTooltip.empty() && !w->id.empty()) {
        f.host.setRootTooltip(w->id, end.unseenTooltip, baselineOf(w->id));
    }
}

// Main thread: the write `serial` ended; takes it out of the state.
void ownWriteEnded(uint64_t serial, const TagWriteOutcome &outcome) {
    FlowState &f = flow();
    if (!f.write || f.write->serial != serial) return;
    std::unique_ptr<RunningWrite> w = std::move(f.write);
    writeEnded(std::move(w), outcome);
}

void armStuckTimer(RunningWrite &w) {
    w.deadline = flow().executor->after(kTagWriteDeadline, [serial = w.serial] {
        FlowState &f = flow();
        if (f.stopped || !f.write || f.write->serial != serial) return;
        f.write->stuck = true;
        logInfo(tagWriteStuckLine(f.write->label, static_cast<int>(f.write->pid)));
    });
}

void beginEntry(const RunningWrite &w) {
    // The run's stem keys the entry: an adopted write may hold no lane token.
    const std::string key = activityRunKey(w.stem);
    activityHub().begin(key, tagActivityKind(w.form), 1, w.label);
    activityHub().deadline(key, kTagWriteDeadline.count(), tagWriteDeadlineResult());
}

// --- the host ---

std::string startWrite(const TagWriteJob &job, std::function<bool(const TagWriteOutcome &)> done) {
    FlowState &f = flow();
    if (f.stopped) return "Intake is not running.";
    const std::string why = f.host.whyNotStartable();
    if (!why.empty()) return tagLaneBusyLine(why);
    if (f.write) return tagLaneBusyLine("a tag write is running");
    CliConfig config;
    if (!f.host.config(config)) return tagLaneBusyLine("intake is not running or has no CLI path");
    const uint64_t lane = f.host.acquireLane();
    if (lane == 0) return tagLaneBusyLine("another intake command is still running");

    auto w = std::make_unique<RunningWrite>();
    w->serial = ++f.writeSerial;
    w->lane = lane;
    w->form = job.form;
    w->label = job.label;
    w->id = job.id;
    w->releaseDir = job.releaseDir;
    w->trackPaths = job.trackPaths;
    w->choicesPath = job.choicesPath;
    w->done = std::move(done);
    const std::string &dir = f.host.outputDirectory;
    w->stem = uniqueRunStem(*f.host.runFiles, dir, intakeClock()->wall(), *f.host.calendar, kTagWriteRunPrefix);

    TagWriteRunSpec spec;
    spec.directory = dir;
    spec.stem = w->stem;
    spec.file.command = CliCommand::TagApply;
    spec.file.tagForm = job.form;
    if (!job.id.empty()) spec.file.ids = {job.id};
    spec.file.releaseDir = job.releaseDir;
    spec.file.undoId = job.request.undoId;
    spec.file.label = job.label;
    spec.limits = tagCallLimits(job.request);

    const uint64_t serial = w->serial;
    const TagWriteForm form = job.form;
    const std::string label = job.label;
    TagWriteRunHandlers handlers;
    handlers.spawned = [serial, executor = f.executor](std::int64_t pid, bool written, const std::string &error) {
        executor->postMain([=] {
            FlowState &st = flow();
            if (st.write && st.write->serial == serial) st.write->pid = pid;
            if (!written) logError("tag-apply: the run file could not be completed (pid " + std::to_string(pid) +
                                   "): " + error);
        });
    };
    handlers.report = [form, executor = f.executor] {
        executor->postMain([line = tagWriteReportLine(form)] {
            if (!flow().stopped) logInfo(line);
        });
    };
    handlers.done = [serial, form, label, executor = f.executor](CliResult &&result) {
        logCliResult(result);
        executor->postMain([serial, outcome = tagWriteOutcome(form, result.envelope, label)] {
            ownWriteEnded(serial, outcome);
        });
    };

    beginEntry(*w);
    armStuckTimer(*w);
    logInfo("tag-apply: " + std::string(tagWriteFormWord(job.form)) + " on " + job.label + " (run file " + w->stem +
            ".run)");
    f.write = std::move(w);
    f.lane->post([serial, config = std::move(config), request = job.request, spec = std::move(spec),
                  handlers = std::move(handlers), writes = f.host.writes, cli = f.host.cli,
                  store = runFileStore(*f.host.runFiles), lane = f.lane, executor = f.executor] {
        std::string refusal;
        if (startTagWriteRun(*writes, cli, store, config, request, spec, lane, handlers, refusal)) return;
        TagWriteOutcome o;
        o.notStarted = refusal.empty() ? std::string("the call could not start") : refusal;
        executor->postMain([serial, o] { ownWriteEnded(serial, o); });
    });
    return std::string();
}

bool playingInWriteSet(const TagWriteJob &job) {
    // A write that can't start is refused before it would stop playback.
    if (!flow().host.whyNotStartable().empty()) return false;
    metadb_handle_ptr playing;
    if (!playback_control::get()->get_now_playing(playing) || !playing.is_valid()) return false;
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view) return false;
    const TagRereadTarget target =
        tagRereadTarget(job.releaseDir, job.writePaths, job.writePaths.empty(), viewKey(view), path::kNative);
    if (!target.usable()) return false;
    pfc::string8 scratch;
    const char *native = intakeNativePath(playing->get_path(), scratch);
    if (native == nullptr) return false;
    ViewScratch vs;
    std::string key;
    return view->matchKey(native, vs, key) && tagRereadMatches(target, key);
}

TagSessionHost makeHost() {
    TagSessionHost host;
    host.config = [](CliConfig &config, std::string &why) {
        if (flow().stopped || !flow().host.config(config)) {
            why = "intake is not running or has no CLI path";
            return false;
        }
        return true;
    };
    host.incomeFolders = [] { return currentIncomeGuard(); };
    host.idListed = [](const std::string &id) {
        const std::shared_ptr<const IntakeView> view = providerCurrentView();
        return view && view->snapshot().recordForId(id) != nullptr;
    };
    host.outputDirectory = flow().host.outputDirectory;
    host.startWrite = startWrite;
    host.playing = playingInWriteSet;
    host.stopPlayback = [] { playback_control::get()->stop(); };
    host.rootError = [](const std::string &id, const std::string &text) {
        flow().host.setRootTooltip(id, text, baselineOf(id));
    };
    return host;
}

TagSessionServices sessionServices() {
    TagSessionServices s = flow().host.session();
    s.executor = flow().executor;
    s.lane = s.executor->makeLane("intake tags", Priority::UserInitiated);
    s.cli = flow().host.cli;
    s.now = [clock = intakeClock()] { return std::chrono::duration<double>(clock->awake()).count(); };
    return s;
}

void watchAdopted(RunningWrite &w, const RunFile &file) {
    const FlowState &f = flow();
    w.watch = f.host.watchExit(file.pid, file.start, f.lane,
                               [serial = w.serial, files = f.host.runFiles, dir = f.host.outputDirectory,
                                stem = w.stem, form = w.form, label = w.label, executor = f.executor] {
        std::string text, error;
        if (!readRunOutput(*files, dir, runOutputName(stem), text, error)) text.clear();
        executor->postMain([serial, outcome = tagWriteOutcome(form, parseDetachedOutput(text, error), label)] {
            ownWriteEnded(serial, outcome);
        });
    });
}

std::unique_ptr<RunningWrite> leftoverWrite(const LeftoverRun &run) {
    auto w = std::make_unique<RunningWrite>();
    w->serial = ++flow().writeSerial;
    w->stem = run.stem;
    w->form = run.file.tagForm;
    w->label = run.file.label.empty() ? (run.file.ids.empty() ? run.file.releaseDir : run.file.ids.front())
                                      : run.file.label;
    w->id = run.file.ids.empty() ? std::string() : run.file.ids.front();
    w->releaseDir = run.file.releaseDir;
    w->pid = run.file.pid;
    return w;
}

} // namespace

// --- the hooks ---

std::string tagFlowOpen(const ActionEntry &entry) {
    FlowState &f = flow();
    if (f.stopped) return "not run: intake is not running";
    if (!entry.enabled) return "not run: the item is disabled";
    TagSessionTarget target;
    if (entry.action == IntakeAction::FindIntakeRecord) {
        if (entry.folder.empty()) return "not run: no folder";
        const std::shared_ptr<const IntakeView> view = providerCurrentView();
        const CliPathMapping mapping = currentMapping(view.get());
        const ReleaseDirResult dir =
            releaseDirForCli(entry.folder, mapping, incomeGuardFolders(flow().host.incomeFolders(), mapping));
        if (dir.status != ReleaseDirStatus::Ok) {
            logInfo("find-intake-record: " + entry.folder + ": " + dir.why);
            return "not run: " + dir.why;
        }
        target.releaseDir = dir.dir;
        target.label = folderName(entry.folder);
    } else if (entry.action == IntakeAction::ReviewTags || entry.action == IntakeAction::EditLibraryTags) {
        if (entry.roots.size() != 1) return "not run: one album at a time";
        const ActionRoot &root = entry.roots.front();
        target.id = root.id;
        target.label = activityHub().labelFor(root.id, root.rootPath);
        target.status = intakeStatusName(root.status);
        target.library = entry.action == IntakeAction::EditLibraryTags;
    } else {
        return "not run: not a tag review item";
    }
    if (f.session && !f.session->closed()) {
        if (f.session->shows(target)) {
            f.session->window().bringToFront();
            return "the window is open already";
        }
        if (f.session->busy()) {
            f.session->anotherAlbumAsked();
            return "not run: the tag window is busy with another album";
        }
        f.session->window().closeWithoutAsking();
    }
    const std::shared_ptr<TagSession> session = TagSession::create(sessionServices(), makeHost());
    session->onClosed = [](TagSession &closed) {
        if (flow().session.get() == &closed) flow().session.reset();
    };
    f.session = session;
    session->open(target);
    return target.id.empty() ? "looking up " + target.releaseDir : "opened " + target.id;
}

void tagFlowAdopt(const LeftoverRun &run) {
    FlowState &f = flow();
    if (f.stopped) return;
    std::unique_ptr<RunningWrite> w = leftoverWrite(run);
    if (f.write) {
        // Never two: the second keeps its files for the next session.
        logError("tag-apply: a second running tag write was found (" + run.stem + "); left alone");
        return;
    }
    w->lane = f.host.acquireLane();
    if (w->lane == 0) logDebug("tag-apply: the lane was busy while adopting " + run.stem);
    logInfo("tag-apply: adopted a tag write from an earlier session: pid " + std::to_string(run.file.pid) + ", " +
            w->label + " (run file " + run.stem + ".run); intake commands wait until it ends");
    beginEntry(*w);
    armStuckTimer(*w);
    watchAdopted(*w, run.file);
    f.write = std::move(w);
}

void tagFlowFinishLeftover(const LeftoverRun &run, const EnvelopeResult &envelope) {
    FlowState &f = flow();
    if (f.stopped) return;
    std::unique_ptr<RunningWrite> w = leftoverWrite(run);
    logInfo("tag-apply: a tag write from an earlier session has ended (" +
            (run.file.provisional ? std::string("no pid recorded") : "pid " + std::to_string(run.file.pid)) + ", " +
            w->label + "); applying its result");
    beginEntry(*w);
    writeEnded(std::move(w), tagWriteOutcome(run.file.tagForm, envelope, run.file.label));
}

int tagFlowStuckPid() {
    const FlowState &f = flow();
    return f.write && f.write->stuck ? int(f.write->pid) : 0;
}

void tagFlowViewPublished(std::shared_ptr<const IntakeView> view) {
    if (!view) return;
    intakeExecutor()->postMain([view = std::move(view)] {
        FlowState &f = flow();
        if (f.stopped) return;
        std::vector<std::function<void()>> waiting = std::move(f.afterFirstView);
        f.afterFirstView.clear();
        for (const std::function<void()> &fn : waiting) fn();
        if (!f.session || f.session->closed()) return;
        const std::string id = f.session->address().id;
        if (id.empty()) return;
        const IntakeRecord *r = view->snapshot().recordForId(id);
        if (r) f.session->statusChanged(intakeStatusName(r->status));
    });
}

void tagFlowInit(const std::string &outputDirectory) {
    if (outputDirectory.empty()) return;
    const FlowState &f = flow();
    f.lane->post([sweep = f.host.sweepChoices, outputDirectory] {
        const size_t n = sweep(outputDirectory);
        if (n > 0) logDebug("tag-apply: removed " + std::to_string(n) + " leftover choices file(s)");
    });
}

void tagFlowShutdown() {
    FlowState &f = flow();
    if (f.stopped) return;
    f.stopped = true;
    if (f.session) {
        f.session->closeForQuit();
        f.session.reset();
    }
    if (f.write) {
        // The write goes on; its run file stays for the next session, which
        // adopts or finishes it (and re-reads the files then).
        logInfo(tagWriteQuitLine(f.write->label));
        if (f.write->watch) f.write->watch->cancel();
    }
}

JL_COMPONENT_END
