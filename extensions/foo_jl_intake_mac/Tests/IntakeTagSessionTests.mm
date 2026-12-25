//
//  IntakeTagSessionTests.mm
//  foo_jl_intake_mac
//
//  The tag review session (core IntakeTagSession, tag plan Part 1 step 5)
//  against the mock CLI (scenario `tags`), with the window hidden and a
//  host of the test's own: writes run through IntakeTagWriteRun with a run
//  file in a temp folder, and the host records what the flow would do
//  (tooltips, playback). Nothing real is touched.
//   - open: the offline reply, then the lookup's; a pick made in between
//     survives; Stop ends only the lookup ("Stopped", the late reply
//     dropped); a hung offline read: the report line, the kill, then the
//     lookup fills the window; a release switch re-runs the lookup with
//     --mb, and every later tags call and Pick all better have it; without
//     a switch none has;
//   - a write during the lookup: that lookup is dropped, a fresh one
//     follows the re-read, or E_LOCKED;
//   - Pick all better fills unpicked rows (DATE ambiguous listed), then
//     E_NO_CHANGES as a note; Preview's dry run;
//   - store before placement (the choices file the mock saved), write
//     after it (the re-read shows the new title and the undo record), undo,
//     clear, Finish (recovery_pending), write_in_progress;
//   - the stale E_BAD_STATUS on Apply and on Preview with Reopen (picks
//     carried, Apply "Write tags", no tooltip); E_BAD_STATUS while placing
//     (Apply off, the tooltip, a way out on every line), then approved
//     again: read again without a click;
//   - E_TAG_CONFLICT re-reads, E_NO_CHANGES sets no tooltip, E_LOCKED
//     doesn't re-read, E_NO_TARGET on open and on Apply, E_NO_JOURNAL, an
//     unknown code; a write that ends without a reply (garbage, empty, data
//     that is no reply);
//   - the lane busy at Apply; a status change before Apply; Close during a
//     write (no prompt for the picks it writes, one for any other write
//     and after a failed one; the host's end still comes); the playing
//     track's prompt;
//   - Find intake record: E_NOT_FOUND_OFFLINE, Look up by audio, then
//     Preview and Pick all better by --release-dir without --offline, and
//     the id with --offline after a write.
//
// TEST_DEPS: src/UI/IntakeTagReviewWindow.mm
// TEST_DEPS: src/Core/IntakeTagChoicesFiles.mm
// TEST_DEPS: src/Core/IntakeCliMac.mm
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeRunFiles.mm src/Core/IntakeRunProcesses.mm
// TEST_DEPS: src/Core/IntakeLinkReader.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacBridge.mm
// TEST_DEPS: ../../shared/mac/MacExecutor.mm ../../shared/mac/MacClock.cpp
// TEST_FRAMEWORKS: AppKit
//

#import <Cocoa/Cocoa.h>

#include "intake/IntakeTagAddress.h"
#include "../src/Core/IntakeCliMac.h"
#include "../src/Core/IntakeRunFiles.h"
#include "intake/IntakeTagWriteRun.h"
#include "MockCliSupport.h"
#include "TagWindowSupport.h"
#include "TestHarness.h"

#include <functional>
#include <memory>
#include <string>
#include <vector>

using namespace intake;

namespace {

const char *const kResolved = "itk_000a0003";
const char *const kApproved = "itk_000a0007";
const char *const kPlaced = "itk_000a0009";
const char *const kLib09 = "/root/library/music.hq/Test Collection A/UAT Artist/UAT Artist - 2026 - 09 Placed";

bool spinUntil(const std::function<bool()> &condition, double timeout) {
    const auto start = mock::Clock::now();
    while (!condition()) {
        if (mock::secondsSince(start) > timeout) return false;
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        }
    }
    return true;
}

void spinFor(double seconds) {
    spinUntil([] { return false; }, seconds);
}

std::string str(NSString *s) {
    return s ? std::string(s.UTF8String) : std::string();
}

bool contains(const std::string &text, const std::string &part) {
    return text.find(part) != std::string::npos;
}

// The mock's calls.log lines for `command`, in order.
std::vector<std::string> calls(const std::string &state, const std::string &command) {
    std::vector<std::string> out;
    const std::string log = mock::callsLog(state);
    size_t start = 0;
    while (start < log.size()) {
        size_t nl = log.find('\n', start);
        if (nl == std::string::npos) nl = log.size();
        const std::string line = log.substr(start, nl - start);
        if (line.compare(0, command.size() + 1, command + "\t") == 0) out.push_back(line);
        start = nl + 1;
    }
    return out;
}

struct Host {
    std::string state;
    std::string out;
    std::shared_ptr<ProcessRunner> runner = std::make_shared<ProcessRunner>();
    std::string laneBusy;          // non-empty: startWrite refuses with it
    bool playing = false;
    int stopped = 0;
    int writesEnded = 0;
    std::vector<TagWriteJob> jobs;
    std::vector<TagWriteOutcome> outcomes;
    std::vector<bool> seen;  // per outcome: an open window took it
    std::vector<std::pair<std::string, std::string>> rootErrors;
    std::vector<std::string> incomeFolders;
};

TagSessionHost makeHost(std::shared_ptr<Host> h) {
    TagSessionHost host;
    host.config = [h](CliConfig &config, std::string &) {
        config.cliPath = mock::mockPath();
        config.baseEnvironment = mock::mockEnv(h->state);
        config.cliVersion = "0.4.0";
        config.cliListsCommands = true;
        return true;
    };
    host.incomeFolders = [h] { return h->incomeFolders; };
    host.idListed = [](const std::string &) { return true; };
    host.outputDirectory = h->out;
    host.startWrite = [h](const TagWriteJob &job, std::function<bool(const TagWriteOutcome &)> done) -> std::string {
        if (!h->laneBusy.empty()) return h->laneBusy;
        h->jobs.push_back(job);
        CliConfig config;
        config.cliPath = mock::mockPath();
        config.baseEnvironment = mock::mockEnv(h->state);
        config.cliVersion = "0.4.0";
        config.cliListsCommands = true;
        TagWriteRunSpec spec;
        spec.directory = h->out;
        spec.stem = uniqueRunStem(h->out, std::chrono::system_clock::now(), kTagWriteRunPrefix);
        spec.file.command = CliCommand::TagApply;
        spec.file.tagForm = job.form;
        if (!job.id.empty()) spec.file.ids = {job.id};
        spec.file.releaseDir = job.releaseDir;
        spec.file.label = job.label;
        spec.limits = tagCallLimits(job.request);
        auto shared = std::make_shared<std::function<bool(const TagWriteOutcome &)>>(std::move(done));
        const TagWriteJob copy = job;
        const std::string dir = h->out;
        const std::string stem = spec.stem;
        TagWriteRunHandlers handlers;
        handlers.done = [h, shared, copy, dir, stem](CliResult &&result) {
            auto outcome = std::make_shared<TagWriteOutcome>();
            outcome->envelope = result.envelope;
            outcome->end = tagWriteEnd(copy.form, result.envelope, copy.label);
            if (result.envelope.outcome == CliOutcome::Ok) outcome->reply = parseTagApplyReply(result.envelope.data);
            deleteRunFiles(dir, stem);
            if (!copy.choicesPath.empty()) unlink(copy.choicesPath.c_str());
            dispatch_async(dispatch_get_main_queue(), ^{
                h->writesEnded++;
                h->outcomes.push_back(*outcome);
                h->seen.push_back((*shared)(*outcome));
            });
        };
        std::string refusal;
        static dispatch_queue_t q = dispatch_queue_create("test.tagwrite", DISPATCH_QUEUE_SERIAL);
        if (!startTagWriteRun(*h->runner, cliHostOnMac(), runFilesOnDisk(), config, job.request, spec, laneOn(q), handlers,
                              refusal)) {
            return refusal;
        }
        return std::string();
    };
    host.playing = [h](const TagWriteJob &) { return h->playing; };
    host.stopPlayback = [h] { h->stopped++; };
    host.rootError = [h](const std::string &id, const std::string &text) { h->rootErrors.push_back({id, text}); };
    return host;
}

