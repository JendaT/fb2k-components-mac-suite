//
//  IntakeTagFlow.mm
//  foo_jl_intake
//
//  See IntakeTagFlow.h.
//

#import "IntakeTagFlow.h"

#include "IntakeActions.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "IntakeMounts.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "IntakeService.h"

#include "intake/IntakeActivity.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSlowVolumeGuard.h"
#include "intake/IntakeStatusModel.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeTagAddress.h"
#include "../Core/IntakeTagChoicesFiles.h"
#include "intake/IntakeTagFlowRules.h"
#include "intake/IntakeTagReread.h"
#include "../Core/IntakeCliMac.h"
#include "../Core/IntakeRunFiles.h"
#include "../Core/IntakeRunProcesses.h"
#include "intake/IntakeTagWriteRun.h"
#include "intake/IntakeView.h"
#include "intake/IntakeTagSession.h"
#include "intake/fb2k/IntakePlatform.h"
#import "../UI/IntakeTagReviewWindow.h"

#include <unistd.h>

#include <chrono>
#include <unordered_set>

namespace intake JL_HIDDEN {

namespace {

// The menu's 30 min: the status bar deadline and the stuck pid.
constexpr int64_t kTagWriteDeadlineMs = 30LL * 60 * 1000;

// The re-read's path conversions in all (main thread; Swap's budget).
constexpr auto kConvertBudget = std::chrono::milliseconds(200);

dispatch_queue_t flowQueue() {
    static dispatch_queue_t queue = [] {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
            DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
        attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_USER_INITIATED, 0);
        return dispatch_queue_create("com.foobar2000.intake.tagwrite", attr);
    }();
    return queue;
}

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
    std::unique_ptr<ExitWatch> watch;  // adopted runs
    std::function<bool(const TagWriteOutcome &)> done;  // own writes: the session's
};

struct FlowState {
    bool stopped = false;
    std::shared_ptr<TagSession> session;
    std::unique_ptr<RunningWrite> write;
    uint64_t writeSerial = 0;
    // Re-reads waiting for the first view: a write an earlier session left
    // is finished at startup, before the first load (no view, no keys).
    std::vector<std::function<void()>> afterFirstView;
};

FlowState &flow() {
    static FlowState *state = new FlowState();
    return *state;
}

