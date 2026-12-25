//
//  IntakeTagSession.mm
//  foo_jl_intake
//
//  See IntakeTagSession.h.
//

#import "IntakeTagSession.h"

#include "../Core/IntakeTagChoicesFiles.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeTagAddress.h"

#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <memory>

using namespace intake;

namespace {

NSString *NS(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

dispatch_queue_t tagQueue() {
    static dispatch_queue_t queue = [] {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
            DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
        attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_USER_INITIATED, 0);
        return dispatch_queue_create("com.foobar2000.intake.tags", attr);
    }();
    return queue;
}

// One choices file name per process (tagchoices-<serial>.json).
std::atomic<uint64_t> g_choicesSerial{0};

struct RunningRead {
    uint64_t serial = 0;
    TagCall call = TagCall::OfflineRead;
    NSTimeInterval start = 0;
    bool slow = false;                           // past its 60 s report
    TagFilesFrom sent = TagFilesFrom::Unknown;   // the files_from the call stated (dry runs)
    std::string file;                            // Preview: its choices file, deleted when it ends
    // Set by Stop and Close: a call still waiting on the queue never starts
    // (cancelReadLane reaches only the ones already running).
    std::shared_ptr<std::atomic<bool>> dropped = std::make_shared<std::atomic<bool>>(false);
};

// A finished read, parsed on the queue.
struct ReadReply {
    CliResult result;
    TagsParseResult tags;  // tags calls with an Ok envelope
    TagApplyReply apply;   // dry runs with an Ok envelope
};

struct PendingBadStatus {
    bool active = false;
    TagCall call = TagCall::Apply;
    TagFilesFrom sent = TagFilesFrom::Unknown;
    EnvelopeResult original;
};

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

const IntakeTagControls kWriteBlocks = IntakeTagControlAll;
const IntakeTagControls kReadBlocks = IntakeTagControlApply | IntakeTagControlPreview | IntakeTagControlAllBetter |
                                      IntakeTagControlClear | IntakeTagControlUndo | IntakeTagControlFinish |
                                      IntakeTagControlReadAgain | IntakeTagControlSwitchRelease;
const IntakeTagControls kDryRunBlocks = IntakeTagControlApply | IntakeTagControlPreview | IntakeTagControlAllBetter |
                                        IntakeTagControlClear | IntakeTagControlUndo | IntakeTagControlFinish;
const IntakeTagControls kLookupBlocks = IntakeTagControlAllBetter | IntakeTagControlSwitchRelease;

} // namespace

@implementation IntakeTagSession {
    TagSessionHost _host;
    IntakeTagReviewWindow *_window;
    TagSessionTarget _target;
    TagAddress _addr;
    // Shared with the blocks that start calls, so that the session itself is
    // only ever released on the main thread (it owns the window).
    std::shared_ptr<ProcessRunner> _readRunner;    // offline reads and dry runs
    std::shared_ptr<ProcessRunner> _lookupRunner;  // the lookups: Stop cancels this one only
    std::vector<RunningRead> _running;
    uint64_t _serial;
    std::vector<CliRequest> _requests;
    // The releases the user switched to under Other release (--mb and
    // --discogs of every tags call and of Pick all better), "" for none.
    // Never filled from a reply.
    std::string _mbChosen;
    std::string _discogsChosen;
    BOOL _lookupDone;      // the lookup replied or ended since the last one started
    BOOL _closed;
    BOOL _writeRunning;
    TagCall _writeCall;
    TagWriteForm _writeForm;
    NSTimeInterval _writeStart;
    std::string _flowStatus;   // the root's status from the flow's last reload ("" unknown)
    std::string _statusBlock;  // Apply off: the status is one tag-apply refuses
    BOOL _placing;             // Apply off: a read was refused, the album is being placed
    BOOL _rereadOwed;          // read again once no read or write is in the way: the status left those
    BOOL _lookupOwed;          // a write dropped the lookup: run it again when no re-read follows the write
    BOOL _reopenOwed;          // Apply, Preview, Pick all better off: placed since, Reopen has not read it yet
    BOOL _reopening;           // Reopen or Read again asked: the next offline reply settles _reopenOwed
    PendingBadStatus _pendingBadStatus;
    IntakeTagNotice *_notice;         // the one shown
    IntakeTagNotice *_placingNotice;  // the last placing line
}

- (instancetype)initWithHost:(TagSessionHost)host {
    if ((self = [super init])) {
        _host = std::move(host);
        _readRunner = std::make_shared<ProcessRunner>();
        _lookupRunner = std::make_shared<ProcessRunner>();
        _window = [[IntakeTagReviewWindow alloc] init];
        _window.delegate = self;
        _serial = 0;
        _readBudgetSeconds = kTagReadBudgetSeconds;
        _reportSeconds = kTagReportSeconds;
        _lookupDone = YES;
    }
    return self;
}

