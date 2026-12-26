//
//  IntakeTagSession.cpp
//  foo_jl_intake
//

#include "intake/IntakeTagSession.h"

#include <algorithm>
#include <utility>

#include "common/Path.h"
#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

namespace {

// One choices file name per process (tagchoices-<serial>.json).
std::atomic<std::uint64_t> g_choicesSerial{0};

const char *filesFromWord(TagFilesFrom f) {
    switch (f) {
        case TagFilesFrom::Income: return "income";
        case TagFilesFrom::Library: return "library";
        case TagFilesFrom::Unknown: return "";
    }
    return "";
}

bool isTagsCall(TagCall call) {
    return call == TagCall::OfflineRead || call == TagCall::Lookup || call == TagCall::FolderRead ||
           call == TagCall::AudioLookup;
}

const char *const kReopenTitle = "Reopen the comparison";

constexpr unsigned kDryRunBlocks = kTagControlApply | kTagControlPreview | kTagControlAllBetter | kTagControlClear |
                                   kTagControlUndo | kTagControlFinish;
constexpr unsigned kReadBlocks = kDryRunBlocks | kTagControlReadAgain | kTagControlSwitchRelease;
constexpr unsigned kLookupBlocks = kTagControlAllBetter | kTagControlSwitchRelease;

} // namespace

TagWriteOutcome tagWriteOutcome(TagWriteForm form, const EnvelopeResult &envelope, const std::string &label) {
    TagWriteOutcome o;
    o.envelope = envelope;
    o.end = tagWriteEnd(form, envelope, label);
    if (envelope.outcome == CliOutcome::Ok) o.reply = parseTagApplyReply(envelope.data);
    return o;
}

std::shared_ptr<TagSession> TagSession::create(TagSessionServices services, TagSessionHost host) {
    std::shared_ptr<TagSession> session(new TagSession(std::move(services), std::move(host)));
    const std::weak_ptr<TagSession> weak = session;
    TagWindowEvents &events = session->window_->events;
    events.request = [weak](TagRequest request) {
        if (const auto self = weak.lock()) self->request(request);
    };
    events.undo = [weak](const std::string &undoId) {
        if (const auto self = weak.lock()) self->startWrite(TagCall::Undo, undoId);
    };
    events.switchSource = [weak](TagSource source, const std::string &releaseId) {
        if (const auto self = weak.lock()) self->switchSource(source, releaseId);
    };
    events.closed = [weak] {
        if (const auto self = weak.lock()) self->windowClosed();
    };
    return session;
}

TagSession::TagSession(TagSessionServices services, TagSessionHost host)
    : services_(std::move(services)), host_(std::move(host)), window_(services_.makeWindow()) {}

bool TagSession::busy() const {
    return !closed_ && (writeRunning_ || !running_.empty() || window_->model().hasUnappliedPicks());
}

bool TagSession::shows(const TagSessionTarget &target) const {
    if (!target.id.empty()) return target.id == target_.id || target.id == addr_.id;
    return !target.releaseDir.empty() && (target.releaseDir == target_.releaseDir || target.releaseDir == addr_.releaseDir);
}

TagFilesFrom TagSession::filesFrom() const {
    return window_->hasRelease() ? window_->model().release().filesFrom : TagFilesFrom::Unknown;
}

// --- opening ---

void TagSession::open(const TagSessionTarget &target) {
    target_ = target;
    addr_ = TagAddress();
    addr_.id = target.id;
    addr_.releaseDir = target.releaseDir;
    const std::string &title = target.label.empty() ? target.releaseDir : target.label;
    window_->setPlaceholderTitle((target.id.empty()  ? "Find intake record: "
                                  : target.library ? "Edit library tags: "
                                                   : "Review tags: ") +
                                 title);
    if (!target.status.empty()) flowStatus_ = target.status;
    if (!keepsWindowHidden) window_->bringToFront();
    startRead(target.id.empty() ? TagCall::FolderRead : TagCall::OfflineRead);
}

// --- calls ---