NSInteger g_answer = 0;
std::vector<std::string> g_prompts;
std::string g_promptLines;  // the last prompt's lines, one per line

struct Fixture {
    std::shared_ptr<Host> host = std::make_shared<Host>();
    IntakeTagSession *session = nil;
    bool closed = false;

    explicit Fixture(const std::string &scenario = "tags") {
        host->state = mock::setupState(scenario);
        host->out = mock::newDir("out");
        session = [[IntakeTagSession alloc] initWithHost:makeHost(host)];
        session.keepsWindowHidden = YES;
        session.readLimits = [] {
            ProcessLimits l;
            l.termGraceSeconds = 1;
            l.killGraceSeconds = 1;
            return l;
        }();
        session.window.testPrompter = ^(IntakeTagPrompt *prompt, void (^done)(NSInteger)) {
            g_prompts.push_back(str(prompt.message));
            g_promptLines = str([prompt.lines componentsJoinedByString:@"\n"]);
            done(g_answer);
        };
        __block bool *flag = &closed;
        session.onClosed = ^(IntakeTagSession *) {
            *flag = true;
        };
    }

    IntakeTagReviewWindow *window() const { return session.window; }
    const TagReviewModel &model() const { return *session.window.model; }
    std::string notice() const { return str(session.window.noticeLine); }
    std::string noticeLines() const { return str(session.window.noticeLinesText); }

    void open(const std::string &id, const std::string &status, bool library = false) {
        TagSessionTarget t;
        t.id = id;
        t.label = "UAT Artist \xE2\x80\x93 Album";
        t.status = status;
        t.library = library;
        [session open:t];
    }

    // Only against a hang: on a busy machine a write with its re-read has taken 50 s.
    bool idle(double timeout = 150) {
        return spinUntil([this] { return !session.readRunning && !session.writeRunning; }, timeout);
    }

    void request(IntakeTagRequest r) { [session tagReviewWindow:session.window request:r]; }

    size_t requestsOf(CliCommand command, bool dryRun = false) const {
        size_t n = 0;
        for (const CliRequest &r : session.requests) n += r.command == command && r.dryRun == dryRun;
        return n;
    }

    const CliRequest &lastRequest() const { return session.requests.back(); }

    void close() {
        [session.window closeWithoutAsking];
        mock::killLeftovers();
    }
};

} // namespace

static void testOpen() {
    g_context = "open";
    Fixture f;
    mock::writeFile(f.host->state + "/tags.online.mode", "slow 2\n");
    f.open(kResolved, "resolved");
    CHECK(str(f.window().window.title).find("Review tags") != std::string::npos, "the placeholder title at once");
    CHECK(spinUntil([&] { return f.window().hasRelease; }, 10), "the offline reply comes first");
    CHECK(!f.model().release().mb.present && f.session.readRunning, "no lookup columns yet; the lookup runs");
    CHECK(f.requestsOf(CliCommand::Tags) == 2 && f.session.requests[0].offline && !f.session.requests[1].offline,
          "tags --offline, then the lookup");
    CHECK(!f.window().allBetterButton.enabled, "Pick all better waits for the lookup");
    CHECK(contains(str(f.window().progressLine), "Looking up MusicBrainz and Discogs"), "the lookup's progress line");
    CHECK(!f.window().stopButton.hidden, "Stop shown for the lookup");
    // A pick made in between survives the online reply.
    const TagRelease &r = f.model().release();
    std::string path, field;
    for (const TagTrack &t : r.tracks) {
        for (const TagFieldRow &row : t.fields) {
            if (row.field == "TITLE" && t.writable) {
                path = t.path;
                field = row.field;
                break;
            }
        }
        if (!path.empty()) break;
    }
    CHECK(f.window().model->pickTyped(path, field, "Typed Title") == TagPickStatus::Ok, "a typed pick offline");
    CHECK(f.idle(), "the lookup ends");
    CHECK(f.model().release().mb.present, "the MusicBrainz column after the lookup");
    const TagPick *p = f.model().pick(path, field);
    CHECK(p && p->value == TagValue({"Typed Title"}) && p->check == TagPickCheck::None, "the pick survived the merge");
    CHECK(f.window().allBetterButton.enabled, "Pick all better once the lookup replied");
    CHECK(f.window().progressLine == nil || f.window().stopButton.hidden, "no progress line when idle");
    f.close();
    CHECK(!f.window().window.visible, "the test never puts the window on screen");
    CHECK(f.closed, "closed");

    g_context = "quit";
    Fixture q;
    mock::writeFile(q.host->state + "/tags.offline.mode", "hang\n");
    q.open(kResolved, "resolved");
    CHECK(spinUntil([&] { return !calls(q.host->state, "tags").empty(); }, 10), "a read running");
    g_prompts.clear();
    [q.session closeForQuit];
    CHECK(q.closed && q.session.closed && g_prompts.empty(), "quit closes without asking");
    CHECK(!q.session.readRunning, "no read left");
    mock::killLeftovers();

    // UAT 2026-12-16: foobar2000 crashed at quit in closeReadLane. The flow
    // holds the only reference, and its onClosed drops it while closeForQuit
    // still runs.
    g_context = "quit drops the last reference";
    {
        static std::shared_ptr<TagSession> s_only;  // like the flow's
        Fixture d;
        mock::writeFile(d.host->state + "/tags.offline.mode", "hang\n");
        d.open(kResolved, "resolved");
        CHECK(spinUntil([&] { return !calls(d.host->state, "tags").empty(); }, 10), "a read running");
        s_only = d.session->core;
        d.session = nil;
        const std::weak_ptr<TagSession> weak = s_only;
        bool aliveAfterDrop = false;
        CHECK(weak.use_count() == 1, "the only reference");
        s_only->onClosed = [&](TagSession &closed) {
            if (s_only.get() == &closed) s_only.reset();
            aliveAfterDrop = !weak.expired();
        };
        s_only->closeForQuit();
        CHECK(!s_only, "onClosed dropped the reference");
        CHECK(aliveAfterDrop, "the session outlives its onClosed inside closeForQuit");
        CHECK(weak.expired(), "and ends after it");
        mock::killLeftovers();
    }

    g_context = "close at once";
    Fixture c;
    c.open(kResolved, "resolved");
    [c.window() closeWithoutAsking];  // the call is still waiting on the queue, or just started
    spinFor(1.5);
    CHECK(c.closed && !c.window().hasRelease && c.requestsOf(CliCommand::Tags) == 1, "nothing more after Close");
    mock::killLeftovers();
}