- (IntakeTagReviewWindow *)window {
    return _window;
}

- (const TagSessionTarget &)target {
    return _target;
}

- (const TagAddress &)address {
    return _addr;
}

- (const std::vector<CliRequest> &)requests {
    return _requests;
}

- (BOOL)readRunning {
    return !_running.empty();
}

- (BOOL)writeRunning {
    return _writeRunning;
}

- (BOOL)closed {
    return _closed;
}

- (BOOL)busy {
    if (_closed) return NO;
    return _writeRunning || !_running.empty() || _window.model->hasUnappliedPicks();
}

- (BOOL)shows:(const TagSessionTarget &)target {
    if (!target.id.empty()) return target.id == _target.id || target.id == _addr.id;
    return !target.releaseDir.empty() && (target.releaseDir == _target.releaseDir || target.releaseDir == _addr.releaseDir);
}

#pragma mark Opening

- (void)open:(const TagSessionTarget &)target {
    _target = target;
    _addr = TagAddress();
    _addr.id = target.id;
    _addr.releaseDir = target.releaseDir;
    NSString *title = NS(target.label.empty() ? target.releaseDir : target.label);
    _window.placeholderTitle = target.id.empty() ? [@"Find intake record: " stringByAppendingString:title]
                               : target.library  ? [@"Edit library tags: " stringByAppendingString:title]
                                                 : [@"Review tags: " stringByAppendingString:title];
    if (!target.status.empty()) _flowStatus = target.status;
    if (!self.keepsWindowHidden) [_window showAndFocus];
    [self startRead:target.id.empty() ? TagCall::FolderRead : TagCall::OfflineRead];
}

#pragma mark Calls

- (TagCallParams)params {
    TagCallParams p;
    p.mbRelease = _mbChosen;
    p.discogsRelease = _discogsChosen;
    p.filesFrom = _window.hasRelease ? filesFromWord(_window.model->release().filesFrom) : "";
    if (_host.incomeFolders) p.incomeFolders = _host.incomeFolders();
    return p;
}

- (NSTimeInterval)now {
    return _window.clock();
}

- (void)startRead:(TagCall)call {
    [self startRead:call choices:std::string()];
}

// `choices`: Preview's choices file; deleted when the call ends, or at
// once when it doesn't start.
- (void)startRead:(TagCall)call choices:(const std::string &)choices {
    auto refuse = [&](const std::string &line) {
        if (!choices.empty()) ::unlink(choices.c_str());
        // A re-read that E_BAD_STATUS waits for isn't coming.
        self->_pendingBadStatus = PendingBadStatus();
        [self showLine:line error:YES];
        [self updateBlocks];
    };
    if (_closed) {
        if (!choices.empty()) ::unlink(choices.c_str());
        return;
    }
    const bool offlineRead = call == TagCall::OfflineRead || call == TagCall::FolderRead;
    if (offlineRead) {
        _rereadOwed = NO;
        _lookupOwed = NO;
    }
    CliConfig config;
    std::string why;
    if (!_host.config || !_host.config(config, why)) {
        refuse("Intake can't run a command now: " + (why.empty() ? std::string("no CLI configured") : why));
        return;
    }
    TagCallParams params = [self params];
    params.choicesFile = choices;
    if (call == TagCall::AllBetter && params.filesFrom.empty()) {
        refuse("Intake named no files to write; read the album again first.");
        return;
    }
    const CliRequest request = tagRequest(call, _addr, params);
    if (offlineRead) [self dropFileReads];
    if (call == TagCall::Lookup || call == TagCall::AudioLookup) _lookupDone = NO;
    ProcessLimits limits = tagCallLimits(request, _readLimits);
    limits.budgetSeconds = _readBudgetSeconds;
    RunningRead run;
    run.serial = ++_serial;
    run.call = call;
    run.start = [self now];
    run.sent = _window.hasRelease ? _window.model->release().filesFrom : TagFilesFrom::Unknown;
    run.file = choices;
    _running.push_back(run);
    _requests.push_back(request);
    [self updateProgress];
    [self updateBlocks];

    const bool listed = !_addr.id.empty() && _host.idListed && _host.idListed(_addr.id);
    if (tagReportSeconds(request, listed) > 0 && _reportSeconds > 0) {
        __weak IntakeTagSession *weakSelf = self;
        const uint64_t serial = run.serial;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(_reportSeconds * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           [weakSelf readPassedReport:serial];
                       });
    }

    const uint64_t serial = run.serial;
    const TagReleaseRef ref{_addr.byAudio && call != TagCall::AudioLookup ? std::string() : _addr.id,
                            request.releaseDir.empty() ? _addr.releaseDir : request.releaseDir};
    const std::shared_ptr<ProcessRunner> runner = tagCallOnLookupRunner(call) ? _lookupRunner : _readRunner;
    const std::shared_ptr<std::atomic<bool>> dropped = run.dropped;
    CliRunOptions options;
    options.limits = limits;
    auto sharedConfig = std::make_shared<const CliConfig>(std::move(config));
    auto sharedRequest = std::make_shared<const CliRequest>(request);
    __weak IntakeTagSession *weakSelf = self;
    dispatch_async(tagQueue(), ^{
        if (dropped->load()) return;
        std::string refusal;
        const bool started = startCliCommand(
            *runner, *sharedConfig, *sharedRequest, options, tagQueue(), nullptr,
            [weakSelf, serial, call, ref](CliResult &&result) {
                auto reply = std::make_shared<ReadReply>();
                reply->result = std::move(result);
                if (reply->result.envelope.outcome == CliOutcome::Ok) {
                    @autoreleasepool {
                        if (isTagsCall(call)) {
                            reply->tags = parseTagsReply(reply->result.envelope.data, ref);
                        } else {
                            reply->apply = parseTagApplyReply(reply->result.envelope.data);
                        }
                    }
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf readEnded:serial reply:*reply];
                });
            },
            &refusal);
        if (!started) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf readRefused:serial why:refusal];
            });
        }
    });
}