TagCallParams TagSession::callParams() const {
    TagCallParams p;
    p.mbRelease = mbChosen_;
    p.discogsRelease = discogsChosen_;
    p.filesFrom = filesFromWord(filesFrom());
    if (host_.incomeFolders) p.incomeFolders = host_.incomeFolders();
    return p;
}

std::string TagSession::choicesName() {
    return tagChoicesFileName(++g_choicesSerial + services_.choices.processId * 1000000);
}

// `choices`: Preview's choices file; deleted when the call ends, or at
// once when it doesn't start.
void TagSession::startRead(TagCall call, const std::string &choices) {
    auto refuse = [&](const std::string &line) {
        if (!choices.empty()) services_.choices.remove(choices);
        // A re-read that E_BAD_STATUS waits for isn't coming.
        pendingBadStatus_ = PendingBadStatus();
        showLine(line, true);
        updateBlocks();
    };
    if (closed_) {
        if (!choices.empty()) services_.choices.remove(choices);
        return;
    }
    const bool offlineRead = call == TagCall::OfflineRead || call == TagCall::FolderRead;
    if (offlineRead) {
        rereadOwed_ = false;
        lookupOwed_ = false;
    }
    CliConfig config;
    std::string why;
    if (!host_.config || !host_.config(config, why)) {
        refuse("Intake can't run a command now: " + (why.empty() ? std::string("no CLI configured") : why));
        return;
    }
    TagCallParams params = callParams();
    params.choicesFile = choices;
    if (call == TagCall::AllBetter && params.filesFrom.empty()) {
        refuse("Intake named no files to write; read the album again first.");
        return;
    }
    const CliRequest request = tagRequest(call, addr_, params);
    if (offlineRead) dropFileReads();
    if (call == TagCall::Lookup || call == TagCall::AudioLookup) lookupDone_ = false;
    ProcessLimits limits = tagCallLimits(request, readLimits);
    limits.budgetSeconds = readBudgetSeconds;
    RunningRead run;
    run.serial = ++serial_;
    run.call = call;
    run.start = services_.now();
    run.sent = filesFrom();
    run.file = choices;
    const std::uint64_t serial = run.serial;
    const std::shared_ptr<std::atomic<bool>> dropped = run.dropped;
    const bool listed = !addr_.id.empty() && host_.idListed && host_.idListed(addr_.id);
    if (tagReportSeconds(request, listed) > 0 && reportSeconds > 0) {
        run.report = services_.executor->after(
            std::chrono::duration_cast<Millis>(std::chrono::duration<double>(reportSeconds)),
            [weak = weak_from_this(), serial] {
                if (const auto self = weak.lock()) self->readPassedReport(serial);
            });
    }
    running_.push_back(std::move(run));
    requests_.push_back(request);
    updateProgress();
    updateBlocks();

    const TagReleaseRef ref{addr_.byAudio && call != TagCall::AudioLookup ? std::string() : addr_.id,
                            request.releaseDir.empty() ? addr_.releaseDir : request.releaseDir};
    // The session is locked on the main thread only, so that it ends there:
    // it owns the window.
    struct Start {
        std::shared_ptr<ProcessService> processes;
        std::shared_ptr<Lane> lane;
        std::shared_ptr<Executor> executor;
        CliHost cli;
        CliConfig config;
        CliRequest request;
        CliRunOptions options;
    };
    auto start = std::make_shared<Start>(Start{tagCallOnLookupRunner(call) ? services_.lookups : services_.reads,
                                               services_.lane, services_.executor, services_.cli, std::move(config),
                                               request, {}});
    start->options.limits = limits;
    services_.lane->post([weak = weak_from_this(), start, dropped, serial, call, ref] {
        if (dropped->load()) return;
        std::string refusal;
        const bool started = startCliCommand(
            *start->processes, start->cli, start->config, start->request, start->options, start->lane, nullptr,
            [weak, main = start->executor, serial, call, ref](CliResult &&result) {
                auto reply = std::make_shared<ReadReply>();
                reply->result = std::move(result);
                if (reply->result.envelope.outcome == CliOutcome::Ok) {
                    if (isTagsCall(call)) reply->tags = parseTagsReply(reply->result.envelope.data, ref);
                    else reply->apply = parseTagApplyReply(reply->result.envelope.data);
                }
                main->postMain([weak, serial, reply] {
                    if (const auto self = weak.lock()) self->readEnded(serial, *reply);
                });
            },
            &refusal);
        if (!started) {
            start->executor->postMain([weak, serial, refusal] {
                if (const auto self = weak.lock()) self->readRefused(serial, refusal);
            });
        }
    });
}