static void testStop() {
    g_context = "stop";
    Fixture f;
    mock::writeFile(f.host->state + "/tags.online.mode", "slow 8\n");
    f.open(kResolved, "resolved");
    CHECK(spinUntil([&] { return f.window().hasRelease && f.session.readRunning; }, 10), "offline in, lookup running");
    const auto t0 = mock::Clock::now();
    f.request(IntakeTagRequestStop);
    CHECK(mock::secondsSince(t0) < 1.0 && !f.session.readRunning, "Stop shows at once, no call left");
    CHECK(f.notice() == "Stopped", "the Stopped line");
    CHECK(f.window().allBetterButton.enabled, "Pick all better once the lookup ended");
    CHECK(!f.model().release().mb.present, "the offline data stays");
    spinFor(2.5);
    CHECK(!f.model().release().mb.present, "the late lookup reply is dropped");
    f.close();
}

static void testHungOffline() {
    g_context = "hung offline";
    Fixture f;
    mock::writeFile(f.host->state + "/tags.offline.mode", "hang\n");
    f.session.readBudgetSeconds = 2.5;
    f.session.reportSeconds = 1;
    f.open(kResolved, "resolved");
    CHECK(spinUntil([&] { return f.window().progressNoteLine != nil; }, 5), "the report line");
    CHECK(str(f.window().progressNoteLine) ==
              "Reading the files is taking longer than usual; still waiting (up to 5 min)",
          "its words");
    CHECK(spinUntil([&] { return f.requestsOf(CliCommand::Tags) == 2; }, 15), "after the kill the lookup starts");
    CHECK(f.notice() == "Reading the files took over 5 min; waiting for the full lookup", "the timeout line");
    CHECK(!f.lastRequest().offline, "the lookup has no --offline");
    CHECK(spinUntil([&] { return f.window().hasRelease; }, 15) && f.model().release().mb.present,
          "the lookup fills the window");
    f.idle();
    f.close();
}

static void testSwitchAndDryRuns() {
    g_context = "switch";
    Fixture f;
    f.open(kResolved, "resolved");
    CHECK(f.idle() && f.model().release().mb.present, "open");
    const std::vector<TagAlternative> &alts = f.model().release().mb.alternatives;
    std::string other;
    for (const TagAlternative &a : alts) {
        if (a.releaseId != f.model().release().mb.releaseId) other = a.releaseId;
    }
    if (!other.empty()) {
        [f.session tagReviewWindow:f.window() switchSource:TagSource::Mb toRelease:@(other.c_str())];
        CHECK(f.idle(), "the switch's lookup ends");
        CHECK(f.lastRequest().command == CliCommand::Tags && f.lastRequest().mbRelease == other && !f.lastRequest().offline,
              "the lookup again with --mb");
        CHECK(contains(calls(f.host->state, "tags").back(), "--mb\t" + other), "calls.log: --mb <id>");
    } else {
        CHECK(false, "the fixture lists another MusicBrainz release");
    }

    g_context = "pick all better";
    const size_t before = f.model().counts().picked;
    f.request(IntakeTagRequestAllBetter);
    CHECK(f.idle(), "the dry run ends");
    const CliRequest &better = f.lastRequest();
    CHECK(better.command == CliCommand::TagApply && better.dryRun && better.offline && better.filesFrom == "income",
          "--all-better --dry-run --offline --files-from income");
    CHECK(contains(calls(f.host->state, "tag-apply").back(), "--files-from\tincome"), "calls.log: --files-from");
    CHECK(f.model().counts().picked > before, "better values picked");
    CHECK(contains(f.notice(), "Picked") && contains(f.noticeLines(), "DATE"), "the line, DATE listed as ambiguous");
    mock::writeFile(f.host->state + "/tag-apply.dry-run.mode", "exit2 E_NO_CHANGES\n");
    f.request(IntakeTagRequestAllBetter);
    CHECK(f.idle() && f.notice() == "No better values to pick", "E_NO_CHANGES: a note");
    unlink((f.host->state + "/tag-apply.dry-run.mode").c_str());

    g_context = "preview";
    g_prompts.clear();
    f.request(IntakeTagRequestPreview);
    CHECK(f.idle(), "Preview ends");
    CHECK(f.lastRequest().dryRun && f.lastRequest().offline && f.lastRequest().tagForm == TagApplyForm::Choices,
          "--choices --dry-run --offline");
    CHECK(!g_prompts.empty() && contains(g_prompts.back(), "Preview"), "the preview sheet");
    CHECK(mock::fileExists(f.host->state + "/tag-apply.dry-run.choices.json"), "the mock got the choices file");
    bool leftover = false;
    for (const std::string &name : mock::listDir(f.host->out)) leftover = leftover || isTagChoicesFileName(name);
    CHECK(!leftover, "Preview's choices file deleted after the call");
    f.close();
}

static void testStore() {
    g_context = "store";
    Fixture f;
    f.open(kResolved, "resolved");
    CHECK(f.idle(), "open");
    f.window().model->pickCandidate("", "ALBUMARTIST", TagSource::Canonical);
    [f.window() modelDidChange];
    bool picked = f.model().counts().picked > 0;
    if (!picked) {
        // Any candidate will do.
        for (const TagFieldRow &row : f.model().release().album) {
            if (!row.candidates.empty() &&
                f.window().model->pickCandidate("", row.field, row.candidates[0].source) == TagPickStatus::Ok) {
                break;
            }
        }
        [f.window() modelDidChange];
    }
    CHECK(f.model().counts().picked > 0 && str(f.window().applyButton.title) == "Store for Execute", "Apply stores");
    f.request(IntakeTagRequestApply);
    CHECK(f.session.writeRunning && !f.window().previewButton.enabled, "the write blocks the window");
    CHECK(f.host->jobs.size() == 1 && f.host->jobs[0].form == TagWriteForm::Store && f.host->jobs[0].id == kResolved,
          "the host got a store job by id");
    CHECK(f.idle(), "the write and the re-read end");
    CHECK(f.host->outcomes.size() == 1 && f.host->outcomes[0].envelope.outcome == CliOutcome::Ok, "exit 0");
    CHECK(contains(f.notice(), "Stored") && contains(f.notice(), "at Execute"), "the store's line");
    const std::string sent = mock::readFile(f.host->state + "/tag-apply.choices.json");
    CHECK(contains(sent, "\"files_from\"") && contains(sent, "income") && contains(sent, "\"releases\""),
          "the choices file: files_from income and releases");
    const std::vector<std::string> tagCalls = calls(f.host->state, "tags");
    CHECK(tagCalls.size() >= 3 && contains(tagCalls[tagCalls.size() - 2], "--offline"),
          "re-read tags --offline after the store, then the lookup");
    f.close();
}

static const char *const kOtherMb = "bbbbbbbb-0000-4000-8000-000000000003";

static bool pickTitle(Fixture &f, const char *text) {
    for (const TagTrack &t : f.model().release().tracks) {
        if (!t.writable) continue;
        const bool ok = f.window().model->pickTyped(t.path, "TITLE", text) == TagPickStatus::Ok;
        [f.window() modelDidChange];
        return ok;
    }
    return false;
}