- (std::vector<RunningRead>::iterator)findRunning:(uint64_t)serial {
    return std::find_if(_running.begin(), _running.end(), [serial](const RunningRead &r) { return r.serial == serial; });
}

- (void)readPassedReport:(uint64_t)serial {
    auto it = [self findRunning:serial];
    if (it == _running.end()) return;
    it->slow = true;
    [self updateProgress];
}

- (void)readRefused:(uint64_t)serial why:(const std::string &)why {
    auto it = [self findRunning:serial];
    if (it == _running.end()) return;
    const TagCall call = it->call;
    if (!it->file.empty()) ::unlink(it->file.c_str());
    _running.erase(it);
    if (call == TagCall::Lookup || call == TagCall::AudioLookup) _lookupDone = YES;
    if (call == TagCall::OfflineRead || call == TagCall::FolderRead) _pendingBadStatus = PendingBadStatus();
    logError("tags: not started (" + why + ")");
    [self updateProgress];
    [self updateBlocks];
    [self showLine:"Intake could not start the call: " + why error:YES];
    [self rereadIfOwed];
}

- (void)readEnded:(uint64_t)serial reply:(const ReadReply &)reply {
    logCliResult(reply.result);
    auto it = [self findRunning:serial];
    if (it == _running.end()) {
        logDebug("tags: a late result was dropped (stopped or closed)");
        return;
    }
    const RunningRead run = *it;
    _running.erase(it);
    if (!run.file.empty()) ::unlink(run.file.c_str());
    const TagCall call = run.call;
    if (call == TagCall::Lookup || call == TagCall::AudioLookup) _lookupDone = YES;
    const EnvelopeResult &envelope = reply.result.envelope;
    if (envelope.outcome == CliOutcome::Ok) {
        if (isTagsCall(call)) {
            if (!reply.tags.ok) {
                if (call == TagCall::OfflineRead) _pendingBadStatus = PendingBadStatus();
                [self showLine:"Intake's reply could not be read: " + reply.tags.error error:YES];
            } else {
                [self takeRelease:reply.tags.release from:call];
            }
        } else if (!reply.apply.ok) {
            [self showLine:"Intake's reply could not be read: " + reply.apply.error error:YES];
        } else if (call == TagCall::Preview) {
            [_window showPreview:reply.apply];
        } else if (call == TagCall::AllBetter) {
            [self tookAllBetter:reply.apply];
        }
    } else {
        [self readFailed:run envelope:envelope];
    }
    [self updateProgress];
    [self updateBlocks];
    [self rereadIfOwed];
}