std::vector<TagSession::RunningRead>::iterator TagSession::findRunning(std::uint64_t serial) {
    return std::find_if(running_.begin(), running_.end(), [serial](const RunningRead &r) { return r.serial == serial; });
}

void TagSession::readPassedReport(std::uint64_t serial) {
    auto it = findRunning(serial);
    if (it == running_.end()) return;
    it->slow = true;
    updateProgress();
}

void TagSession::readRefused(std::uint64_t serial, const std::string &why) {
    auto it = findRunning(serial);
    if (it == running_.end()) return;
    const TagCall call = it->call;
    if (!it->file.empty()) services_.choices.remove(it->file);
    running_.erase(it);
    if (call == TagCall::Lookup || call == TagCall::AudioLookup) lookupDone_ = true;
    if (call == TagCall::OfflineRead || call == TagCall::FolderRead) pendingBadStatus_ = PendingBadStatus();
    logError("tags: not started (" + why + ")");
    updateProgress();
    updateBlocks();
    showLine("Intake could not start the call: " + why, true);
    rereadIfOwed();
}

void TagSession::readEnded(std::uint64_t serial, const ReadReply &reply) {
    logCliResult(reply.result);
    auto it = findRunning(serial);
    if (it == running_.end()) {
        logDebug("tags: a late result was dropped (stopped or closed)");
        return;
    }
    const RunningRead run = std::move(*it);
    running_.erase(it);
    if (!run.file.empty()) services_.choices.remove(run.file);
    const TagCall call = run.call;
    if (call == TagCall::Lookup || call == TagCall::AudioLookup) lookupDone_ = true;
    const EnvelopeResult &envelope = reply.result.envelope;
    if (envelope.outcome == CliOutcome::Ok) {
        if (isTagsCall(call)) {
            if (!reply.tags.ok) {
                if (call == TagCall::OfflineRead) pendingBadStatus_ = PendingBadStatus();
                showLine("Intake's reply could not be read: " + reply.tags.error, true);
            } else {
                takeRelease(reply.tags.release, call);
            }
        } else if (!reply.apply.ok) {
            showLine("Intake's reply could not be read: " + reply.apply.error, true);
        } else if (call == TagCall::Preview) {
            window_->showPreview(reply.apply);
        } else if (call == TagCall::AllBetter) {
            tookAllBetter(reply.apply);
        }
    } else {
        readFailed(run, envelope);
    }
    updateProgress();
    updateBlocks();
    rereadIfOwed();
}

void TagSession::readFailed(const RunningRead &run, const EnvelopeResult &envelope) {
    const TagCall call = run.call;
    if ((call == TagCall::OfflineRead || call == TagCall::FolderRead) && pendingBadStatus_.active) {
        // The re-read after E_BAD_STATUS failed: placing, or another error.
        const PendingBadStatus pending = pendingBadStatus_;
        pendingBadStatus_ = PendingBadStatus();
        showBadStatus(tagBadStatusPlan(pending.call, pending.sent, pending.original, envelope, nullptr), pending.call);
        return;
    }
    // A read in a window opened by Look up by audio is a full one: its
    // timeout is the lookup's ("did not answer"), with no lookup after it.
    const TagCall planCall = addr_.byAudio && call == TagCall::OfflineRead ? TagCall::Lookup : call;
    const TagErrorPlan plan = tagErrorPlan(planCall, TagWriteForm::Store, envelope, target_.library && !addr_.id.empty());
    if (plan.line.empty()) return;  // cancelled: dropped
    if (plan.decideByReread) {
        pendingBadStatus_.active = true;
        pendingBadStatus_.call = call;
        pendingBadStatus_.sent = run.sent;
        pendingBadStatus_.original = envelope;
        startRead(TagCall::OfflineRead);
        return;
    }
    if (plan.placing) placing_ = true;
    showPlan(plan);
    if (plan.startLookup) startLookup();
}