std::string lastComponent(std::string path) {
    while (path.size() > 1 && path.back() == '/') path.pop_back();
    const size_t slash = path.rfind('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

CliPathMapping currentMapping(const IntakeView *view) {
    CliPathMapping mapping;
    mapping.mounts = readMountTable();
    if (view) mapping.links = view->aliases().links();
    return mapping;
}

std::vector<std::string> currentIncomeGuard() {
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    return incomeGuardFolders(serviceActionInfo().incomeFolders, currentMapping(view.get()));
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
    const TagRereadTarget target = tagRereadTarget(releaseDir, paths, all, viewKey(view), jl::path::kNative);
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
            noteVolumeForm(forms, path, jl::path::kNative);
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
    // A known file in no playlist, kept under a share link (the Media
    // Library): its link form, only when foobar2000 already has its tags.
    // Any other would be a new, duplicate metadb entry.
    const CliPathMapping mapping = currentMapping(view.get());
    for (const std::string &mac : target.files) {
        for (const std::string &link : tagLinkPaths(mac, mapping.mounts, mapping.links, jl::path::kNative)) {
            const metadb_handle_ptr handle = db->handle_create(link.c_str(), 0);
            metadb_info_container::ptr info;
            if (!handle.is_valid() || !handle->get_async_info_ref(info)) continue;
            if (seen.insert(handle.get_ptr()).second) handles.add_item(handle);
        }
    }
    // The canonical form of each known file, on a volume form the
    // playlists already use (Swap's rule: never the plain file:// form,
    // which would add duplicate metadb entries).
    const auto convertStart = std::chrono::steady_clock::now();
    for (const std::string &mac : target.files) {
        if (std::chrono::steady_clock::now() - convertStart > kConvertBudget) {
            logInfo("tag-apply: the re-read's path conversions took too long; files in no playlist may show old tags "
                    "until Reload info");
            break;
        }
        pfc::string8 canonical;
        try {
            filesystem::g_get_canonical_path(("file://" + mac).c_str(), canonical);
        } catch (...) {
            continue;
        }
        if (canonical.is_empty() || !hasVolumeForm(forms, canonical.c_str(), jl::path::kNative)) continue;
        const metadb_handle_ptr handle = db->handle_create(canonical.c_str(), 0);
        if (handle.is_valid() && seen.insert(handle.get_ptr()).second) handles.add_item(handle);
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

// By value: a block copies a captured string, but captures a reference
// parameter as a reference, and the caller's RunningWrite is gone by then.
void deleteFilesLater(std::string stem, std::string choicesPath) {
    const std::string dir = actionsOutputDirectory();
    dispatch_async(flowQueue(), ^{
        if (!stem.empty()) deleteRunFiles(dir, stem);
        if (!choicesPath.empty()) ::unlink(choicesPath.c_str());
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
            actionsErrorStore().clear(w->id);
            actionsErrorStore().clear(outcome.reply.id);
        }
        if (!end.rootTooltip.empty() && !w->id.empty()) {
            actionsSetRootTooltip(w->id, end.rootTooltip, baselineOf(w->id));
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
    if (w->lane != 0) actionsReleaseLane(w->lane);
    deleteFilesLater(w->stem, w->choicesPath);
    if (outcome.notStarted.empty() && end.refreshStatus) serviceRefreshAfterCommand();
    std::function<bool(const TagWriteOutcome &)> done = std::move(w->done);
    const bool seen = done && done(outcome);
    if (!seen && !end.unseenTooltip.empty() && !w->id.empty()) {
        actionsSetRootTooltip(w->id, end.unseenTooltip, baselineOf(w->id));
    }
}

TagWriteOutcome outcomeFor(TagWriteForm form, const EnvelopeResult &envelope, const std::string &label) {
    TagWriteOutcome o;
    o.envelope = envelope;
    o.end = tagWriteEnd(form, envelope, label);
    if (envelope.outcome == CliOutcome::Ok) o.reply = parseTagApplyReply(envelope.data);
    return o;
}

// Main thread: the write `serial` ended; takes it out of the state.
void ownWriteEnded(uint64_t serial, const TagWriteOutcome &outcome) {
    FlowState &f = flow();
    if (!f.write || f.write->serial != serial) return;
    std::unique_ptr<RunningWrite> w = std::move(f.write);
    writeEnded(std::move(w), outcome);
}

void armStuckTimer(uint64_t serial) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kTagWriteDeadlineMs * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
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
    activityHub().deadline(key, kTagWriteDeadlineMs, tagWriteDeadlineResult());
}

// --- the host ---

std::string startWrite(const TagWriteJob &job, std::function<bool(const TagWriteOutcome &)> done) {
    FlowState &f = flow();
    if (f.stopped) return "Intake is not running.";
    const std::string why = actionsWhyNotStartable();
    if (!why.empty()) return tagLaneBusyLine(why);
    if (f.write) return tagLaneBusyLine("a tag write is running");
    CliConfig config;
    if (!serviceMutationConfig(config)) return tagLaneBusyLine("intake is not running or has no CLI path");
    const uint64_t lane = actionsAcquireTagWriteLane();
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
    const std::string dir = actionsOutputDirectory();
    w->stem = uniqueRunStem(dir, std::chrono::system_clock::now(), kTagWriteRunPrefix);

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
    handlers.spawned = [serial](std::int64_t pid, bool written, const std::string &error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            FlowState &st = flow();
            if (st.write && st.write->serial == serial) st.write->pid = pid;
            if (!written) logError("tag-apply: the run file could not be completed (pid " + std::to_string(pid) +
                                   "): " + error);
        });
    };
    handlers.report = [form] {
        const std::string line = tagWriteReportLine(form);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!flow().stopped) logInfo(line);
        });
    };
    handlers.done = [serial, form, label](CliResult &&result) {
        logCliResult(result);
        auto outcome = std::make_shared<TagWriteOutcome>(outcomeFor(form, result.envelope, label));
        dispatch_async(dispatch_get_main_queue(), ^{
            ownWriteEnded(serial, *outcome);
        });
    };

    beginEntry(*w);
    armStuckTimer(serial);
    logInfo("tag-apply: " + std::string(tagWriteFormWord(job.form)) + " on " + job.label + " (run file " + w->stem +
            ".run)");
    f.write = std::move(w);
    auto sharedConfig = std::make_shared<const CliConfig>(std::move(config));
    auto sharedRequest = std::make_shared<const CliRequest>(job.request);
    auto sharedSpec = std::make_shared<const TagWriteRunSpec>(spec);
    auto sharedHandlers = std::make_shared<TagWriteRunHandlers>(std::move(handlers));
    dispatch_async(flowQueue(), ^{
        std::string refusal;
        if (startTagWriteRun(actionsRunner(), cliHostOnMac(), runFilesOnDisk(), *sharedConfig, *sharedRequest,
                             *sharedSpec, laneOn(flowQueue()), *sharedHandlers, refusal)) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            TagWriteOutcome o;
            o.notStarted = refusal.empty() ? std::string("the call could not start") : refusal;
            ownWriteEnded(serial, o);
        });
    });
    return std::string();
}