- (void)readFailed:(const RunningRead &)run envelope:(const EnvelopeResult &)envelope {
    const TagCall call = run.call;
    if ((call == TagCall::OfflineRead || call == TagCall::FolderRead) && _pendingBadStatus.active) {
        // The re-read after E_BAD_STATUS failed: placing, or another error.
        const PendingBadStatus pending = _pendingBadStatus;
        _pendingBadStatus = PendingBadStatus();
        [self showBadStatus:tagBadStatusPlan(pending.call, pending.sent, pending.original, envelope, nullptr)
                       call:pending.call];
        return;
    }
    // A read in a window opened by Look up by audio is a full one: its
    // timeout is the lookup's ("did not answer"), with no lookup after it.
    const TagCall planCall = _addr.byAudio && call == TagCall::OfflineRead ? TagCall::Lookup : call;
    const TagErrorPlan plan = tagErrorPlan(planCall, TagWriteForm::Store, envelope, _target.library && !_addr.id.empty());
    if (plan.line.empty()) return;  // cancelled: dropped
    if (plan.decideByReread) {
        _pendingBadStatus.active = true;
        _pendingBadStatus.call = call;
        _pendingBadStatus.sent = run.sent;
        _pendingBadStatus.original = envelope;
        [self startRead:TagCall::OfflineRead];
        return;
    }
    if (plan.placing) _placing = YES;
    [self showPlan:plan];
    if (plan.startLookup) [self startLookup];
}

- (void)startLookup {
    if (_closed || _addr.byAudio) return;
    for (const RunningRead &r : _running) {
        if (r.call == TagCall::Lookup || r.call == TagCall::AudioLookup) return;
    }
    [self startRead:TagCall::Lookup];
}

- (void)takeRelease:(TagRelease)release from:(TagCall)call {
    if (call == TagCall::AudioLookup) {
        // Found by its audio: the journal still names the folder's old
        // path, so every call goes by this folder, without --offline, until
        // a write exits 0.
        _addr.byAudio = true;
        _window.headerNote = NS(kTagByAudioNote);
    }
    if (!release.id.empty()) _addr.id = release.id;
    const bool folderCall = call == TagCall::FolderRead || call == TagCall::AudioLookup;
    if (!release.releaseDir.empty() && !_addr.byAudio && !folderCall) _addr.releaseDir = release.releaseDir;
    const bool offlineRead = call == TagCall::OfflineRead || call == TagCall::FolderRead;
    const std::string status = release.status;
    if (!_window.hasRelease) {
        [_window openRelease:std::move(release)];
    } else {
        // Placed since the last reply: the picks were made against the
        // download files, so every unapplied one is marked.
        const bool placed = _window.model->release().filesFrom == TagFilesFrom::Income &&
                            release.filesFrom == TagFilesFrom::Library;
        [_window mergeRelease:std::move(release)
                         kind:placed ? TagReviewModel::MergeKind::Reopen : TagReviewModel::MergeKind::Reread];
    }
    if (!status.empty()) {
        _flowStatus = status;
        _window.liveStatus = NS(status);
    }
    _statusBlock = tagApplyBlockedByStatus(status);
    _placing = NO;
    if (offlineRead && _reopening) {
        _reopening = NO;
        _reopenOwed = NO;
    }
    // Not true any more. A window that still waits keeps it for its button.
    if (_notice && _notice == _placingNotice && ![self waitsForARead]) [self clearNotice];
    if (offlineRead && _pendingBadStatus.active) {
        const PendingBadStatus pending = _pendingBadStatus;
        _pendingBadStatus = PendingBadStatus();
        EnvelopeResult rereadOk;
        rereadOk.outcome = CliOutcome::Ok;
        [self showBadStatus:tagBadStatusPlan(pending.call, pending.sent, pending.original, rereadOk,
                                              &_window.model->release())
                       call:pending.call];
    }
    // The lookup follows every offline read (a full read needs none:
    // startLookup skips it in a window opened by Look up by audio).
    if (offlineRead) [self startLookup];
    if (_addr.byAudio && call != TagCall::Lookup) _lookupDone = YES;
}

- (void)tookAllBetter:(const TagApplyReply &)reply {
    const TagAllBetterResult r = _window.model->applyAllBetter(reply);
    [_window modelDidChange];
    TagErrorPlan plan;
    plan.error = false;
    plan.line = tagAllBetterLine(r);
    for (const TagApplyRow &row : r.listed) {
        const std::string where = row.pathNull || row.path.empty() ? std::string("the album") : row.path;
        plan.lines.push_back(row.field + " on " + where + ": " + tagSkippedText(row.reason));
    }
    [self showPlan:plan];
}

#pragma mark Lines

// Apply is off until a read shows another status, or Reopen has read again.
- (BOOL)waitsForARead {
    return _reopenOwed || _placing || !_statusBlock.empty();
}

// While Apply waits for a read, a line with no button of its own gets
// Reopen the comparison: it may have taken the place of the line that had
// it (Stopped, a lookup's error, another album asked for).
- (void)present:(IntakeTagNotice *)notice {
    if ([self waitsForARead] && notice.buttonRequest == IntakeTagRequestNone) [self addReopen:notice];
    _notice = notice;
    [_window showNotice:notice];
}