void TagSession::startLookup() {
    if (closed_ || addr_.byAudio) return;
    for (const RunningRead &r : running_) {
        if (r.call == TagCall::Lookup || r.call == TagCall::AudioLookup) return;
    }
    startRead(TagCall::Lookup);
}

void TagSession::takeRelease(TagRelease release, TagCall call) {
    if (call == TagCall::AudioLookup) {
        // Found by its audio: the journal still names the folder's old
        // path, so every call goes by this folder, without --offline, until
        // a write exits 0.
        addr_.byAudio = true;
        window_->setHeaderNote(kTagByAudioNote);
    }
    if (!release.id.empty()) addr_.id = release.id;
    const bool folderCall = call == TagCall::FolderRead || call == TagCall::AudioLookup;
    if (!release.releaseDir.empty() && !addr_.byAudio && !folderCall) addr_.releaseDir = release.releaseDir;
    const bool offlineRead = call == TagCall::OfflineRead || call == TagCall::FolderRead;
    const std::string status = release.status;
    if (!window_->hasRelease()) {
        window_->open(std::move(release));
    } else {
        // Placed since the last reply: the picks were made against the
        // download files, so every unapplied one is marked.
        const bool placed = window_->model().release().filesFrom == TagFilesFrom::Income &&
                            release.filesFrom == TagFilesFrom::Library;
        window_->merge(std::move(release), placed ? TagReviewModel::MergeKind::Reopen : TagReviewModel::MergeKind::Reread);
    }
    if (!status.empty()) {
        flowStatus_ = status;
        window_->setLiveStatus(status);
    }
    statusBlock_ = tagApplyBlockedByStatus(status);
    placing_ = false;
    if (offlineRead && reopening_) {
        reopening_ = false;
        reopenOwed_ = false;
    }
    // Not true any more. A window that still waits keeps it for its button.
    if (placingShown_ && !waitsForARead()) clearNotice();
    if (offlineRead && pendingBadStatus_.active) {
        const PendingBadStatus pending = pendingBadStatus_;
        pendingBadStatus_ = PendingBadStatus();
        EnvelopeResult rereadOk;
        rereadOk.outcome = CliOutcome::Ok;
        showBadStatus(tagBadStatusPlan(pending.call, pending.sent, pending.original, rereadOk,
                                       &window_->model().release()),
                      pending.call);
    }
    // The lookup follows every offline read (a full read needs none:
    // startLookup skips it in a window opened by Look up by audio).
    if (offlineRead) startLookup();
    if (addr_.byAudio && call != TagCall::Lookup) lookupDone_ = true;
}

void TagSession::tookAllBetter(const TagApplyReply &reply) {
    const TagAllBetterResult r = window_->model().applyAllBetter(reply);
    window_->modelChanged();
    TagErrorPlan plan;
    plan.error = false;
    plan.line = tagAllBetterLine(r);
    for (const TagApplyRow &row : r.listed) {
        const std::string where = row.pathNull || row.path.empty() ? std::string("the album") : row.path;
        plan.lines.push_back(row.field + " on " + where + ": " + tagSkippedText(row.reason));
    }
    showPlan(plan);
}

// --- lines ---

// Apply is off until a read shows another status, or Reopen has read again.
bool TagSession::waitsForARead() const {
    return reopenOwed_ || placing_ || !statusBlock_.empty();
}

// While Apply waits for a read, a line with no button of its own gets
// Reopen the comparison: it may have taken the place of the line that had
// it (Stopped, a lookup's error, another album asked for).
void TagSession::present(TagNotice notice, bool placing) {
    if (waitsForARead() && notice.buttonRequest == TagRequest::None) {
        notice.buttonTitle = kReopenTitle;
        notice.buttonRequest = TagRequest::Reopen;
    }
    placingShown_ = placing;
    window_->showNotice(std::move(notice));
}