static void testReleaseIds() {
    g_context = "release ids";
    Fixture f;
    f.open(kResolved, "resolved");
    CHECK(f.idle() && f.model().release().mb.present && f.model().release().discogs.present, "both releases shown");
    f.request(IntakeTagRequestAllBetter);
    CHECK(f.idle(), "Pick all better");
    CHECK(pickTitle(f, "One"), "a pick");
    mock::writeFile(f.host->state + "/tag-apply.next", "tags-03-stored\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && f.host->jobs.size() == 1, "stored, read again");
    CHECK(calls(f.host->state, "tags").size() == 4, "two reads, two lookups");
    for (const char *command : {"tags", "tag-apply"}) {
        for (const std::string &line : calls(f.host->state, command)) {
            CHECK(!contains(line, "--mb") && !contains(line, "--discogs"),
                  "a release only shown is never sent back");
        }
    }

    g_context = "release ids after a switch";
    [f.session tagReviewWindow:f.window() switchSource:TagSource::Mb toRelease:@(kOtherMb)];
    CHECK(f.idle(), "the lookup");
    const std::string mb = std::string("--mb\t") + kOtherMb;
    size_t from = calls(f.host->state, "tags").size() - 1;
    f.request(IntakeTagRequestAllBetter);
    CHECK(f.idle() && contains(calls(f.host->state, "tag-apply").back(), mb), "Pick all better has it");
    CHECK(pickTitle(f, "Two"), "another pick");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && f.host->jobs.size() == 2, "stored again");
    CHECK(!contains(calls(f.host->state, "tag-apply").back(), "--mb"), "Apply itself names it in the choices file");
    f.request(IntakeTagRequestReadAgain);
    CHECK(f.idle(), "Read again");
    const std::vector<std::string> tagCalls = calls(f.host->state, "tags");
    size_t offline = 0, online = 0;
    for (size_t i = from; i < tagCalls.size(); i++) {
        CHECK(contains(tagCalls[i], mb), "every read and lookup after the switch has it");
        (contains(tagCalls[i], "--offline") ? offline : online)++;
    }
    CHECK(offline == 2 && online == 3, "the switch, after Apply, Read again");
    f.close();
}