- (void)addReopen:(IntakeTagNotice *)notice {
    notice.buttonTitle = @"Reopen the comparison";
    notice.buttonRequest = IntakeTagRequestReopen;
}

- (void)clearNotice {
    _notice = nil;
    [_window showNotice:nil];
}

- (void)showLine:(const std::string &)line error:(BOOL)error {
    [self present:[IntakeTagNotice noticeWithText:NS(line) error:error]];
}

- (void)showPlan:(const TagErrorPlan &)plan {
    IntakeTagNotice *n = [IntakeTagNotice noticeWithText:NS(plan.line) error:plan.error];
    if (!plan.detail.empty()) n.detail = NS(plan.detail);
    if (!plan.lines.empty()) {
        NSMutableArray *lines = [NSMutableArray array];
        for (const std::string &l : plan.lines) [lines addObject:NS(l)];
        n.lines = lines;
    }
    if (plan.button == TagNoticeButton::Reopen) {
        [self addReopen:n];
    } else if (plan.button == TagNoticeButton::LookUpByAudio) {
        n.buttonTitle = @"Look up by audio";
        n.buttonRequest = IntakeTagRequestLookUpByAudio;
    }
    if (plan.placing) _placingNotice = n;
    [self present:n];
}

- (void)showBadStatus:(const TagBadStatusPlan &)p call:(TagCall)call {
    if (p.applyBlocked) _placing = YES;
    if (p.reopenFirst) _reopenOwed = YES;
    TagErrorPlan plan;
    plan.line = p.line;
    plan.detail = p.detail;
    plan.button = p.button;
    plan.placing = p.applyBlocked;
    [self showPlan:plan];
    if (p.rootTooltip && tagCallIsWrite(call) && _host.rootError && !_addr.id.empty()) {
        _host.rootError(_addr.id, "tag-apply: " + p.line);
    }
    [self updateBlocks];
}

- (void)updateProgress {
    if (_closed) return;
    if (_writeRunning) {
        const TagFilesFrom from = _window.hasRelease ? _window.model->release().filesFrom : TagFilesFrom::Unknown;
        const std::string detail = tagProgressDetail(_writeCall, from);
        [_window showProgress:NS(tagProgressActivity(_writeCall, from))
                       detail:detail.empty() ? nil : NS(detail)
                    startedAt:_writeStart
                    stoppable:NO];
        [_window setProgressNote:nil];
        return;
    }
    if (_running.empty()) {
        [_window hideProgress];
        return;
    }
    const RunningRead &r = _running.back();
    const TagFilesFrom from = _window.hasRelease ? _window.model->release().filesFrom : TagFilesFrom::Unknown;
    [_window showProgress:NS(tagProgressActivity(r.call, from))
                   detail:nil
                startedAt:r.start
                stoppable:tagCallOnLookupRunner(r.call)];
    bool slow = false;
    for (const RunningRead &x : _running) slow = slow || x.slow;
    [_window setProgressNote:slow ? NS(kTagSlowReadNote) : nil];
}

// Every block from the session's state, the most telling one set last (its
// reason is the tooltip).
- (void)updateBlocks {
    if (_closed) return;
    [_window blockControls:IntakeTagControlAll reason:nil];
    if (!_lookupDone) [_window blockControls:kLookupBlocks reason:@"Waiting for the MusicBrainz and Discogs lookup"];
    if (!_statusBlock.empty()) [_window blockControls:IntakeTagControlApply reason:NS(_statusBlock)];
    if (_placing) {
        [_window blockControls:IntakeTagControlApply reason:@"Intake is placing this album now; read it again later"];
    }
    if (_reopenOwed) {
        [_window blockControls:IntakeTagControlApply | IntakeTagControlPreview | IntakeTagControlAllBetter
                        reason:@"This album was placed: reopen the comparison first"];
    }
    for (const RunningRead &r : _running) {
        if (r.call == TagCall::Preview || r.call == TagCall::AllBetter) {
            [_window blockControls:kDryRunBlocks reason:@"Waiting for intake's answer"];
        } else if (r.call == TagCall::OfflineRead || r.call == TagCall::FolderRead ||
                   (r.call == TagCall::AudioLookup)) {
            [_window blockControls:kReadBlocks reason:@"Reading the files"];
        }
    }
    if (_pendingBadStatus.active) [_window blockControls:kReadBlocks reason:@"Reading the files"];
    if (_writeRunning) [_window blockControls:kWriteBlocks reason:@"A tag write is running"];
}

#pragma mark Writes

- (std::vector<std::string>)trackPaths {
    std::vector<std::string> out;
    if (!_window.hasRelease) return out;
    for (const TagTrack &t : _window.model->release().tracks) out.push_back(t.path);
    return out;
}