bool playingInWriteSet(const TagWriteJob &job) {
    // A write that can't start is refused before it would stop playback.
    if (!actionsWhyNotStartable().empty()) return false;
    metadb_handle_ptr playing;
    if (!playback_control::get()->get_now_playing(playing) || !playing.is_valid()) return false;
    const std::shared_ptr<const IntakeView> view = providerCurrentView();
    if (!view) return false;
    const TagRereadTarget target =
        tagRereadTarget(job.releaseDir, job.writePaths, job.writePaths.empty(), viewKey(view), jl::path::kNative);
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
        if (flow().stopped || !serviceMutationConfig(config)) {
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
    host.outputDirectory = actionsOutputDirectory();
    host.startWrite = startWrite;
    host.playing = playingInWriteSet;
    host.stopPlayback = [] { playback_control::get()->stop(); };
    host.rootError = [](const std::string &id, const std::string &text) {
        actionsSetRootTooltip(id, text, baselineOf(id));
    };
    return host;
}

TagSessionServices sessionServices() {
    TagSessionServices s;
    s.executor = intakeExecutor();
    s.lane = s.executor->makeLane("intake tags", jl::Priority::UserInitiated);
    s.reads = std::make_shared<ProcessRunner>();
    s.lookups = std::make_shared<ProcessRunner>();
    s.cli = cliHostOnMac();
    s.now = [clock = intakeClock()] { return std::chrono::duration<double>(clock->awake()).count(); };
    s.choices.write = writeTagChoicesFile;
    s.choices.remove = [](const std::string &path) { ::unlink(path.c_str()); };
    s.choices.processId = static_cast<std::uint64_t>(getpid());
    s.makeWindow = [executor = s.executor, now = s.now] { return makeTagReviewWindow(executor, now); };
    return s;
}

void watchAdopted(RunningWrite &w, const RunFile &file) {
    const uint64_t serial = w.serial;
    const std::string dir = actionsOutputDirectory();
    const std::string stem = w.stem;
    const TagWriteForm form = w.form;
    const std::string label = w.label;
    w.watch = watchExitOnMac()(file.pid, file.start, laneOn(flowQueue()),
                               [serial, dir, stem, form, label]() {
        std::string text, error;
        if (!readRunOutput(dir, runOutputName(stem), text, error)) text.clear();
        auto outcome = std::make_shared<TagWriteOutcome>(outcomeFor(form, parseDetachedOutput(text, error), label));
        dispatch_async(dispatch_get_main_queue(), ^{
            ownWriteEnded(serial, *outcome);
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
            releaseDirForCli(entry.folder, mapping, incomeGuardFolders(serviceActionInfo().incomeFolders, mapping));
        if (dir.status != ReleaseDirStatus::Ok) {
            logInfo("find-intake-record: " + entry.folder + ": " + dir.why);
            return "not run: " + dir.why;
        }
        target.releaseDir = dir.dir;
        target.label = lastComponent(entry.folder);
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
    w->lane = actionsAcquireTagWriteLane();
    if (w->lane == 0) logDebug("tag-apply: the lane was busy while adopting " + run.stem);
    logInfo("tag-apply: adopted a tag write from an earlier session: pid " + std::to_string(run.file.pid) + ", " +
            w->label + " (run file " + run.stem + ".run); intake commands wait until it ends");
    beginEntry(*w);
    armStuckTimer(w->serial);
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
    writeEnded(std::move(w), outcomeFor(run.file.tagForm, envelope, run.file.label));
}

int tagFlowStuckPid() {
    const FlowState &f = flow();
    return f.write && f.write->stuck ? int(f.write->pid) : 0;
}

void tagFlowViewPublished(std::shared_ptr<const IntakeView> view) {
    if (!view) return;
    dispatch_async(dispatch_get_main_queue(), ^{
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

void tagFlowInit(std::string outputDirectory) {
    if (outputDirectory.empty()) return;
    dispatch_async(flowQueue(), ^{
        const size_t n = sweepTagChoicesFiles(outputDirectory);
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

} // namespace intake