static void testLookupDuringWrite() {
    g_context = "lookup during a write";
    Fixture f;
    mock::writeFile(f.host->state + "/tags.online.mode", "slow 4\n");
    f.open(kResolved, "resolved");
    CHECK(spinUntil([&] { return f.window().hasRelease && f.session.readRunning; }, 10), "offline in, lookup running");
    CHECK(pickTitle(f, "One"), "a pick");
    mock::writeFile(f.host->state + "/tag-apply.next", "tags-03-stored\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.session.writeRunning && !f.session.readRunning, "the write drops the lookup begun before it");
    unlink((f.host->state + "/tags.online.mode").c_str());
    CHECK(f.idle(), "ends");
    const std::vector<CliRequest> &r = f.session.requests;
    CHECK(r.size() == 5 && r[1].command == CliCommand::Tags && !r[1].offline && r[2].command == CliCommand::TagApply &&
              r[3].command == CliCommand::Tags && r[3].offline && r[4].command == CliCommand::Tags && !r[4].offline,
          "the re-read, then a lookup of its own");
    CHECK(f.model().release().choices.present && f.model().release().mb.present,
          "the stored picks and the lookup's columns");
    spinFor(4);
    CHECK(f.model().release().choices.present && f.model().counts().picked > 0, "the old lookup's reply never lands");
    f.close();

    g_context = "lookup during a locked write";
    Fixture l;
    mock::writeFile(l.host->state + "/tags.online.mode", "slow 4\n");
    l.open(kResolved, "resolved");
    CHECK(spinUntil([&] { return l.window().hasRelease && l.session.readRunning; }, 10), "offline in, lookup running");
    CHECK(pickTitle(l, "One"), "a pick");
    l.host->laneBusy = "Another intake command is running (a scan): try again when it ends";
    l.request(IntakeTagRequestApply);
    CHECK(l.session.readRunning && l.requestsOf(CliCommand::Tags) == 2, "a write that doesn't start leaves the lookup");
    l.host->laneBusy.clear();
    mock::writeFile(l.host->state + "/tag-apply.mode", "exit2 E_LOCKED\n");
    l.request(IntakeTagRequestApply);
    CHECK(l.session.writeRunning && !l.session.readRunning, "this one drops it");
    unlink((l.host->state + "/tags.online.mode").c_str());
    CHECK(l.idle() && contains(l.notice(), "Album busy"), "E_LOCKED");
    CHECK(l.requestsOf(CliCommand::Tags) == 3 && !l.lastRequest().offline && l.model().release().mb.present,
          "no re-read, but the lookup again");
    CHECK(l.model().hasUnappliedPicks(), "the pick is kept");
    l.close();
}

static void testWriteUndo() {
    g_context = "write";
    Fixture f;
    mock::writeFile(f.host->state + "/tag-apply.next", "tags-09-written\n");
    f.open(kPlaced, "placed", true);
    CHECK(f.idle() && f.model().release().filesFrom == TagFilesFrom::Library, "a library album");
    CHECK(str(f.window().applyButton.title) == "Write tags", "Apply writes");
    std::string path;
    for (const TagTrack &t : f.model().release().tracks) {
        if (t.writable) {
            path = t.path;
            break;
        }
    }
    f.window().model->pickTyped(path, "TITLE", "Test Track One");
    [f.window() modelDidChange];
    f.request(IntakeTagRequestApply);
    CHECK(f.host->jobs.size() == 1 && f.host->jobs[0].form == TagWriteForm::Write, "a write job");
    CHECK(f.host->jobs[0].writePaths == std::vector<std::string>({path}), "its write set: the picked file");
    CHECK(contains(str(f.window().progressLine), "Writing tags") &&
              contains(str(f.window().progressLine), "(a library write takes a few minutes)") &&
              f.window().stopButton.hidden,
          "Writing tags…, no Stop");
    CHECK(f.idle(), "ends");
    CHECK(f.host->outcomes.back().end.reread == TagReread::Applied && f.host->outcomes.back().end.firstWriteDone,
          "the host re-reads the applied files");
    CHECK(contains(f.notice(), "Wrote 1 tag change"), "the line");
    bool undo = false;
    for (const TagUndoRecord &u : f.model().release().undo) undo = undo || u.undoId == "u_000a00090001";
    CHECK(undo, "the re-read shows the undo record");
    const TagFieldRow *title = f.model().release().row(path, "TITLE");
    CHECK(title && !title->current.empty() && title->current[0].value == TagValue({"Test Track One"}),
          "and the new title");
    CHECK(!f.model().hasUnappliedPicks(), "nothing left unapplied");

    g_context = "undo";
    mock::writeFile(f.host->state + "/tag-apply.next", "tags-09-undone\n");
    [f.session tagReviewWindow:f.window() undo:@"u_000a00090001"];
    CHECK(f.host->jobs.size() == 2 && f.host->jobs[1].form == TagWriteForm::Undo &&
              f.host->jobs[1].request.undoId == "u_000a00090001",
          "an undo job with its id");
    CHECK(f.idle() && contains(f.notice(), "Undid"), "undone");
    title = f.model().release().row(path, "TITLE");
    CHECK(title && title->current[0].value == TagValue({"01 - Test Track One"}), "the old title back");
    f.close();
}

static void testClearRecoverInProgress() {
    g_context = "clear";
    Fixture f;
    mock::writeFile(f.host->state + "/tags.next", "tags-03-stored\n");
    f.open(kResolved, "resolved");
    CHECK(f.idle() && f.model().release().choices.present && !f.window().clearButton.hidden, "stored picks: Clear shown");
    mock::writeFile(f.host->state + "/tag-apply.next", "tags-03-cleared\n");
    f.request(IntakeTagRequestClear);
    CHECK(f.host->jobs.size() == 1 && f.host->jobs[0].form == TagWriteForm::Clear, "a clear job");
    CHECK(f.idle() && contains(f.notice(), "Cleared") && !f.model().release().choices.present, "cleared");
    f.close();

    g_context = "recover";
    Fixture r;
    mock::writeFile(r.host->state + "/tags.next", "tags-09-recovery-pending\n");
    r.open(kPlaced, "placed", true);
    CHECK(r.idle() && r.model().release().recoveryPending, "recovery_pending");
    CHECK(!r.window().applyButton.enabled && r.window().finishButton.enabled, "Apply off, Finish on");
    mock::writeFile(r.host->state + "/tags.next", "tags-09-clean\n");
    r.request(IntakeTagRequestFinish);
    CHECK(r.host->jobs.size() == 1 && r.host->jobs[0].form == TagWriteForm::Recover &&
              r.host->jobs[0].request.tagForm == TagApplyForm::Recover,
          "--recover");
    CHECK(r.host->jobs[0].writePaths == r.host->jobs[0].trackPaths && !r.host->jobs[0].trackPaths.empty(),
          "Finish's write set is every file");
    CHECK(r.idle() && !r.model().release().recoveryPending, "finished, the issue gone");
    CHECK(r.host->outcomes.back().end.reread == TagReread::AllFiles, "every file re-read");
    r.close();

    g_context = "write in progress";
    Fixture w;
    mock::writeFile(w.host->state + "/tags.next", "tags-09-write-in-progress\n");
    w.open(kPlaced, "placed", true);
    CHECK(w.idle() && w.model().release().writeInProgress, "write_in_progress");
    CHECK(!w.window().applyButton.enabled && !w.window().readAgainButton.superview.hidden && w.window().finishButton.superview.hidden,
          "Apply off, Read again, no Finish");
    mock::writeFile(w.host->state + "/tags.next", "tags-09-clean\n");
    w.request(IntakeTagRequestReadAgain);
    CHECK(w.idle() && !w.model().release().writeInProgress, "Read again after it ended");
    w.close();
}

static void pickSomething(Fixture &f) {
    for (const TagFieldRow &row : f.model().release().album) {
        if (!row.candidates.empty() &&
            f.window().model->pickCandidate("", row.field, row.candidates[0].source) == TagPickStatus::Ok) {
            break;
        }
    }
    [f.window() modelDidChange];
}

static void testStale() {
    g_context = "stale apply";
    Fixture f;
    f.open(kApproved, "approved");
    CHECK(f.idle(), "open");
    for (const TagFieldRow &row : f.model().release().album) {
        if (!row.candidates.empty() &&
            f.window().model->pickCandidate("", row.field, row.candidates[0].source) == TagPickStatus::Ok) {
            break;
        }
    }
    [f.window() modelDidChange];
    const size_t picked = f.model().counts().picked;
    CHECK(picked > 0, "a pick");
    mock::writeFile(f.host->state + "/tag-apply.mode", "stale\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle(), "the write and the re-read end");
    CHECK(f.notice() == "This album was placed after the comparison was opened. Nothing was stored or written.",
          "the stale line, after the re-read");
    CHECK(str(f.window().noticeButton.title) == "Reopen the comparison" && !f.window().noticeButton.hidden,
          "Reopen offered");
    CHECK(f.host->rootErrors.empty() && f.host->outcomes.back().end.rootTooltip.empty(), "no tooltip on the root");
    auto marked = [&f] {
        size_t n = 0;
        for (const auto &e : f.model().picks()) n += e.second.check == TagPickCheck::Placed;
        return n;
    };
    CHECK(marked() == picked, "the picks are marked for checking at once");
    CHECK(!f.window().applyButton.enabled && !f.window().previewButton.enabled && !f.window().allBetterButton.enabled,
          "nothing can be written before Reopen");
    CHECK(contains(str(f.window().applyButton.toolTip), "reopen the comparison first"), "and Apply says why");
    [f.session statusChanged:"placed"];
    [f.session anotherAlbumAsked];
    CHECK(f.idle() && !f.window().applyButton.enabled && !f.window().noticeButton.hidden &&
              str(f.window().noticeButton.title) == "Reopen the comparison",
          "still so after another line");
    f.request(IntakeTagRequestReopen);
    CHECK(f.idle(), "Reopen reads again");
    CHECK(f.window().applyButton.enabled && str(f.window().applyButton.title) == "Write tags",
          "Apply now reads Write tags");
    CHECK(marked() == picked && f.model().counts().picked == picked, "the picks carried over, still marked");
    f.close();

    g_context = "stale preview";
    Fixture p;
    p.open(kApproved, "approved");
    CHECK(p.idle(), "open");
    for (const TagFieldRow &row : p.model().release().album) {
        if (!row.candidates.empty() &&
            p.window().model->pickCandidate("", row.field, row.candidates[0].source) == TagPickStatus::Ok) {
            break;
        }
    }
    [p.window() modelDidChange];
    // Placed meanwhile: the mock's stale mode places it on the next tag-apply.
    mock::writeFile(p.host->state + "/tag-apply.dry-run.mode", "stale\n");
    p.request(IntakeTagRequestPreview);
    CHECK(p.idle(), "ends");
    CHECK(contains(p.notice(), "placed after the comparison was opened") && !p.window().noticeButton.hidden &&
              !p.window().applyButton.enabled,
          "Preview gets the same line and button");
    p.close();
}

static void testPlacing() {
    g_context = "placing";
    Fixture f;
    f.open(kApproved, "approved");
    CHECK(f.idle(), "open");
    for (const TagFieldRow &row : f.model().release().album) {
        if (!row.candidates.empty() &&
            f.window().model->pickCandidate("", row.field, row.candidates[0].source) == TagPickStatus::Ok) {
            break;
        }
    }
    [f.window() modelDidChange];
    mock::writeFile(f.host->state + "/tag-apply.mode", "exit2 E_BAD_STATUS\n");
    mock::writeFile(f.host->state + "/tags.offline.mode", "exit2 E_BAD_STATUS\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle(), "ends");
    CHECK(f.notice() == "Intake is placing this album now. Nothing was stored or written.", "the placing line");
    CHECK(!f.window().applyButton.enabled, "Apply off");
    CHECK(f.host->rootErrors.size() == 1 && f.host->rootErrors[0].first == kApproved, "the tooltip, once decided");
    auto wayOut = [&f] {
        return !f.window().noticeButton.hidden && str(f.window().noticeButton.title) == "Reopen the comparison";
    };
    CHECK(wayOut(), "Reopen offered");
    f.request(IntakeTagRequestReopen);
    CHECK(f.idle() && contains(f.notice(), "is placing this album now") && wayOut() && !f.window().applyButton.enabled,
          "still placing: the same line and button");
    [f.session anotherAlbumAsked];
    CHECK(contains(f.notice(), "Another album") && wayOut(), "another line keeps the button");
    f.request(IntakeTagRequestReopen);
    CHECK(f.idle() && wayOut(), "and again");

    // It ends: the flow says so, nothing is clicked.
    [f.session statusChanged:"placing"];
    CHECK(f.idle() && !f.window().applyButton.enabled, "the flow sees the placement");
    unlink((f.host->state + "/tag-apply.mode").c_str());
    unlink((f.host->state + "/tags.offline.mode").c_str());
    [f.session statusChanged:"approved"];
    CHECK(f.session.readRunning, "approved again: read again");
    CHECK(f.idle() && f.window().applyButton.enabled && str(f.window().applyButton.title) == "Store for Execute",
          "back to approved: Store for Execute");
    CHECK(f.window().noticeLine == nil, "the placing line is gone");
    for (const auto &e : f.model().picks()) CHECK(e.second.check == TagPickCheck::None, "the picks aren't marked");
    f.close();

    g_context = "placing on open";
    Fixture o;
    mock::writeFile(o.host->state + "/tags.offline.mode", "exit2 E_BAD_STATUS\n");
    o.open(kApproved, "placing");
    CHECK(o.idle() && !o.window().hasRelease && contains(o.notice(), "is placing this album now") &&
              !o.window().noticeButton.hidden,
          "the line with Reopen");
    unlink((o.host->state + "/tags.offline.mode").c_str());
    o.request(IntakeTagRequestReopen);
    CHECK(o.idle() && o.window().hasRelease && o.window().noticeLine == nil, "Reopen opens it");
    o.close();

    g_context = "placing seen by the flow";
    Fixture s;
    mock::writeFile(s.host->state + "/tags.online.mode", "slow 3\n");
    s.open(kApproved, "approved");
    CHECK(spinUntil([&] { return s.window().hasRelease && s.session.readRunning; }, 10), "offline in, lookup running");
    [s.session statusChanged:"placing"];
    CHECK(!s.session.readRunning && !s.window().applyButton.enabled, "the lookup is dropped, Apply off");
    unlink((s.host->state + "/tags.online.mode").c_str());
    CHECK(s.idle(), "idle");
    CHECK(pickTitle(s, "One"), "a pick");
    mock::writeFile(s.host->state + "/tags.next", "tags-07-placed\n");
    [s.session statusChanged:"placed"];
    CHECK(s.idle() && s.model().release().filesFrom == TagFilesFrom::Library, "placed: read again by itself");
    CHECK(s.window().applyButton.enabled && str(s.window().applyButton.title) == "Write tags", "Apply writes now");
    CHECK(s.model().counts().picked > 0, "the picks carried over");
    for (const auto &e : s.model().picks()) {
        CHECK(e.second.check == TagPickCheck::Placed, "each marked: the album was placed meanwhile");
    }
    const size_t reads = s.requestsOf(CliCommand::Tags);
    [s.session statusChanged:"placed"];
    CHECK(!s.session.readRunning && s.requestsOf(CliCommand::Tags) == reads, "the same status again: nothing");
    s.close();

    g_context = "placing during a write";
    Fixture w;
    w.open(kApproved, "approved");
    CHECK(w.idle(), "open");
    pickSomething(w);
    mock::writeFile(w.host->state + "/tag-apply.mode", "slow 1\n");
    w.request(IntakeTagRequestApply);
    [w.session statusChanged:"placing"];
    [w.session statusChanged:"approved"];
    CHECK(w.session.writeRunning && !w.session.readRunning, "the read waits for the write");
    CHECK(w.idle() && w.session.requests.back().command == CliCommand::Tags, "then runs");
    CHECK(w.model().release().status == "approved", "approved");
    w.close();
}

static void testErrors() {
    g_context = "errors";
    Fixture f;
    f.open(kPlaced, "placed", true);
    CHECK(f.idle(), "open");
    pickSomething(f);

    size_t before = calls(f.host->state, "tags").size();
    mock::writeFile(f.host->state + "/tag-apply.mode", "exit2 E_TAG_CONFLICT\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && f.notice() == "The tags changed since this window read them. Nothing was written.", "conflict");
    CHECK(calls(f.host->state, "tags").size() > before && contains(calls(f.host->state, "tags")[before], "--offline"),
          "then tags --offline");
    CHECK(f.host->outcomes.back().end.reread == TagReread::AllFiles && !f.host->outcomes.back().end.rootTooltip.empty(),
          "every file re-read, a tooltip");

    mock::writeFile(f.host->state + "/tag-apply.mode", "exit2 E_NO_CHANGES\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && contains(f.notice(), "Nothing to change"), "E_NO_CHANGES");
    CHECK(f.host->outcomes.back().end.rootTooltip.empty() && f.host->rootErrors.empty(), "no tooltip");

    before = calls(f.host->state, "tags").size();
    mock::writeFile(f.host->state + "/tag-apply.mode", "exit2 E_LOCKED\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && contains(f.notice(), "Album busy"), "E_LOCKED");
    CHECK(calls(f.host->state, "tags").size() == before, "no re-read");

    mock::writeFile(f.host->state + "/tag-apply.mode", "exit2 E_NO_TARGET\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && contains(f.notice(), "library volume is not mounted"), "E_NO_TARGET on Apply");

    mock::writeFile(f.host->state + "/tag-apply.mode", "exit2 E_FUTURE_CODE\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && !f.notice().empty() && f.window().detailToggle.superview.hidden == NO, "an unknown code, Details");

    mock::writeFile(f.host->state + "/tag-apply.mode", "garbage\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && contains(f.notice(), "The CLI ended without a reply"), "garbage: no reply");
    CHECK(f.host->outcomes.back().end.noReply && f.host->outcomes.back().end.reread == TagReread::AllFiles,
          "every file re-read");
    mock::writeFile(f.host->state + "/tag-apply.mode", "empty\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && contains(f.notice(), "The CLI ended without a reply"), "empty: no reply");
    unlink((f.host->state + "/tag-apply.mode").c_str());
    // Exit 0, but the data is no tag-apply reply.
    mock::writeFile(f.host->state + "/responses/tag-apply.d/itk_000a0009.json", "{\"id\":\"itk_000a0009\"}\n");
    before = calls(f.host->state, "tags").size();
    f.request(IntakeTagRequestApply);
    CHECK(f.idle() && contains(f.notice(), "The CLI ended without a reply"), "unreadable data: no reply either");
    CHECK(f.host->outcomes.back().envelope.outcome == CliOutcome::Ok && f.host->outcomes.back().end.noReply &&
              f.host->outcomes.back().end.reread == TagReread::AllFiles,
          "every file re-read");
    CHECK(f.model().hasUnappliedPicks() && contains(calls(f.host->state, "tags")[before], "--offline"),
          "the picks not taken as written, the tags read again");
    f.close();

    g_context = "errors on open";
    Fixture o;
    mock::writeFile(o.host->state + "/tags.offline.mode", "exit2 E_NO_TARGET\n");
    o.open(kPlaced, "placed", true);
    CHECK(o.idle() && contains(o.notice(), "library volume is not mounted"), "E_NO_TARGET on open");
    CHECK(o.requestsOf(CliCommand::Tags) == 1, "no lookup after an exit 2");
    mock::writeFile(o.host->state + "/tags.offline.mode", "exit2 E_NO_JOURNAL\n");
    o.request(IntakeTagRequestReadAgain);
    CHECK(o.idle() && o.notice() == "Intake's journal is not configured: library albums can't be read.", "E_NO_JOURNAL");
    mock::writeFile(o.host->state + "/tags.offline.mode", "exit2 E_TAG_WRITER\n");
    o.request(IntakeTagRequestReadAgain);
    CHECK(o.idle() && contains(o.notice(), "The tag helper could not run"), "E_TAG_WRITER on open");
    o.close();
}

static void testLaneStatusClose() {
    g_context = "lane busy";
    Fixture f;
    f.open(kResolved, "resolved");
    CHECK(f.idle(), "open");
    pickSomething(f);
    f.host->laneBusy = "Another intake command is running (a background scan): try again when it ends";
    f.request(IntakeTagRequestApply);
    CHECK(f.notice() == f.host->laneBusy && !f.session.writeRunning && f.host->jobs.empty(), "refused, the line");
    CHECK(calls(f.host->state, "tag-apply").empty(), "no tag-apply ran");
    bool leftover = false;
    for (const std::string &name : mock::listDir(f.host->out)) leftover = leftover || isTagChoicesFileName(name);
    CHECK(!leftover, "its choices file deleted");
    f.host->laneBusy.clear();

    g_context = "status change";
    const size_t reads = f.requestsOf(CliCommand::Tags);
    [f.session statusChanged:"placed"];
    CHECK(contains(str([f.window().headerLines componentsJoinedByString:@"\n"]), "placed"), "the header says so");
    f.request(IntakeTagRequestApply);
    CHECK(f.host->jobs.empty() && f.requestsOf(CliCommand::Tags) == reads + 1 &&
              contains(f.notice(), "status changed"),
          "Apply re-reads first and stops");
    f.idle();
    [f.session statusChanged:"placing"];
    CHECK(!f.window().applyButton.enabled, "Apply off while placing");

    g_context = "close during a write";
    Fixture c;
    mock::writeFile(c.host->state + "/tag-apply.mode", "slow 1.5\n");
    c.open(kResolved, "resolved");
    CHECK(c.idle(), "open");
    pickSomething(c);
    c.request(IntakeTagRequestApply);
    CHECK(c.session.writeRunning && c.model().hasUnappliedPicks(), "writing, the pick not marked applied yet");
    g_prompts.clear();
    [c.window() requestClose];
    CHECK(c.closed && c.session.closed && g_prompts.empty(), "closed during the write without asking: it writes the pick");
    CHECK(spinUntil([&] { return c.host->writesEnded == 1; }, 10), "the host's end still comes");
    CHECK(c.host->seen.size() == 1 && !c.host->seen[0], "and hears that no window took it");

    g_context = "close while E_BAD_STATUS waits for its re-read";
    Fixture b;
    b.open(kResolved, "resolved");
    CHECK(b.idle(), "open");
    pickSomething(b);
    mock::writeFile(b.host->state + "/tag-apply.mode", "exit2 E_BAD_STATUS\n");
    mock::writeFile(b.host->state + "/tags.offline.mode", "slow 5\n");
    b.request(IntakeTagRequestApply);
    CHECK(spinUntil([&] { return b.host->writesEnded == 1; }, 10), "refused");
    CHECK(b.host->seen.size() == 1 && b.host->seen[0] && b.host->rootErrors.empty(), "the window waits for its re-read");
    g_answer = 0;
    b.close();
    CHECK(b.closed && b.host->rootErrors.size() == 1 && b.host->rootErrors[0].first == kResolved &&
              b.host->rootErrors[0].second.find("tag-apply: ") == 0,
          "closed before it came: the tooltip tells");

    g_context = "close during a clear";
    Fixture k;
    mock::writeFile(k.host->state + "/tag-apply.mode", "slow 1.5\n");
    k.open(kResolved, "resolved");
    CHECK(k.idle(), "open");
    pickSomething(k);
    k.request(IntakeTagRequestClear);
    CHECK(k.session.writeRunning, "clearing");
    g_prompts.clear();
    g_answer = 1;  // Cancel
    [k.window() requestClose];
    CHECK(!k.closed && g_prompts.size() == 1 && g_prompts[0] == "Close without applying all picked changes?",
          "Clear writes no pick: asks");
    k.idle();
    CHECK(k.model().hasUnappliedPicks(), "the pick is still there");
    [k.window() requestClose];
    CHECK(!k.closed && g_prompts.size() == 2 && g_prompts[1] == "Close without applying the picked changes?",
          "after the write: the usual prompt");
    g_answer = 0;
    k.close();

    g_context = "close after a failed write";
    Fixture e;
    mock::writeFile(e.host->state + "/tag-apply.mode", "exit2 E_LOCKED\n");
    e.open(kResolved, "resolved");
    CHECK(e.idle(), "open");
    pickSomething(e);
    e.request(IntakeTagRequestApply);
    CHECK(e.idle() && e.model().hasUnappliedPicks(), "Apply failed, the pick stays unapplied");
    g_prompts.clear();
    g_answer = 1;  // Cancel
    [e.window() requestClose];
    CHECK(!e.closed && g_prompts.size() == 1 && g_prompts[0] == "Close without applying the picked changes?",
          "the usual prompt again");
    g_answer = 0;
    e.close();
    mock::killLeftovers();
    f.close();
}

static void testPlaying() {
    g_context = "playing";
    Fixture f;
    f.open(kPlaced, "placed", true);
    CHECK(f.idle(), "open");
    pickSomething(f);
    f.host->playing = true;
    g_prompts.clear();
    g_answer = 1;  // Cancel
    f.request(IntakeTagRequestApply);
    CHECK(g_prompts.size() == 1 && g_prompts[0] == "Stop playback and write tags?", "asked first");
    CHECK(f.host->jobs.empty() && f.host->stopped == 0, "Cancel: nothing written, playback on");
    g_answer = 0;  // Stop and write
    f.request(IntakeTagRequestApply);
    CHECK(f.host->stopped == 1 && f.host->jobs.size() == 1, "Stop and write");
    f.idle();
    g_answer = 0;
    f.close();

    g_context = "store never asks";
    Fixture s;
    s.open(kResolved, "resolved");
    CHECK(s.idle(), "open");
    pickSomething(s);
    s.host->playing = true;
    g_prompts.clear();
    s.request(IntakeTagRequestApply);
    CHECK(g_prompts.empty() && s.host->jobs.size() == 1, "a store touches no library file: no prompt");
    s.idle();
    s.close();
}

static void testFindRecord() {
    g_context = "find record";
    Fixture f;
    const std::string lib = f.host->state + kLib09;
    mock::writeFile(f.host->state + "/tags.offline.mode", "exit2 E_NOT_FOUND_OFFLINE\n");
    TagSessionTarget t;
    t.releaseDir = lib;
    t.label = "UAT Artist - 2026 - 09 Placed";
    [f.session open:t];
    CHECK(f.idle(), "the folder read ends");
    CHECK(f.session.requests[0].releaseDir == lib && f.session.requests[0].offline && f.session.requests[0].ids.empty(),
          "tags --release-dir --offline");
    CHECK(contains(f.notice(), "compare the audio of every file") &&
              str(f.window().noticeButton.title) == "Look up by audio",
          "the audio lookup offered");
    unlink((f.host->state + "/tags.offline.mode").c_str());
    f.request(IntakeTagRequestLookUpByAudio);
    CHECK(f.idle() && f.window().hasRelease, "Look up by audio opens the window");
    CHECK(f.lastRequest().releaseDir == lib && !f.lastRequest().offline, "by the folder, without --offline");
    CHECK(f.session.address.byAudio && f.requestsOf(CliCommand::Tags) == 2, "no second lookup after a full read");
    CHECK(contains(str([f.window().headerLines componentsJoinedByString:@"\n"]), "hashes every file again"),
          "the header note");
    pickSomething(f);
    f.request(IntakeTagRequestPreview);
    CHECK(f.idle() && f.lastRequest().releaseDir == lib && !f.lastRequest().offline, "Preview by folder, no --offline");
    f.request(IntakeTagRequestAllBetter);
    CHECK(f.idle() && f.lastRequest().releaseDir == lib && !f.lastRequest().offline,
          "Pick all better by folder, no --offline");
    pickSomething(f);
    mock::writeFile(f.host->state + "/tag-apply.next", "tags-09-written\n");
    f.request(IntakeTagRequestApply);
    CHECK(f.host->jobs.size() == 1 && f.host->jobs[0].request.releaseDir == lib, "the write by folder");
    CHECK(f.idle(), "ends");
    CHECK(!f.session.address.byAudio && f.session.address.id == kPlaced, "after the write: by id");
    const CliRequest *reread = nullptr;
    for (const CliRequest &r : f.session.requests) {
        if (r.command == CliCommand::Tags && r.offline && !r.ids.empty()) reread = &r;
    }
    CHECK(reread && reread->ids[0] == kPlaced && reread->releaseDir.empty(), "the re-read by id with --offline");
    CHECK(str([f.window().headerLines componentsJoinedByString:@"\n"]).find("hashes every file again") ==
              std::string::npos,
          "the note gone");
    f.close();

    g_context = "no record";
    Fixture n;
    TagSessionTarget none;
    none.releaseDir = n.host->state + "/root/library/elsewhere";
    none.label = "elsewhere";
    [n.session open:none];
    CHECK(n.idle() && n.notice() == "Intake has no record of this folder. Albums placed before intake are not covered.",
          "E_NOT_FOUND for a folder");
    n.close();
}

static void testSkippedAndAlbumId() {
    g_context = "skipped rows";
    Fixture f;
    // A write that applied one change and skipped another (exit 0).
    mock::writeFile(f.host->state + "/responses/tag-apply.d/itk_000a0009.json",
                    "{\"id\":\"itk_000a0009\",\"root_path\":\"/x\",\"release_dir\":\"" + f.host->state + kLib09 +
                        "\",\"mode\":\"written\",\"recovered\":null,\"applied\":[{\"path\":\"01 - Test Track One.wav\","
                        "\"field\":\"TITLE\",\"scope\":\"track\",\"before\":[\"01 - Test Track One\"],\"after\":"
                        "[\"Test Track One\"],\"source\":\"user\"}],\"skipped\":[{\"path\":\"02 - Test Track Two.wav\","
                        "\"field\":\"TITLE\",\"scope\":\"track\",\"reason\":\"changed_since\"}],\"target_path\":null,"
                        "\"replaced_spellings\":[],\"undo_id\":\"u_000a00090001\",\"issues\":[]}\n");
    f.open(kPlaced, "placed", true);
    CHECK(f.idle(), "open");
    f.window().model->pickTyped("01 - Test Track One.wav", "TITLE", "Test Track One");
    f.window().model->pickTyped("02 - Test Track Two.wav", "TITLE", "Test Track Two");
    [f.window() modelDidChange];
    f.request(IntakeTagRequestApply);
    CHECK(f.host->jobs.size() == 1 && f.host->jobs[0].writePaths.size() == 2, "both files in the write set");
    CHECK(f.idle(), "ends");
    CHECK(contains(f.notice(), "Wrote 1 tag change") && contains(f.notice(), "skipped"), "the line says one was skipped");
    CHECK(contains(f.noticeLines(), "TITLE on 02 - Test Track Two.wav"), "the skipped row listed");
    CHECK(f.host->outcomes.back().end.count == 1 && f.host->outcomes.back().end.rereadPaths.size() == 1,
          "the host re-reads the one applied file");
    const TagPick *kept = f.model().pick("02 - Test Track Two.wav", "TITLE");
    const TagPick *done = f.model().pick("01 - Test Track One.wav", "TITLE");
    CHECK(kept && !kept->applied && (!done || done->applied), "the skipped pick stays unapplied");
    f.close();

    g_context = "album id on a mixed album";
    Fixture a;
    // Track 1 already has the MusicBrainz album ID, track 2 has none.
    std::string reply = mock::readFile(a.host->state + "/responses/tags.offline.d/itk_000a0003.json");
    const std::string empty = "{\"field\":\"MUSICBRAINZ_ALBUMID\",\"alias\":null,\"current\":[{\"value\":[],"
                              "\"paths\":[\"01 - Test Track One.wav\",\"02 - Test Track Two.wav\"]}]";
    const std::string mixed = "{\"field\":\"MUSICBRAINZ_ALBUMID\",\"alias\":null,\"current\":[{\"value\":"
                              "[\"aaaaaaaa-0000-4000-8000-000000000003\"],\"paths\":[\"01 - Test Track One.wav\"]},"
                              "{\"value\":[],\"paths\":[\"02 - Test Track Two.wav\"]}]";
    for (const char *dir : {"/responses/tags.offline.d/", "/responses/tags.d/"}) {
        std::string text = mock::readFile(a.host->state + dir + "itk_000a0003.json");
        size_t at = 0;
        while ((at = text.find(empty, at)) != std::string::npos) text.replace(at, empty.size(), mixed);
        mock::writeFile(a.host->state + dir + "itk_000a0003.json", text);
    }
    (void)reply;
    mock::writeFile(a.host->state + "/responses/tag-apply.dry-run.d/itk_000a0003.json",
                    "{\"id\":\"itk_000a0003\",\"root_path\":\"/x\",\"release_dir\":null,\"mode\":\"preview\","
                    "\"recovered\":null,\"applied\":[{\"path\":\"02 - Test Track Two.wav\",\"field\":"
                    "\"MUSICBRAINZ_ALBUMID\",\"scope\":\"album\",\"before\":[],\"after\":"
                    "[\"aaaaaaaa-0000-4000-8000-000000000003\"],\"source\":\"mb\"}],\"skipped\":[],\"target_path\":null,"
                    "\"replaced_spellings\":[],\"undo_id\":null,\"issues\":[]}\n");
    a.open(kResolved, "resolved");
    CHECK(a.idle() && a.model().release().mb.present, "open");
    const TagFieldRow *row = a.model().release().row("", "MUSICBRAINZ_ALBUMID");
    CHECK(row && row->current.size() == 2, "the album ID row: two current groups");
    CHECK(a.window().model->pickCandidate("", "MUSICBRAINZ_ALBUMID", TagSource::Mb) == TagPickStatus::Ok,
          "the album ID pick is offered normally (question 2)");
    [a.window() modelDidChange];
    g_prompts.clear();
    a.request(IntakeTagRequestPreview);
    CHECK(a.idle() && !g_prompts.empty(), "Preview");
    CHECK(contains(g_promptLines, "MUSICBRAINZ_ALBUMID: (empty)") && contains(g_promptLines, "(1 file)"),
          "the dry run changes only the file without the ID");
    const std::string sent = mock::readFile(a.host->state + "/tag-apply.dry-run.choices.json");
    CHECK(contains(sent, "MUSICBRAINZ_ALBUMID"), "the choices file carries the album ID pick");
    a.close();
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testOpen();
        testStop();
        testHungOffline();
        testSwitchAndDryRuns();
        testStore();
        testReleaseIds();
        testLookupDuringWrite();
        testWriteUndo();
        testClearRecoverInProgress();
        testStale();
        testPlacing();
        testErrors();
        testLaneStatusClose();
        testPlaying();
        testFindRecord();
        testSkippedAndAlbumId();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