- (std::vector<std::string>)pickedPaths {
    std::vector<std::string> out;
    for (const auto &entry : _window.model->picks()) {
        if (entry.second.applied) continue;
        if (entry.first.first.empty()) return [self trackPaths];  // an album pick touches every file
        if (std::find(out.begin(), out.end(), entry.first.first) == out.end()) out.push_back(entry.first.first);
    }
    return out;
}

- (void)startWrite:(TagCall)call undo:(const std::string &)undoId {
    if (_closed || _writeRunning || !_window.hasRelease) return;
    const TagRelease &release = _window.model->release();
    if (call == TagCall::Apply && !_flowStatus.empty() && !release.status.empty() && _flowStatus != release.status) {
        [self showLine:kTagStatusMovedNote error:NO];
        [self startRead:TagCall::OfflineRead];
        return;
    }
    TagCallParams params = [self params];
    params.undoId = undoId;
    params.rememberArtist = call == TagCall::Apply && _window.rememberArtist;
    std::string choicesJson;
    if (call == TagCall::Apply) {
        const TagChoicesFile file = _window.model->choicesFile();
        if (!file.ok) {
            [self showLine:"The picks could not be sent: " + file.error error:YES];
            return;
        }
        choicesJson = file.json;
    }
    auto job = std::make_shared<TagWriteJob>();
    job->call = call;
    job->form = tagWriteFormFor(call, release.filesFrom);
    job->id = _addr.id;
    job->releaseDir = _addr.releaseDir.empty() ? release.releaseDir : _addr.releaseDir;
    job->label = _target.label.empty() ? tagReleaseTitle(release) : _target.label;
    job->trackPaths = [self trackPaths];
    job->writePaths = call == TagCall::Apply ? [self pickedPaths] : job->trackPaths;
    __weak IntakeTagSession *weakSelf = self;
    auto go = [weakSelf, job, params, choicesJson]() mutable {
        IntakeTagSession *strongSelf = weakSelf;
        if (strongSelf) [strongSelf runWrite:job params:params choices:choicesJson];
    };
    if (tagFormIsLibrary(job->form) && _host.playing && _host.playing(*job)) {
        IntakeTagPrompt *prompt = [[IntakeTagPrompt alloc] init];
        prompt.message = @"Stop playback and write tags?";
        prompt.info = @"The playing track is one of the files this changes.";
        prompt.lines = @[];
        prompt.buttons = @[ @"Stop and write", @"Cancel" ];
        auto shared = std::make_shared<decltype(go)>(std::move(go));
        TagSessionHost *host = &_host;
        [_window runPrompt:prompt
                      done:^(NSInteger chosen) {
                          if (chosen != 0 || !weakSelf) return;
                          if (host->stopPlayback) host->stopPlayback();
                          (*shared)();
                      }];
        return;
    }
    go();
}

- (void)runWrite:(std::shared_ptr<TagWriteJob>)job params:(TagCallParams)params choices:(const std::string &)json {
    if (_closed || _writeRunning) return;
    std::string choicesPath;
    if (job->call == TagCall::Apply) {
        const std::string name = tagChoicesFileName(++g_choicesSerial + (uint64_t)getpid() * 1000000);
        std::string error;
        if (!writeTagChoicesFile(_host.outputDirectory, name, json, error)) {
            [self showLine:"The picks could not be written to a file: " + error error:YES];
            return;
        }
        choicesPath = _host.outputDirectory + "/" + name;
        params.choicesFile = choicesPath;
    }
    job->choicesPath = choicesPath;
    job->request = tagRequest(job->call, _addr, params);
    _requests.push_back(job->request);
    const TagFilesFrom sent = _window.model->release().filesFrom;
    const TagCall call = job->call;
    const TagWriteForm form = job->form;
    __weak IntakeTagSession *weakSelf = self;
    const std::string refusal =
        _host.startWrite ? _host.startWrite(*job, [weakSelf, call, form, sent](const TagWriteOutcome &outcome) {
            IntakeTagSession *session = weakSelf;
            if (!session || session.closed) return false;
            [session writeEnded:outcome call:call form:form sent:sent];
            return true;
        })
                         : std::string("no host");
    if (!refusal.empty()) {
        if (!choicesPath.empty()) ::unlink(choicesPath.c_str());
        [self showLine:refusal error:YES];
        return;
    }
    _writeRunning = YES;
    _window.runningWrite = call == TagCall::Apply ? TagRunningWrite::Apply : TagRunningWrite::Other;
    _writeCall = call;
    _writeForm = form;
    _writeStart = [self now];
    // What reads the files now began before the write and would answer with
    // what was there then, after the re-read that shows the write.
    for (const RunningRead &r : _running) {
        if (r.call == TagCall::Lookup) _lookupOwed = YES;
        else if (isTagsCall(r.call)) _rereadOwed = YES;
    }
    [self dropFileReads];
    [self clearNotice];
    [self updateProgress];
    [self updateBlocks];
}