void TagSession::clearNotice() {
    placingShown_ = false;
    window_->showNotice(std::nullopt);
}

void TagSession::showLine(const std::string &line, bool error) {
    TagNotice n;
    n.error = error;
    n.text = line;
    present(std::move(n), false);
}

void TagSession::showPlan(const TagErrorPlan &plan) {
    TagNotice n;
    n.error = plan.error;
    n.text = plan.line;
    n.detail = plan.detail;
    n.lines = plan.lines;
    if (plan.button == TagNoticeButton::Reopen) {
        n.buttonTitle = kReopenTitle;
        n.buttonRequest = TagRequest::Reopen;
    } else if (plan.button == TagNoticeButton::LookUpByAudio) {
        n.buttonTitle = "Look up by audio";
        n.buttonRequest = TagRequest::LookUpByAudio;
    }
    present(std::move(n), plan.placing);
}

void TagSession::showBadStatus(const TagBadStatusPlan &p, TagCall call) {
    if (p.applyBlocked) placing_ = true;
    if (p.reopenFirst) reopenOwed_ = true;
    TagErrorPlan plan;
    plan.line = p.line;
    plan.detail = p.detail;
    plan.button = p.button;
    plan.placing = p.applyBlocked;
    showPlan(plan);
    if (p.rootTooltip && tagCallIsWrite(call) && host_.rootError && !addr_.id.empty()) {
        host_.rootError(addr_.id, "tag-apply: " + p.line);
    }
    updateBlocks();
}

void TagSession::updateProgress() {
    if (closed_) return;
    if (writeRunning_) {
        window_->showProgress(tagProgressActivity(writeCall_, filesFrom()), tagProgressDetail(writeCall_, filesFrom()),
                              writeStart_, false);
        window_->setProgressNote({});
        return;
    }
    if (running_.empty()) {
        window_->hideProgress();
        return;
    }
    const RunningRead &r = running_.back();
    window_->showProgress(tagProgressActivity(r.call, filesFrom()), {}, r.start, tagCallOnLookupRunner(r.call));
    const bool slow = std::any_of(running_.begin(), running_.end(), [](const RunningRead &x) { return x.slow; });
    window_->setProgressNote(slow ? kTagSlowReadNote : "");
}

// Every block from the session's state, the most telling one set last (its
// reason is the tooltip).
void TagSession::updateBlocks() {
    if (closed_) return;
    window_->unblock(kTagControlAll);
    if (!lookupDone_) window_->block(kLookupBlocks, "Waiting for the MusicBrainz and Discogs lookup");
    if (!statusBlock_.empty()) window_->block(kTagControlApply, statusBlock_);
    if (placing_) window_->block(kTagControlApply, "Intake is placing this album now; read it again later");
    if (reopenOwed_) {
        window_->block(kTagControlApply | kTagControlPreview | kTagControlAllBetter,
                       "This album was placed: reopen the comparison first");
    }
    for (const RunningRead &r : running_) {
        if (r.call == TagCall::Preview || r.call == TagCall::AllBetter) {
            window_->block(kDryRunBlocks, "Waiting for intake's answer");
        } else if (r.call == TagCall::OfflineRead || r.call == TagCall::FolderRead ||
                   r.call == TagCall::AudioLookup) {
            window_->block(kReadBlocks, "Reading the files");
        }
    }
    if (pendingBadStatus_.active) window_->block(kReadBlocks, "Reading the files");
    if (writeRunning_) window_->block(kTagControlAll, "A tag write is running");
}

// --- writes ---

std::vector<std::string> TagSession::trackPaths() const {
    std::vector<std::string> out;
    if (!window_->hasRelease()) return out;
    for (const TagTrack &t : window_->model().release().tracks) out.push_back(t.path);
    return out;
}