- (void)writeEnded:(const TagWriteOutcome &)outcome call:(TagCall)call form:(TagWriteForm)form sent:(TagFilesFrom)sent {
    if (_closed) return;
    _writeRunning = NO;
    _window.runningWrite = TagRunningWrite::None;
    if (!outcome.notStarted.empty()) {
        [self showLine:"Intake could not start the call: " + outcome.notStarted error:YES];
        [self updateProgress];
        [self updateBlocks];
        [self readAfterWrite];
        return;
    }
    const EnvelopeResult envelope = tagWriteEnvelope(outcome.envelope);
    if (envelope.outcome == CliOutcome::Ok) {
        if (call == TagCall::Apply) _window.model->markApplied(outcome.reply);
        if (outcome.end.firstWriteDone && _addr.byAudio) {
            _addr.byAudio = false;
            _window.headerNote = nil;
        }
        if (!outcome.reply.id.empty()) _addr.id = outcome.reply.id;
        if (!outcome.reply.releaseDir.empty() && !_addr.byAudio) _addr.releaseDir = outcome.reply.releaseDir;
        [_window modelDidChange];
        [self showPlan:tagAppliedPlan(form, outcome.reply)];
        [self updateProgress];
        [self updateBlocks];
        if (outcome.end.rereadTags) [self startRead:TagCall::OfflineRead];
        [self readAfterWrite];
        return;
    }
    const TagErrorPlan plan = tagErrorPlan(call, form, envelope, _target.library && !_addr.id.empty());
    [self updateProgress];
    if (plan.decideByReread) {
        _pendingBadStatus.active = true;
        _pendingBadStatus.call = call;
        _pendingBadStatus.sent = sent;
        _pendingBadStatus.original = envelope;
        [self updateBlocks];
        [self startRead:TagCall::OfflineRead];
        return;
    }
    if (!plan.line.empty()) [self showPlan:plan];
    [self updateBlocks];
    if (plan.reread) [self startRead:TagCall::OfflineRead];
    [self readAfterWrite];
}

// The reads the write dropped, where its own re-read didn't replace them
// (E_LOCKED, a write that never started).
- (void)readAfterWrite {
    const BOOL lookup = _lookupOwed;
    _lookupOwed = NO;
    if (_rereadOwed) [self rereadIfOwed];
    else if (lookup) [self startRead:TagCall::Lookup];
}

#pragma mark The flow

- (void)statusChanged:(const std::string &)status {
    if (_closed || status.empty()) return;
    _flowStatus = status;
    _window.liveStatus = NS(status);
    const std::string why = tagApplyBlockedByStatus(status);
    if (!why.empty()) {
        // What a lookup read before this must not lift the block.
        if (_statusBlock.empty()) [self stopLookups];
        _statusBlock = why;
        _rereadOwed = NO;
        [self updateProgress];
    } else if (_placing || !_statusBlock.empty()) {
        _rereadOwed = YES;  // its reply lifts the block, and says which files Apply is about
    }
    [self updateBlocks];
    [self rereadIfOwed];
}

// The status left the ones tag-apply refuses: read again, after the write
// or the read that runs now (an offline read replaces a lookup).
- (void)rereadIfOwed {
    if (!_rereadOwed || _closed || _writeRunning) return;
    for (const RunningRead &r : _running) {
        if (!tagCallOnLookupRunner(r.call)) return;
    }
    [self startRead:[self rereadCall]];
}

// Find intake record's window before its first reply: by its folder still.
- (TagCall)rereadCall {
    return _window.hasRelease || !_addr.id.empty() ? TagCall::OfflineRead : TagCall::FolderRead;
}

- (void)anotherAlbumAsked {
    if (_closed) return;
    [self showLine:kTagAnotherAlbumNote error:NO];
    if (!self.keepsWindowHidden) [_window showAndFocus];
}

- (void)stopLookups {
    for (const RunningRead &r : _running) {
        if (tagCallOnLookupRunner(r.call)) r.dropped->store(true);
    }
    _lookupRunner->cancelReadLane();
    const size_t before = _running.size();
    _running.erase(std::remove_if(_running.begin(), _running.end(),
                                  [](const RunningRead &r) { return tagCallOnLookupRunner(r.call); }),
                   _running.end());
    _lookupDone = YES;
    if (before != _running.size()) logDebug("tags: the lookup was stopped");
}