std::vector<std::string> TagSession::pickedPaths() const {
    std::vector<std::string> out;
    for (const auto &entry : window_->model().picks()) {
        if (entry.second.applied) continue;
        if (entry.first.first.empty()) return trackPaths();  // an album pick touches every file
        if (std::find(out.begin(), out.end(), entry.first.first) == out.end()) out.push_back(entry.first.first);
    }
    return out;
}

void TagSession::startWrite(TagCall call, const std::string &undoId) {
    if (closed_ || writeRunning_ || !window_->hasRelease()) return;
    const TagRelease &release = window_->model().release();
    if (call == TagCall::Apply && !flowStatus_.empty() && !release.status.empty() && flowStatus_ != release.status) {
        showLine(kTagStatusMovedNote, false);
        startRead(TagCall::OfflineRead);
        return;
    }
    TagCallParams params = callParams();
    params.undoId = undoId;
    params.rememberArtist = call == TagCall::Apply && window_->rememberArtist();
    std::string choicesJson;
    if (call == TagCall::Apply) {
        const TagChoicesFile file = window_->model().choicesFile();
        if (!file.ok) {
            showLine("The picks could not be sent: " + file.error, true);
            return;
        }
        choicesJson = file.json;
    }
    TagWriteJob job;
    job.call = call;
    job.form = tagWriteFormFor(call, release.filesFrom);
    job.id = addr_.id;
    job.releaseDir = addr_.releaseDir.empty() ? release.releaseDir : addr_.releaseDir;
    job.label = target_.label.empty() ? tagReleaseTitle(release) : target_.label;
    job.trackPaths = trackPaths();
    job.writePaths = call == TagCall::Apply ? pickedPaths() : job.trackPaths;
    if (tagFormIsLibrary(job.form) && host_.playing && host_.playing(job)) {
        const TagPrompt prompt{"Stop playback and write tags?", "The playing track is one of the files this changes.", {},
                               {"Stop and write", "Cancel"}};
        window_->ask(prompt, [weak = weak_from_this(), job, params, choicesJson](int chosen) {
            const auto self = weak.lock();
            if (chosen != 0 || !self) return;
            if (self->host_.stopPlayback) self->host_.stopPlayback();
            self->runWrite(job, params, choicesJson);
        });
        return;
    }
    runWrite(std::move(job), std::move(params), choicesJson);
}

void TagSession::runWrite(TagWriteJob job, TagCallParams params, const std::string &json) {
    if (closed_ || writeRunning_) return;
    if (job.call == TagCall::Apply) {
        const std::string name = choicesName();
        std::string error;
        if (!services_.choices.write(host_.outputDirectory, name, json, error)) {
            showLine("The picks could not be written to a file: " + error, true);
            return;
        }
        job.choicesPath = params.choicesFile = path::join(host_.outputDirectory, name, services_.cli.style);
    }
    job.request = tagRequest(job.call, addr_, params);
    requests_.push_back(job.request);
    const TagFilesFrom sent = filesFrom();
    const TagCall call = job.call;
    const TagWriteForm form = job.form;
    const std::string refusal =
        !host_.startWrite
            ? std::string("no host")
            : host_.startWrite(job, [weak = weak_from_this(), call, form, sent](const TagWriteOutcome &outcome) {
                  const auto self = weak.lock();
                  if (!self || self->closed_) return false;
                  self->writeEnded(outcome, call, form, sent);
                  return true;
              });
    if (!refusal.empty()) {
        if (!job.choicesPath.empty()) services_.choices.remove(job.choicesPath);
        showLine(refusal, true);
        return;
    }
    writeRunning_ = true;
    window_->setRunningWrite(call == TagCall::Apply ? TagRunningWrite::Apply : TagRunningWrite::Other);
    writeCall_ = call;
    writeForm_ = form;
    writeStart_ = services_.now();
    // What reads the files now began before the write and would answer with
    // what was there then, after the re-read that shows the write.
    for (const RunningRead &r : running_) {
        if (r.call == TagCall::Lookup) lookupOwed_ = true;
        else if (isTagsCall(r.call)) rereadOwed_ = true;
    }
    dropFileReads();
    clearNotice();
    updateProgress();
    updateBlocks();
}

void TagSession::writeEnded(const TagWriteOutcome &outcome, TagCall call, TagWriteForm form, TagFilesFrom sent) {
    if (closed_) return;
    writeRunning_ = false;
    window_->setRunningWrite(TagRunningWrite::None);
    if (!outcome.notStarted.empty()) {
        showLine("Intake could not start the call: " + outcome.notStarted, true);
        updateProgress();
        updateBlocks();
        readAfterWrite();
        return;
    }
    const EnvelopeResult envelope = tagWriteEnvelope(outcome.envelope);
    if (envelope.outcome == CliOutcome::Ok) {
        if (call == TagCall::Apply) window_->model().markApplied(outcome.reply);
        if (outcome.end.firstWriteDone && addr_.byAudio) {
            addr_.byAudio = false;
            window_->setHeaderNote({});
        }
        if (!outcome.reply.id.empty()) addr_.id = outcome.reply.id;
        if (!outcome.reply.releaseDir.empty() && !addr_.byAudio) addr_.releaseDir = outcome.reply.releaseDir;
        window_->modelChanged();
        showPlan(tagAppliedPlan(form, outcome.reply));
        updateProgress();
        updateBlocks();
        if (outcome.end.rereadTags) startRead(TagCall::OfflineRead);
        readAfterWrite();
        return;
    }
    const TagErrorPlan plan = tagErrorPlan(call, form, envelope, target_.library && !addr_.id.empty());
    updateProgress();
    if (plan.decideByReread) {
        pendingBadStatus_.active = true;
        pendingBadStatus_.call = call;
        pendingBadStatus_.sent = sent;
        pendingBadStatus_.original = envelope;
        updateBlocks();
        startRead(TagCall::OfflineRead);
        return;
    }
    if (!plan.line.empty()) showPlan(plan);
    updateBlocks();
    if (plan.reread) startRead(TagCall::OfflineRead);
    readAfterWrite();
}

// The reads the write dropped, where its own re-read didn't replace them
// (E_LOCKED, a write that never started).
void TagSession::readAfterWrite() {
    const bool lookup = lookupOwed_;
    lookupOwed_ = false;
    if (rereadOwed_) rereadIfOwed();
    else if (lookup) startRead(TagCall::Lookup);
}

// --- the flow ---

void TagSession::statusChanged(const std::string &status) {
    if (closed_ || status.empty()) return;
    flowStatus_ = status;
    window_->setLiveStatus(status);
    const std::string why = tagApplyBlockedByStatus(status);
    if (!why.empty()) {
        // What a lookup read before this must not lift the block.
        if (statusBlock_.empty()) stopLookups();
        statusBlock_ = why;
        rereadOwed_ = false;
        updateProgress();
    } else if (placing_ || !statusBlock_.empty()) {
        rereadOwed_ = true;  // its reply lifts the block, and says which files Apply is about
    }
    updateBlocks();
    rereadIfOwed();
}

// The status left the ones tag-apply refuses: read again, after the write
// or the read that runs now (an offline read replaces a lookup).
void TagSession::rereadIfOwed() {
    if (!rereadOwed_ || closed_ || writeRunning_) return;
    for (const RunningRead &r : running_) {
        if (!tagCallOnLookupRunner(r.call)) return;
    }
    startRead(rereadCall());
}

// Find intake record's window before its first reply: by its folder still.
TagCall TagSession::rereadCall() const {
    return window_->hasRelease() || !addr_.id.empty() ? TagCall::OfflineRead : TagCall::FolderRead;
}

void TagSession::anotherAlbumAsked() {
    if (closed_) return;
    showLine(kTagAnotherAlbumNote, false);
    if (!keepsWindowHidden) window_->bringToFront();
}

void TagSession::stopLookups() {
    for (const RunningRead &r : running_) {
        if (tagCallOnLookupRunner(r.call)) r.dropped->store(true);
    }
    services_.lookups->cancelReadLane();
    const size_t before = running_.size();
    running_.erase(std::remove_if(running_.begin(), running_.end(),
                                  [](const RunningRead &r) { return tagCallOnLookupRunner(r.call); }),
                   running_.end());
    lookupDone_ = true;
    if (before != running_.size()) logDebug("tags: the lookup was stopped");
}