// Every read of the files that runs now; its reply would be older than the
// read that is about to start.
- (void)dropFileReads {
    [self stopLookups];
    _running.erase(std::remove_if(_running.begin(), _running.end(),
                                  [](const RunningRead &r) {
                                      if (!isTagsCall(r.call)) return false;
                                      r.dropped->store(true);
                                      return true;
                                  }),
                   _running.end());
}

- (void)closeForQuit {
    // Closing the window ends in onClosed, which drops the flow's reference,
    // the last one: keep this session alive until the lanes are closed.
    IntakeTagSession *__attribute__((objc_precise_lifetime)) keepAlive = self;
    _pendingBadStatus = PendingBadStatus();  // no tooltip at quit
    if (!_closed) [_window closeWithoutAsking];
    _readRunner->closeReadLane();
    _lookupRunner->closeReadLane();
    (void)keepAlive;
}

#pragma mark IntakeTagReviewWindowDelegate

- (void)tagReviewWindow:(IntakeTagReviewWindow *)window request:(IntakeTagRequest)request {
    if (_closed) return;
    switch (request) {
        case IntakeTagRequestPreview: {
            const TagChoicesFile file = _window.model->choicesFile();
            if (!file.ok) {
                [self showLine:"The picks could not be sent: " + file.error error:YES];
                return;
            }
            const std::string name = tagChoicesFileName(++g_choicesSerial + (uint64_t)getpid() * 1000000);
            std::string error;
            if (!writeTagChoicesFile(_host.outputDirectory, name, file.json, error)) {
                [self showLine:"The picks could not be written to a file: " + error error:YES];
                return;
            }
            [self startRead:TagCall::Preview choices:_host.outputDirectory + "/" + name];
            return;
        }
        case IntakeTagRequestAllBetter: [self startRead:TagCall::AllBetter]; return;
        case IntakeTagRequestApply: [self startWrite:TagCall::Apply undo:std::string()]; return;
        case IntakeTagRequestClear: [self startWrite:TagCall::Clear undo:std::string()]; return;
        case IntakeTagRequestFinish: [self startWrite:TagCall::Recover undo:std::string()]; return;
        case IntakeTagRequestReadAgain:
        case IntakeTagRequestReopen:
            [self clearNotice];
            _reopening = YES;
            [self startRead:[self rereadCall]];
            return;
        case IntakeTagRequestStop:
            [self stopLookups];
            [self updateProgress];
            [self updateBlocks];
            [self showLine:kTagStoppedNote error:NO];
            return;
        case IntakeTagRequestLookUpByAudio:
            [self clearNotice];
            [self startRead:TagCall::AudioLookup];
            return;
        case IntakeTagRequestNone: return;
    }
}

- (void)tagReviewWindow:(IntakeTagReviewWindow *)window undo:(NSString *)undoId {
    [self startWrite:TagCall::Undo undo:undoId.UTF8String ?: ""];
}

- (void)tagReviewWindow:(IntakeTagReviewWindow *)window switchSource:(TagSource)source toRelease:(NSString *)releaseId {
    if (_closed) return;
    const std::string rid = releaseId.UTF8String ?: "";
    if (source == TagSource::Mb && isMbReleaseId(rid)) {
        _mbChosen = rid;
    } else if (source == TagSource::Discogs && isDiscogsReleaseId(rid)) {
        _discogsChosen = rid;
    } else {
        return;
    }
    // The lookup alone: the current tags haven't changed, and the CLI's
    // caches may not have the new release yet. In a window opened by Look up
    // by audio it goes by the folder like every call there.
    [self stopLookups];
    if (![self waitsForARead]) [self clearNotice];
    [self startRead:TagCall::Lookup];
}

- (void)tagReviewWindowDidClose:(IntakeTagReviewWindow *)window {
    if (_closed) return;
    _closed = YES;
    if (_pendingBadStatus.active && tagCallIsWrite(_pendingBadStatus.call) && _host.rootError && !_addr.id.empty()) {
        // The re-read that would tell what it meant is killed below.
        const std::string text = tagWriteEnd(_writeForm, _pendingBadStatus.original, std::string()).unseenTooltip;
        if (!text.empty()) _host.rootError(_addr.id, text);
    }
    _pendingBadStatus = PendingBadStatus();
    // Closed for good: what runs is killed, what waits never starts.
    _readRunner->closeReadLane();
    _lookupRunner->closeReadLane();
    for (const RunningRead &r : _running) {
        r.dropped->store(true);
        if (!r.file.empty()) ::unlink(r.file.c_str());
    }
    _running.clear();
    void (^closed)(IntakeTagSession *) = self.onClosed;
    self.onClosed = nil;
    if (closed) closed(self);
}

@end