// Every read of the files that runs now; its reply would be older than the
// read that is about to start.
void TagSession::dropFileReads() {
    stopLookups();
    running_.erase(std::remove_if(running_.begin(), running_.end(),
                                  [](const RunningRead &r) {
                                      if (!isTagsCall(r.call)) return false;
                                      r.dropped->store(true);
                                      return true;
                                  }),
                   running_.end());
}

void TagSession::closeForQuit() {
    // Closing the window ends in onClosed, which drops the flow's reference,
    // the last one: keep this session alive until the lanes are closed.
    const std::shared_ptr<TagSession> keep = shared_from_this();
    pendingBadStatus_ = PendingBadStatus();  // no tooltip at quit
    if (!closed_) window_->closeWithoutAsking();
    services_.reads->closeReadLane();
    services_.lookups->closeReadLane();
}

// --- the window ---

void TagSession::preview() {
    const TagChoicesFile file = window_->model().choicesFile();
    if (!file.ok) {
        showLine("The picks could not be sent: " + file.error, true);
        return;
    }
    const std::string name = choicesName();
    std::string error;
    if (!services_.choices.write(host_.outputDirectory, name, file.json, error)) {
        showLine("The picks could not be written to a file: " + error, true);
        return;
    }
    startRead(TagCall::Preview, path::join(host_.outputDirectory, name, services_.cli.style));
}

void TagSession::request(TagRequest request) {
    if (closed_) return;
    switch (request) {
        case TagRequest::Preview: preview(); return;
        case TagRequest::AllBetter: startRead(TagCall::AllBetter); return;
        case TagRequest::Apply: startWrite(TagCall::Apply); return;
        case TagRequest::Clear: startWrite(TagCall::Clear); return;
        case TagRequest::Finish: startWrite(TagCall::Recover); return;
        case TagRequest::ReadAgain:
        case TagRequest::Reopen:
            clearNotice();
            reopening_ = true;
            startRead(rereadCall());
            return;
        case TagRequest::Stop:
            stopLookups();
            updateProgress();
            updateBlocks();
            showLine(kTagStoppedNote, false);
            return;
        case TagRequest::LookUpByAudio:
            clearNotice();
            startRead(TagCall::AudioLookup);
            return;
        case TagRequest::None: return;
    }
}

void TagSession::switchSource(TagSource source, const std::string &releaseId) {
    if (closed_) return;
    if (source == TagSource::Mb && isMbReleaseId(releaseId)) {
        mbChosen_ = releaseId;
    } else if (source == TagSource::Discogs && isDiscogsReleaseId(releaseId)) {
        discogsChosen_ = releaseId;
    } else {
        return;
    }
    // The lookup alone: the current tags haven't changed, and the CLI's
    // caches may not have the new release yet. In a window opened by Look up
    // by audio it goes by the folder like every call there.
    stopLookups();
    if (!waitsForARead()) clearNotice();
    startRead(TagCall::Lookup);
}

void TagSession::windowClosed() {
    if (closed_) return;
    closed_ = true;
    if (pendingBadStatus_.active && tagCallIsWrite(pendingBadStatus_.call) && host_.rootError && !addr_.id.empty()) {
        // The re-read that would tell what it meant is killed below.
        const std::string text = tagWriteEnd(writeForm_, pendingBadStatus_.original, std::string()).unseenTooltip;
        if (!text.empty()) host_.rootError(addr_.id, text);
    }
    pendingBadStatus_ = PendingBadStatus();
    // Closed for good: what runs is killed, what waits never starts.
    services_.reads->closeReadLane();
    services_.lookups->closeReadLane();
    for (const RunningRead &r : running_) {
        r.dropped->store(true);
        if (!r.file.empty()) services_.choices.remove(r.file);
    }
    running_.clear();
    if (const auto done = std::exchange(onClosed, nullptr)) done(*this);
}

JL_COMPONENT_END
